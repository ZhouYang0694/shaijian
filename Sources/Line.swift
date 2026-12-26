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

/// Each independent note or hand-made pile has one position on the rope.
/// Clip order and positions are display preferences. Content and status live in SQLite.
final class Line: ObservableObject {
    @Published private(set) var memos: [Note] = []
    @Published private(set) var falling: Set<String> = []
    @Published private(set) var scrollOffset: CGFloat = 0
    var maxScroll: CGFloat { track.overflow }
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
    private var dwellOrigin = CGPoint.zero
    @Published private(set) var stackTarget: String?
    @Published private(set) var canStack = false
    var activeCount: Int { order.count }
    // Derive hit regions from resting geometry, never from an in-flight glass
    // or swing transition. A clip has its own target above the card.
    private(set) var hitRects: [String: CGRect] = [:]
    private(set) var clipRects: [String: CGRect] = [:]
    private(set) var overlapping: Set<String> = []
    var viewport: CGRect {
        let left: CGFloat = maxScroll > 0 ? 64 : 0
        let right: CGFloat = maxScroll > 0 ? (panelWidth >= 540 ? 104 : 58) : 0
        return CGRect(x: left, y: 0, width: max(0, panelWidth - left - right), height: Layout.panelHeight)
    }

    var onScreen: [Note] {
        memos.filter { hitRects[$0.id] != nil || falling.contains($0.id) }
    }

    private func updateRegions() {
        var bodies: [String: CGRect] = [:]
        var clips: [String: CGRect] = [:]
        let w = size.width, h = size.height
        let visibleBounds = viewport
        var previous: (id: String, rect: CGRect)?
        overlapping.removeAll(keepingCapacity: true)
        for memo in memos where !falling.contains(memo.id) {
            let x = center(of: memo.id)
            guard x + w / 2 + 10 > visibleBounds.minX, x - w / 2 - 10 < visibleBounds.maxX else { continue }
            let top = Layout.ropeY(x: x, width: panelWidth) - Layout.pinAbove
            let body = CGRect(x: x - w / 2, y: top + Layout.cardOffset, width: w, height: h)
            let rotation = CGAffineTransform(translationX: x, y: body.minY)
                .rotated(by: memo.tilt * .pi / 180)
                .translatedBy(x: -x, y: -body.minY)
            let rect = body.applying(rotation).intersection(visibleBounds)
            let clip = CGRect(origin: CGPoint(x: x - Layout.clipTarget.width / 2, y: top),
                              size: Layout.clipTarget).intersection(visibleBounds)
            if !rect.isEmpty {
                if let previous, rect.intersects(previous.rect) {
                    overlapping.insert(previous.id)
                    overlapping.insert(memo.id)
                }
                bodies[memo.id] = rect
                previous = (memo.id, rect)
            }
            if !clip.isEmpty { clips[memo.id] = clip }
        }
        hitRects = bodies
        clipRects = clips
    }
    var controlRects: [CGRect] = []
    var panelWidth: CGFloat = 0
    private var live: [String: Note] = [:]
    private var order: [String]
    private var fractions: [String: Double]
    private var dragStart: CGFloat = 0
    private var pointerStart: CGFloat = 0
    private var track: RopeTrack { RopeTrack(width: panelWidth, count: memos.count, cardWidth: size.width) }
    private let defaults: UserDefaults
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
        expanded = nil
        relayout()
    }

    func sync(_ notes: [Note], bringForward: String? = nil, dropping: String? = nil) {
        let active = notes.filter { $0.archivedAt == nil }
        stacks.sync(active)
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
        }
        if defaults.stringArray(forKey: "pinOrder") != order { defaults.set(order, forKey: "pinOrder") }
        if let id = dropping, revealed, stackCount(id) == 1, memos.contains(where: { $0.id == id }) {
            falling.insert(id)
            updateRegions()
            let delay = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.13 : 0.47
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.falling.contains(id) else { return }
                self.relayout()
            }
        } else {
            relayout(focusing: bringForward)
        }
    }

    private func relayout(focusing focus: String? = nil) {
        resetDrag()
        var slots = stacks.piles(in: order)
        openMembers = []
        if let previous = expanded, let i = slots.firstIndex(where: {
            $0.ids.count > 1 && previous.ids.contains($0.front)
        }) {
            let pile = slots[i]
            expanded = pile
            openMembers = Set(pile.ids)
            slots.replaceSubrange(i...i, with: pile.ids.map { Pile(ids: [$0]) })
        } else { expanded = nil }
        visible = Dictionary(uniqueKeysWithValues: slots.map { ($0.front, $0) })
        falling = []
        hoverID = nil
        // Opening a pile temporarily makes room for its members in sequence.
        // Closing it restores the user's layout without writing the preview.
        let ids = slots.map(\.front)
        let rope = RopeTrack(width: panelWidth, count: ids.count, cardWidth: size.width)
        centers = rope.layout(ids: ids, saved: isExpanded ? [:] : fractions)
        memos = ids.compactMap { live[$0] }.sorted { centers[$0.id]! < centers[$1.id]! }
        var offset = scrollOffset
        if let focus, let x = centers[focus] {
            offset = max(x - (rope.end - rope.overflow), min(offset, x - rope.start))
        }
        scrollOffset = min(rope.overflow, max(0, offset))
        updateRegions()
    }

    func stackCount(_ id: String) -> Int { visible[id]?.ids.count ?? 1 }
    func isSpread(_ id: String) -> Bool { openMembers.contains(id) }
    func backingColors(_ id: String) -> [Color] {
        guard let pile = visible[id] else { return [] }
        return pile.ids.dropFirst().prefix(2).compactMap { live[$0]?.paper.accent }
    }

    func expand(_ id: String) {
        guard let pile = visible[id], pile.ids.count > 1, falling.isEmpty else { return }
        expanded = pile
        relayout(focusing: id)
    }

    func collapse() {
        guard let pile = expanded else { return }
        expanded = nil
        relayout(focusing: pile.front)
    }

    func activate(_ note: Note) {
        if stackCount(note.id) > 1 { expand(note.id) }
        else { onEdit(note) }
    }

    func merge(_ source: String, onto target: String) {
        guard source != target, let from = visible[source], let to = visible[target],
              !isExpanded, falling.isEmpty else { return }
        var positions = centers
        positions[source] = positions.removeValue(forKey: target)
        stacks.merge(from, onto: to)
        let rope = RopeTrack(width: panelWidth, count: memos.count - 1, cardWidth: size.width)
        remember(positions, on: rope)
        relayout(focusing: source)
        commitOrder(memos)
    }

    func takeOut(_ id: String, at x: CGFloat? = nil) {
        guard live[id] != nil, (isSpread(id) || stackCount(id) > 1), falling.isEmpty else { return }
        if let pile = expanded ?? visible[id], pile.front == id, pile.ids.count > 1 {
            fractions[pile.ids[1]] = fractions[id]
        }
        stacks.detach(id)
        expanded = nil
        // A detached cover should not keep sharing its former pile's anchor.
        fractions[id] = nil
        if let x, track.width > 0 { fractions[id] = Double(x / track.width) }
        defaults.set(fractions, forKey: "clipPositionsV1")
        relayout(focusing: id)
        commitOrder(memos)
    }

    func unstack(_ id: String) {
        guard let pile = visible[id], pile.ids.count > 1, falling.isEmpty else { return }
        stacks.separate(pile)
        expanded = nil
        for member in pile.ids.dropFirst() { fractions[member] = nil }
        defaults.set(fractions, forKey: "clipPositionsV1")
        relayout(focusing: id)
        commitOrder(memos)
    }

    func pan(by delta: CGFloat) {
        guard pressedID == nil, falling.isEmpty else { return }
        let next = max(0, min(maxScroll, scrollOffset + delta))
        guard next != scrollOffset else { return }
        hoverID = nil
        scrollOffset = next
        updateRegions()
    }

    func scroll(_ event: NSEvent) {
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let delta = abs(dx) >= abs(dy) ? dx : dy
        pan(by: -delta * (event.hasPreciseScrollingDeltas ? 1 : RopeTrack.minimumGap))
    }

    func center(of id: String) -> CGFloat {
        guard let x = centers[id] else { return panelWidth / 2 }
        return x - scrollOffset
    }

    func recenter() {
        guard pressedID == nil, falling.isEmpty else { return }
        if isExpanded { collapse() }
        for id in order { fractions[id] = nil }
        defaults.set(fractions, forKey: "clipPositionsV1")
        commitOrder(memos)
        relayout()
    }

    func pressed(_ id: String, pointerX: CGFloat? = nil) {
        guard falling.isEmpty, let start = centers[id] else { return }
        pressedID = id
        dragStart = start
        pointerStart = pointerX ?? center(of: id)
    }

    func drag(_ id: String, x: CGFloat, distance: CGFloat) {
        guard id == pressedID else { return }
        let dx = x - pointerStart
        // Lock a sideways drag to the rope, even when a hand arcs down along
        // the sag. A vertical pull remains reversible until mouse-up.
        if reorderID == id || (abs(dx) > 4 && abs(dx) >= max(0, distance) * 0.9) {
            if reorderID != id { reorderID = id; pull = 0 }
            let rope = track
            let intended = dragStart + dx
            let bounds = viewport
            let left = scrollOffset + bounds.minX + Layout.clipTarget.width / 2
            let right = scrollOffset + bounds.maxX - Layout.clipTarget.width / 2
            let target = rope.clamp(min(right, max(left, intended)))
            // Only one other clip can be within 15 pt. Incidental paper overlap
            // never starts a timer. Test pointer motion even at a clamped end.
            let nearby = isExpanded ? nil : clipRects.keys.first {
                $0 != id && abs(intended - centers[$0]!) <= 15 && abs(target - centers[$0]!) <= 15
            }
            considerStack(nearby, pointer: CGPoint(x: x, y: distance))
            if centers[id] != target { centers[id] = target }
        } else {
            if stackCount(id) == 1 { pull = min(110, max(0,distance)) }
        }
    }

    private func considerStack(_ target: String?, pointer: CGPoint = .zero) {
        if stackTarget == target {
            if target == nil || canStack || hypot(pointer.x - dwellOrigin.x, pointer.y - dwellOrigin.y) <= 4 { return }
        }
        dwellOrigin = pointer
        dwell?.invalidate()
        dwell = nil
        stackTarget = target
        canStack = false
        guard let target else { return }
        // Mouse-drag events stop while the pointer stays still. A timer in
        // common modes keeps firing even during AppKit event tracking.
        let timer = Timer(timeInterval: 0.35, repeats: false) { [weak self] _ in
            guard let self, self.reorderID != nil, self.stackTarget == target else { return }
            self.canStack = true
        }
        dwell = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func release(_ memo: Note) {
        guard memo.id == pressedID else { return }
        if reorderID == memo.id, let x = centers[memo.id], panelWidth > 0 {
            if canStack, let target = stackTarget {
                merge(memo.id, onto: target)
                return
            }
            if isSpread(memo.id) {
                if abs(dragStart - x) >= 24 {
                    takeOut(memo.id, at: x)
                } else { resetDrag() }
                return
            }
            let rope = track
            let positions = rope.placing(memo.id, at: x, among: centers)
            remember(positions, on: rope)
            if centers != positions { centers = positions }
            commitOrder(memos.sorted { center(of: $0.id) < center(of: $1.id) })
            reorderID = nil
            updateRegions()
        } else if pull >= Self.releaseDistance {
            onArchive(memo)
        }
        resetDrag()
    }

    private func remember(_ positions: [String: CGFloat], on rope: RopeTrack) {
        guard rope.width > 0 else { return }
        for (id, position) in positions where !isSpread(id) {
            fractions[id] = Double(position / rope.width)
        }
        defaults.set(fractions, forKey: "clipPositionsV1")
    }

    private func commitOrder(_ items: [Note]) {
        // Reorder only the visible covers. Hidden notes remain in pinOrder.
        let keys = items.filter { !isSpread($0.id) }.map(\.id)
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
        if let id = reorderID { centers[id] = dragStart }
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
