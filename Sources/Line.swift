// 晒笺, adapted from MemoLine's Line.swift. See LICENSE-MemoLine and NOTICE.
import AppKit
import SwiftUI

enum Paper: Int, CaseIterable, Identifiable {
    case lemon, mint, coral, sky, lilac
    var id: Int { rawValue }
    var name: String { ["柠檬黄", "薄荷绿", "珊瑚粉", "晴空蓝", "丁香紫"][rawValue] }
    var accent: Color {
        let v = [0xF7BE42, 0x4DC699, 0xFB8D83, 0x6EB6FA, 0xAE91F2][rawValue]
        return Color(red: Double(v >> 16)/255, green: Double((v >> 8) & 255)/255, blue: Double(v & 255)/255)
    }
}

extension Note {
    var paper: Paper { Paper(rawValue: color) ?? .lemon }
    var tilt: Double {
        let byte = UUID(uuidString: id)?.uuid.0 ?? 128
        return Double(byte) / 255 * 4.6 - 2.3
    }
}

/// The view keeps a small page of notes alive even when the archive has grown large.
/// Clip order and positions are display preferences. Content and status live in SQLite.
final class Line: ObservableObject {
    @Published private(set) var memos: [Note] = []
    @Published private(set) var falling: Set<String> = []
    @Published private(set) var page = 0
    @Published private(set) var pages = 1
    @Published var revealed = false
    @Published private(set) var centers: [String: CGFloat] = [:]
    @Published var hoverID: String?
    @Published var copiedID: String?
    @Published var pressedID: String?
    @Published var reorderID: String?
    @Published var pull: CGFloat = 0
    @Published var newKeyTitle = "⌃⌥N"
    @Published var size = Layout.size
    let appearance: NoteAppearance
    private var stacks: Stacks
    private var visible: [String: Pile] = [:]
    private var expanded: Pile?
    var isExpanded: Bool { expanded != nil }
    private var openMembers = Set<String>()
    private var dwell: Timer?
    @Published private(set) var stackTarget: String?
    @Published private(set) var canStack = false
    var activeCount: Int { order.count }
    // Derive hit regions from resting geometry, never from an in-flight glass
    // or swing transition. A clip has its own target above the card.
    private(set) var hitRects: [String: CGRect] = [:]
    private(set) var clipRects: [String: CGRect] = [:]
    private func updateRegions() {
        var bodies: [String: CGRect] = [:]
        var clips: [String: CGRect] = [:]
        let w = size.width, h = size.height
        for memo in memos where !falling.contains(memo.id) {
            let x = center(of: memo.id)
            let top = Layout.ropeY(x: x, width: panelWidth) - Layout.pinAbove
            let body = CGRect(x: x - w / 2, y: top + Layout.cardOffset, width: w, height: h)
            let rotation = CGAffineTransform(translationX: x, y: body.minY)
                .rotated(by: memo.tilt * .pi / 180)
                .translatedBy(x: -x, y: -body.minY)
            bodies[memo.id] = body.applying(rotation)
            clips[memo.id] = CGRect(origin: CGPoint(x: x - Layout.clipTarget.width / 2, y: top), size: Layout.clipTarget)
        }
        hitRects = bodies
        clipRects = clips
    }
    var controlRects: [CGRect] = []
    var panelWidth: CGFloat = 0
    private(set) var capacity = 1
    private var live: [String: Note] = [:]
    private var order: [String]
    private var fractions: [String: Double]
    private var initial: [String: CGFloat]?
    private var pointerStart: CGFloat = 0
    private var track: RopeTrack { RopeTrack(width: panelWidth, count: memos.count, paged: pages > 1) }
    private let defaults: UserDefaults
    private var lastSwipe = Date.distantPast
    private var swipeAmount: CGFloat = 0
    static let releaseDistance: CGFloat = 58

    var onEdit: (Note?) -> Void = { _ in }
    var onHide: () -> Void = {}
    var onHistory: () -> Void = {}
    var onArchive: (Note) -> Void = { _ in }
    var onComplete: (Note) -> Void = { _ in }
    var onColor: (Note, Int) -> Void = { _,_ in }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = NoteAppearance(defaults: defaults)
        stacks = Stacks(defaults: defaults)
        order = defaults.stringArray(forKey: "pinOrder") ?? []
        fractions = defaults.dictionary(forKey: "clipPositionsV1") as? [String: Double] ?? [:]
    }

    func resize(width: CGFloat) {
        panelWidth = width
        capacity = Layout.capacity(width: width)
        expanded = nil
        page = 0
        loadPage()
    }

    func sync(_ notes: [Note], bringForward: String? = nil, dropping: String? = nil) {
        let active = notes.filter { $0.archivedAt == nil }
        stacks.sync(active, promoting: bringForward)
        live = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
        var seen = Set<String>()
        order = order.filter { live[$0] != nil && seen.insert($0).inserted }
        for note in active.reversed() where seen.insert(note.id).inserted {
            order.append(note.id)
        }
        if let id = bringForward, live[id] != nil {
            order.removeAll { $0 == id }
            order.append(id)
            expanded = nil
            page = 0
        }
        if defaults.stringArray(forKey: "pinOrder") != order { defaults.set(order, forKey: "pinOrder") }
        if let id = dropping, revealed, stackCount(id) == 1, memos.contains(where: { $0.id == id }) {
            falling.insert(id)
            updateRegions()
            let delay = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.13 : 0.47
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.falling.contains(id) else { return }
                self.loadPage()
            }
        } else {
            loadPage()
        }
    }

    private func loadPage() {
        var slots = stacks.piles(in: order, capacity: capacity)
        openMembers = []
        if let previous = expanded, let i = slots.firstIndex(where: {
            previous.automatic ? $0.automatic : (!$0.automatic && $0.ids.count > 1 && previous.ids.contains($0.front))
        }) {
            let pile = slots[i]
            expanded = pile
            openMembers = Set(pile.ids)
            let spread = pile.ids.map { Pile(ids: [$0]) }
            // Keep nearby pins in view if there is room. A long pile gets the
            // full width, with pages only inside the expanded view.
            if slots.count - 1 + spread.count <= capacity {
                slots.replaceSubrange(i...i, with: spread)
            } else {
                slots = spread
            }
        } else { expanded = nil }
        pages = max(1, (slots.count + capacity - 1) / capacity)
        page = min(max(0, page), pages - 1)
        let shown = slots.dropFirst(page * capacity).prefix(capacity)
        visible = Dictionary(uniqueKeysWithValues: shown.map { ($0.front, $0) })
        memos = shown.compactMap { live[$0.front] }
        falling = []
        resetDrag()
        hoverID = nil
        var saved: [String: Double] = [:]
        for pile in shown where !openMembers.contains(pile.front) {
            saved[pile.front] = fractions[pile.positionKey]
        }
        centers = track.layout(ids: memos.map(\.id), saved: saved)
        updateRegions()
    }

    func stackCount(_ id: String) -> Int { visible[id]?.ids.count ?? 1 }
    func isAutomatic(_ id: String) -> Bool { visible[id]?.automatic == true }
    func isSpread(_ id: String) -> Bool { openMembers.contains(id) }
    func backingColors(_ id: String) -> [Color] {
        guard let pile = visible[id] else { return [] }
        return pile.ids.dropFirst().prefix(2).compactMap { live[$0]?.paper.accent }
    }

    func expand(_ id: String) {
        guard let pile = visible[id], pile.ids.count > 1, falling.isEmpty else { return }
        expanded = pile
        page = 0
        loadPage()
    }

    func collapse() {
        guard isExpanded else { return }
        expanded = nil
        page = 0
        loadPage()
    }

    func activate(_ note: Note) {
        if stackCount(note.id) > 1 { expand(note.id) }
        else { onEdit(note) }
    }

    func merge(_ source: String, onto target: String) {
        guard source != target, let from = visible[source], let to = visible[target],
              !from.automatic, !isExpanded, falling.isEmpty else { return }
        if !to.automatic, panelWidth > 0 {
            let anchor = initial?[target] ?? center(of: target)
            fractions[from.front] = Double(anchor / panelWidth)
            defaults.set(fractions, forKey: "clipPositionsV1")
        }
        stacks.merge(from, onto: to)
        loadPage()
    }

    func takeOut(_ id: String, at x: CGFloat? = nil) {
        guard live[id] != nil, (isSpread(id) || stackCount(id) > 1), falling.isEmpty else { return }
        stacks.detach(id)
        if let x, panelWidth > 0 {
            fractions[id] = Double(x / panelWidth)
            defaults.set(fractions, forKey: "clipPositionsV1")
        }
        expanded = nil
        loadPage()
    }

    func unstack(_ id: String) {
        guard let pile = visible[id], pile.ids.count > 1, !pile.automatic, falling.isEmpty else { return }
        stacks.separate(pile)
        expanded = nil
        loadPage()
    }

    func go(to index: Int) {
        guard pressedID == nil, index != page, index >= 0, index < pages else { return }
        page = index
        loadPage()
    }

    func scroll(_ event: NSEvent) {
        guard pages > 1, pressedID == nil, event.momentumPhase.isEmpty else { return }
        let now = Date()
        if now.timeIntervalSince(lastSwipe) < 0.42 { return }
        if event.phase == .began { swipeAmount = 0 }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        swipeAmount += (abs(dx) >= abs(dy) ? dx : -dy) * (event.hasPreciseScrollingDeltas ? 1 : 28)
        guard abs(swipeAmount) >= 22 else { return }
        go(to: page + (swipeAmount > 0 ? 1 : -1))
        lastSwipe = now
        swipeAmount = 0
    }

    func center(of id: String) -> CGFloat {
        centers[id] ?? panelWidth / 2
    }

    func recenter() {
        guard pressedID == nil, falling.isEmpty else { return }
        if isExpanded { collapse() }
        for pile in visible.values { fractions[pile.positionKey] = nil }
        defaults.set(fractions, forKey: "clipPositionsV1")
        let byPosition = memos.sorted { center(of: $0.id) < center(of: $1.id) }
        commitOrder(byPosition)
        centers = track.layout(ids: memos.map(\.id), saved: fractions)
        updateRegions()
    }

    func pressed(_ id: String, pointerX: CGFloat? = nil) {
        guard falling.isEmpty, centers[id] != nil else { return }
        pressedID = id
        initial = centers
        pointerStart = pointerX ?? center(of: id)
    }

    func drag(_ id: String, x: CGFloat, distance: CGFloat) {
        guard id == pressedID, let initial, let start = initial[id] else { return }
        let dx = x - pointerStart
        // Lock a sideways drag to the rope, even when a hand arcs down along
        // the sag. A vertical pull remains reversible until mouse-up.
        if reorderID == id || (abs(dx) > 4 && abs(dx) >= max(0, distance) * 0.9) {
            if reorderID != id { reorderID = id; pull = 0 }
            let target = track.clamp(start + dx)
            let nearby = !isExpanded && !isAutomatic(id) ? initial.first {
                $0.key != id && abs(target - $0.value) <= size.width * 0.27
            }?.key : nil
            considerStack(nearby)
            var positions = nearby != nil || isSpread(id) ? initial : track.placing(id, at: target, among: initial)
            positions[id] = target
            if centers != positions { centers = positions }
        } else {
            if stackCount(id) == 1 { pull = min(110, max(0,distance)) }
        }
    }

    private func considerStack(_ target: String?) {
        guard stackTarget != target else { return }
        dwell?.invalidate()
        dwell = nil
        stackTarget = target
        canStack = false
        guard let target else { return }
        // Mouse-drag events stop while the pointer stays still. A timer in
        // common modes keeps firing even during AppKit event tracking.
        let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            guard let self, self.reorderID != nil, self.stackTarget == target else { return }
            self.canStack = true
        }
        dwell = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func release(_ memo: Note) {
        guard memo.id == pressedID else { return }
        if reorderID == memo.id, let initial, panelWidth > 0 {
            let x = center(of: memo.id)
            if canStack, let target = stackTarget {
                merge(memo.id, onto: target)
                return
            }
            if isSpread(memo.id) {
                if let start = initial[memo.id], abs(start - x) >= 24 {
                    takeOut(memo.id, at: x)
                } else { resetDrag() }
                return
            }
            let positions = track.placing(memo.id, at: x, among: initial)
            for (id, position) in positions where !isSpread(id) {
                if let key = visible[id]?.positionKey { fractions[key] = Double(position / panelWidth) }
            }
            defaults.set(fractions, forKey: "clipPositionsV1")
            if centers != positions { centers = positions }
            commitOrder(memos.sorted { center(of: $0.id) < center(of: $1.id) })
            updateRegions()
            self.initial = nil
        } else if pull >= Self.releaseDistance {
            onArchive(memo)
        }
        resetDrag()
    }

    private func commitOrder(_ items: [Note]) {
        // Reorder only the visible covers. Hidden notes remain in pinOrder.
        let keys = items.filter { !isAutomatic($0.id) && !isSpread($0.id) }.map(\.id)
        let members = Set(keys)
        var next = keys.makeIterator()
        for index in order.indices where members.contains(order[index]) {
            if let id = next.next() { order[index] = id }
        }
        defaults.set(order, forKey: "pinOrder")
        if memos != items { memos = items }
    }

    func resetDrag() {
        considerStack(nil)
        if let initial, reorderID != nil { centers = initial }
        initial = nil
        pressedID = nil
        reorderID = nil
        pull = 0
    }

    func copy(_ note: Note) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(note.text, forType: .string)
        copiedID = note.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
            if self?.copiedID == note.id { self?.copiedID = nil }
        }
    }
}
