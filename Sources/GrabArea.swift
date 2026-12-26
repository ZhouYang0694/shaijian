// AppKit bridge adapted from MemoLine. The pull gesture only archives on release.
import AppKit
import SwiftUI

struct GrabArea: NSViewRepresentable {
    let memo: Note
    let line: Line
    var clip = false
    func makeNSView(context: Context) -> GrabView {
        let v = GrabView()
        v.line = line
        v.clip = clip
        v.note = memo
        return v
    }
    func updateNSView(_ view: GrabView, context: Context) { view.note = memo }
}

final class GrabView: NSView {
    weak var line: Line?
    var clip = false
    var note: Note?
    private var origin: CGPoint?
    private var moved = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let note, let line, line.falling.isEmpty else { return }
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        origin = event.locationInWindow
        moved = false
        line.pressed(note.id, pointerX: event.locationInWindow.x)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let note, let line, let origin else { return }
        let p = event.locationInWindow
        guard moved || hypot(p.x - origin.x,p.y - origin.y) > 4 else { return }
        moved = true
        let wasReady = line.pull >= Line.releaseDistance
        line.drag(note.id, x: p.x, distance: origin.y - p.y)
        if !wasReady && line.pull >= Line.releaseDistance {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { origin = nil }
        guard let note, let line, let origin, line.pressedID == note.id else { return }
        let end = event.locationInWindow
        if moved || hypot(end.x - origin.x, end.y - origin.y) > 4 {
            line.drag(note.id, x: end.x, distance: origin.y - end.y)
            line.release(note)
            return
        }
        line.resetDrag()
        if clip || line.stackCount(note.id) > 1 { line.activate(note); return }
        let p = convert(event.locationInWindow, from: nil)
        let bottom = isFlipped ? bounds.height - p.y : p.y
        let hit = 38 * line.size.scale
        if bottom < hit, p.x < hit { line.onComplete(note) }
        else if bottom < hit, line.isSpread(note.id), p.x > bounds.width - max(hit, 85 * line.size.scale) {
            line.takeOut(note.id)
        }
        else if bottom < hit, p.x > bounds.width - hit { line.copy(note) }
        else { line.onEdit(note) }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let line, let note, line.falling.isEmpty else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        if line.stackCount(note.id) > 1 {
            menu.addItem(ClosureMenuItem("展开这叠便签", symbol: "square.stack") { line.expand(note.id) })
            menu.addItem(ClosureMenuItem("取出最上面一张", symbol: "arrow.up.right") { line.takeOut(note.id) })
            if !line.isAutomatic(note.id) {
                menu.addItem(ClosureMenuItem("拆开整叠", symbol: "rectangle.split.3x1") { line.unstack(note.id) })
            }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        if line.isSpread(note.id) {
            menu.addItem(ClosureMenuItem("单独挂出", symbol: "arrow.up.right") { line.takeOut(note.id) })
        }
        if line.isExpanded {
            menu.addItem(ClosureMenuItem("收拢便签叠", symbol: "square.stack") { line.collapse() })
            menu.addItem(.separator())
        }
        menu.addItem(ClosureMenuItem("编辑", symbol: "pencil") { line.onEdit(note) })
        menu.addItem(ClosureMenuItem("复制", symbol: "square.on.square") { line.copy(note) })
        let palette = NSMenuItem(title: "换颜色", action: nil, keyEquivalent: "")
        palette.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
        let submenu = NSMenu()
        for paper in Paper.allCases {
            let item = ClosureMenuItem(paper.name) { line.onColor(note, paper.rawValue) }
            item.state = paper == note.paper ? .on : .off
            submenu.addItem(item)
        }
        palette.submenu = submenu
        menu.addItem(palette)
        menu.addItem(ClosureMenuItem("本页居中排列", symbol: "align.horizontal.center") { line.recenter() })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(note.completedAt == nil ? "标记完成" : "取消完成",
                                     symbol: "checkmark.circle") { line.onComplete(note) })
        menu.addItem(ClosureMenuItem("收好", symbol: "archivebox") { line.onArchive(note) })
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, symbol: String? = nil, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}
