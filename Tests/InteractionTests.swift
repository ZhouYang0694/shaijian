import AppKit
import SwiftUI
import Carbon
import FoundationModels

/// Native smoke test using a fresh store and preferences. Sends events only to test windows.
@main struct Check {
    @MainActor static func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    @MainActor static func dumpView(_ view: NSView, _ name: String) throws {
        guard let base = ProcessInfo.processInfo.environment["SHAIJIAN_PREVIEW_DIR"],
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: base).appendingPathComponent(name + ".png"))
    }

    @MainActor static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ShaiJianTest-\(UUID().uuidString)")
        let url = directory.appendingPathComponent("test.sqlite3")
        let name = "test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard NSScreen.main != nil else {
            print("A Mac desktop session is required for this smoke test.")
            exit(2)
        }
        let credentials = MemoryCredentials()
        let receiver = WeChatConnection(defaults: defaults, channel: FixtureChannel(), credentials: credentials)
        // Simulate a window stranded on another Space without moving the user's desktop.
        weak var stranded: LinePanel?
        let delegate = AppDelegate(defaults: defaults, weChat: receiver) { candidate in
            candidate !== stranded && candidate.isOnActiveSpace
        }
        try delegate.start(url: url, enableShortcuts: false)
        let line = delegate.line
        let store = delegate.store!
        print("Screen available, model", SystemLanguageModel.default.availability)
        let appearance = line.appearance
        print("Typography", appearance.family, appearance.noteFont.fontName, appearance.pointSize)
        precondition(appearance.pointSize == 13 && line.size == .compact)
        precondition(Layout.cardWidth == 144 && Layout.cardHeight == 100)
        if NSFontManager.shared.availableFontFamilies.contains(NoteAppearance.wenkai) {
            precondition(appearance.noteFont.familyName == NoteAppearance.wenkai)
        }
        let originalFamily = appearance.family
        delegate.openSettings()
        pause(0.65)
        precondition(delegate.settings?.isVisible == true)
        precondition(appearance.scope == .all && delegate.panel.scope == .all)
        delegate.changeScope(.desktop)
        pause(0.24)
        precondition(!line.revealed && !delegate.panel.isVisible)
        precondition(NoteAppearance(defaults: defaults).scope == .desktop)
        try dumpView(delegate.settings!.contentView!, "settings")
        delegate.changeScope(.all)
        precondition(NoteAppearance(defaults: defaults).scope == .all)
        precondition(!line.revealed && !delegate.panel.isVisible)
        appearance.select(family: "")
        appearance.setPointSize(18)
        delegate.changeSize(.large)
        pause(0.1)
        precondition(line.size == .large && appearance.pointSize == 18 && delegate.panel.frame.height == Layout.panelHeight)
        delegate.changeSize(.compact)
        let saved = NoteAppearance(defaults: defaults)
        precondition(saved.family.isEmpty && saved.noteFont.pointSize == 18)
        appearance.select(family: "Nonexistent-Font-For-Test")
        precondition(appearance.family.isEmpty)
        appearance.select(family: originalFamily)
        appearance.setPointSize(13)
        delegate.settings?.close()
        var panel: LinePanel { delegate.panel }
        func notifySpaceChange() {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification,
                                                       object: NSWorkspace.shared)
        }
        func moveAwayAndRecover(_ event: () -> Void) {
            let old = panel, host = old.contentView
            let centers = line.centers, offset = line.scrollOffset, memos = line.memos
            stranded = old
            event()
            pause(0.45)
            precondition(panel !== old && panel.isVisible && panel.isOnActiveSpace)
            precondition(panel.contentView === host && panel.onScroll != nil && line.revealed)
            precondition(!old.isVisible && old.ignoresMouseEvents && old.onScroll == nil)
            precondition(line.centers == centers && line.scrollOffset == offset && line.memos == memos)
        }
        delegate.toggle()
        pause(0.63)
        print("Empty", panel.frame.size, "controls", line.controlRects)
        precondition(line.revealed && panel.isVisible && line.memos.isEmpty)
        try dumpView(panel.contentView!, "blank")
        let visible = panel
        notifySpaceChange()
        pause(0.33)
        precondition(panel === visible, "Healthy panels should stay in place")
        moveAwayAndRecover {
            let menu = NSMenu()
            delegate.menuNeedsUpdate(menu)
            guard let i = menu.items.firstIndex(where: { $0.title.hasPrefix("展开晾衣绳") }) else {
                preconditionFailure("An off-Space window should offer Reveal")
            }
            menu.performActionForItem(at: i)
        }
        panel.orderOut(nil)
        delegate.toggle()
        pause(0.36)
        precondition(panel.isVisible && line.revealed)
        moveAwayAndRecover {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification,
                                                       object: NSWorkspace.shared)
        }
        stranded = panel
        notifySpaceChange()
        delegate.setRevealed(false)
        notifySpaceChange()
        pause(0.8)
        precondition(!line.revealed && !panel.isVisible && stranded === panel)
        moveAwayAndRecover { delegate.toggle() }
        delegate.setRevealed(false)
        pause(0.08)
        delegate.setRevealed(true)
        pause(0.55)
        precondition(panel.isVisible && line.revealed)
        print("PASS stale Space, menu, wake, hidden state and rapid reopen")

        let host = panel.contentView
        stranded = panel
        notifySpaceChange()
        delegate.changeScope(.desktop)
        let anchored = panel
        let flags = anchored.collectionBehavior
        precondition(flags.contains(.managed) && flags.contains(.fullScreenNone))
        precondition(flags.intersection([.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .moveToActiveSpace]).isEmpty)
        stranded = anchored
        notifySpaceChange()
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification,
                                                   object: NSWorkspace.shared)
        pause(0.82)
        precondition(line.revealed && panel === anchored && panel.isVisible && panel.contentView === host)
        delegate.toggle()
        delegate.changeScope(.all)
        pause(0.4)
        precondition(!panel.isVisible && !line.revealed && panel.contentView === host)
        precondition(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        delegate.toggle()
        pause(0.56)
        precondition(panel.isVisible && line.revealed)
        print("PASS desktop-only scope, stable window during Space changes, persisted scope and hidden switch")
        delegate.openEditor()
        pause(0.35)
        let field = delegate.editor.state!.field!
        let composer = delegate.editor.panel!
        print("Composer key",composer.isKeyWindow,"responder",composer.firstResponder === field)
        precondition(composer.firstResponder === field)
        try dumpView(composer.contentView!, "editor")
        func key(_ code: Int, flags: NSEvent.ModifierFlags = [], panel: NSWindow) {
            let e = NSEvent.keyEvent(with:.keyDown, location:.zero, modifierFlags: flags,
                                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,
                                    context:nil,characters:code == kVK_Escape ? "\u{1b}" : "\r",
                                    charactersIgnoringModifiers:"\r",isARepeat:false,keyCode: UInt16(code))!
            panel.sendEvent(e)
            pause(0.08)
        }
        key(kVK_Return,panel:composer)
        precondition(delegate.history.notes.isEmpty && delegate.editor.panel != nil)
        field.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0),
                            replacementRange: NSRange(location:NSNotFound,length:0))
        precondition(field.hasMarkedText())
        appearance.setPointSize(16)
        pause(0.1)
        precondition(field.hasMarkedText() && field.string == "拼音", "Font change interrupted marked text")
        key(kVK_Return,panel:composer)
        precondition(delegate.history.notes.isEmpty && delegate.editor.panel === composer)
        field.unmarkText()
        pause(0.10)
        precondition(field.typingAttributes[.font] as? NSFont == appearance.readingFont)
        // A synthetic marked range has no real IME candidate list. After
        // unmarking, check ordinary draft preservation separately.
        field.string = "未提交草稿"
        field.didChangeText()
        let committed = field.string
        appearance.setPointSize(13)
        pause(0.1)
        precondition(field.string == committed && field.model?.text == committed, "After size change: \(field.string.debugDescription)")
        print("PASS appearance preview, persistence, fallback and IME-safe changes")
        field.string = ""
        field.didChangeText()
        field.insertText("把周日的天空调成一组色卡", replacementRange: NSRange(location:NSNotFound,length:0))
        key(kVK_Return,flags:[.shift],panel:composer)
        field.insertText("#灵感",replacementRange:NSRange(location:NSNotFound,length:0))
        print("Line break",field.string.debugDescription)
        precondition(field.string.contains("\n"))
        try dumpView(composer.contentView!, "editorFilled")
        key(kVK_Return,panel:composer)
        pause(0.48)
        let note = delegate.history.notes.first!
        precondition(note.tags == ["灵感"] && line.memos.count == 1 && delegate.editor.panel == nil)
        for text in ["带上咖啡，去江边散步 #周末","把会议笔记整理成时间线 #设计","下次旅行，去看一场北极光 #旅行","做一个记录日落的相册 #灵感"] {
            _ = try store.create(text:text,color:line.activeCount)
            delegate.history.notes = try store.all()
            line.sync(delegate.history.notes)
        }
        pause(1.05)
        print("Line",line.hitRects,"Controls",line.controlRects)
        try dumpView(panel.contentView!, "line")
        precondition(line.hitRects.count == line.memos.count && line.controlRects.count >= 2)
        for card in line.memos {
            let x = line.center(of: card.id)
            let y = Layout.ropeY(x: x, width: panel.frame.width)
            precondition(delegate.updateHover(at: CGPoint(x: x,y: y-8)), "Missing clip target")
        }
        let point = line.hitRects[note.id]!
        let down = CGPoint(x:point.midX,y:panel.frame.height - point.midY)
        let root = panel.contentView!
        let local = root.convert(down,from:nil)
        let found = root.hitTest(root.isFlipped ? local : down)
        print("Hit",String(describing: found))
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint) {
            let e = NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,
                eventNumber:1,clickCount:1,pressure:1)!
            panel.sendEvent(e)
            pause(0.04)
        }
        let originX = line.center(of: note.id)
        let moveLeft = originX > 260 ? -37.0 : 37.0
        let side = CGPoint(x:down.x-37,y:down.y)
        let finish = CGPoint(x:side.x+moveLeft,y:side.y-12)
        mouse(.leftMouseDown,side)
        mouse(.leftMouseDragged,finish)
        mouse(.leftMouseUp,finish)
        pause(0.29)
        precondition(abs(line.center(of: note.id) - (originX + moveLeft)) < 0.01, "Off-center drag")
        let pinX = line.center(of: note.id)
        let peg = CGPoint(x:pinX,y:panel.frame.height - Layout.ropeY(x:pinX,width:panel.frame.width) + 4)
        let to = CGPoint(x:peg.x-moveLeft,y:peg.y)
        mouse(.leftMouseDown,peg)
        precondition(line.pressedID == note.id, "Peg should be draggable")
        mouse(.leftMouseDragged,to)
        mouse(.leftMouseUp,to)
        pause(0.33)
        precondition(abs(line.center(of: note.id) - originX) < 0.01)
        print("PASS free placement using body and clip")
        if line.memos.count >= 2 {
            let other = line.memos[1]
            let to = CGPoint(x: line.center(of: other.id), y: down.y)
            mouse(.leftMouseDown, down)
            mouse(.leftMouseDragged, to)
            precondition(line.stackTarget == other.id && !line.canStack)
            pause(0.39)
            precondition(line.canStack)
            try dumpView(panel.contentView!, "ready")
            mouse(.leftMouseUp, to)
            pause(0.6)
            precondition(line.stackCount(note.id) == 2 && !line.memos.contains(other))
            precondition(line.activeCount == delegate.history.notes.count)
            try dumpView(panel.contentView!, "stack")
            let point = line.hitRects[note.id]!
            let cover = CGPoint(x: point.midX, y: panel.frame.height - point.midY)
            mouse(.leftMouseDown, cover)
            mouse(.leftMouseUp, cover)
            pause(0.64)
            precondition(line.isExpanded && line.memos.contains(other))
            moveAwayAndRecover {
                for _ in 0..<4 { notifySpaceChange() }
            }
            precondition(line.isExpanded && line.memos.contains(other))
            let stackPositions = line.centers
            delegate.changeScope(.desktop)
            delegate.changeScope(.all)
            pause(0.22)
            precondition(line.isExpanded && line.centers == stackPositions && panel.contentView === root)
            try dumpView(panel.contentView!, "spread")
            let card = line.hitRects[other.id]!
            let take = CGPoint(x: card.maxX - 19, y: panel.frame.height - card.maxY + 15)
            mouse(.leftMouseDown, take)
            mouse(.leftMouseUp, take)
            pause(0.45)
            precondition(!line.isExpanded && line.memos.contains(other) && line.stackCount(note.id) == 1)
            line.recenter()
            pause(0.4)
            print("PASS drag to stack, expand and extract by clicking the card")
        }
        let downNow = line.hitRects[note.id]!
        let current = CGPoint(x: downNow.midX, y: panel.frame.height - downNow.midY)
        let bounds = line.hitRects[note.id]!
        let edge = CGPoint(x: bounds.maxX - 1, y: bounds.midY)
        precondition(delegate.updateHover(at: edge))
        for _ in 0..<30 {
            precondition(delegate.updateHover(at: .init(x:bounds.maxX + 2, y:bounds.midY)))
            precondition(line.hoverID == note.id)
        }
        precondition(!delegate.updateHover(at: .init(x:bounds.maxX+7, y:bounds.midY)))
        precondition(line.hoverID == nil)
        print("PASS hover stability at edge")
        mouse(.leftMouseDown,current)
        print("Pressed",line.pressedID ?? "none")
        precondition(line.pressedID == note.id)
        mouse(.leftMouseDragged,.init(x:current.x,y:current.y-36))
        mouse(.leftMouseUp,.init(x:current.x,y:current.y-36))
        precondition(line.activeCount == delegate.history.notes.count)
        pause(0.36)
        mouse(.leftMouseDown,current)
        let below = CGPoint(x:current.x,y:current.y-75)
        mouse(.leftMouseDragged,below)
        print("Drag",line.pull)
        precondition(line.pull > Line.releaseDistance)
        try dumpView(panel.contentView!, "pull")
        mouse(.leftMouseUp,below)
        pause(0.64)
        let archived = try store.all().first { $0.id == note.id }!
        precondition(archived.archivedAt != nil && archived.completedAt == nil && line.activeCount == delegate.history.notes.count - 1)
        delegate.archive(archived)
        pause(0.38)
        precondition(line.memos.last?.id == note.id)
        delegate.complete(note)
        precondition(line.memos.last?.completedAt != nil)
        delegate.toggle()
        pause(0.37)
        precondition(!panel.isVisible && !line.revealed)
        delegate.openEditor()
        pause(0.15)
        let editing = delegate.editor.panel!
        key(kVK_Escape,panel:editing)
        precondition(delegate.editor.panel == nil && !line.revealed)
        delegate.openBook()
        pause(0.48)
        try dumpView(delegate.book!.contentView!, "history")
        delegate.book?.close()
        let count = Int(line.panelWidth / (line.size.width * 0.6))
        for i in 0..<count { try store.create(text:"测试便签 \(i)",color:i%5) }
        delegate.history.notes = try store.all()
        line.sync(delegate.history.notes)
        line.recenter()
        delegate.toggle()
        pause(0.75)
        precondition(line.memos.count == line.activeCount && line.maxScroll == 0)
        let back = line.memos[1], front = line.memos[2]
        let backRect = line.hitRects[back.id]!, frontRect = line.hitRects[front.id]!
        precondition(backRect.intersects(frontRect))
        let seam = backRect.intersection(frontRect)
        let shared = CGPoint(x: seam.midX, y: seam.midY)
        let exposed = CGPoint(x: backRect.minX + 16, y: backRect.midY)
        _ = delegate.updateHover(at: .zero)
        precondition(delegate.updateHover(at: shared) && line.hoverID == front.id)
        let stationary = line.centers
        precondition(delegate.updateHover(at: exposed) && line.hoverID == back.id)
        precondition(delegate.updateHover(at: shared) && line.hoverID == back.id)
        root.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        try dumpView(root, "overlap")
        let sharedPoint = CGPoint(x: shared.x, y: panel.frame.height - shared.y)
        mouse(.leftMouseDown, sharedPoint)
        precondition(line.pressedID == back.id, "Wrong card received a click after raising it")
        line.resetDrag()
        mouse(.leftMouseUp, sharedPoint)
        precondition(line.centers == stationary)
        _ = delegate.updateHover(at: .zero)
        precondition(line.hoverID == nil && delegate.updateHover(at: shared) && line.hoverID == front.id)
        for card in line.memos {
            let rect = line.clipRects[card.id]!
            precondition(delegate.updateHover(at: CGPoint(x: rect.midX, y: rect.midY)) && line.hoverID == card.id)
        }
        print("PASS hit order, temporary hover and exposed clips")
        for i in 0..<Int(line.panelWidth / 40) { try store.create(text:"侧滑测试 \(i)",color:i%5) }
        delegate.history.notes = try store.all()
        line.sync(delegate.history.notes)
        pause(0.66)
        precondition(line.maxScroll > 0 && line.memos.count == line.activeCount)
        precondition(line.controlRects.count == 4, "Scroll controls missing")
        precondition(line.onScreen.count < line.memos.count)
        try dumpView(root, "overflow")
        let rightArrow = line.controlRects.filter { $0.midX > line.panelWidth / 2 }.max(by: { $0.midY < $1.midY })!
        let arrow = CGPoint(x: rightArrow.midX, y: panel.frame.height - rightArrow.midY)
        mouse(.leftMouseDown, arrow)
        mouse(.leftMouseUp, arrow)
        pause(0.25)
        precondition(line.scrollOffset > 0)
        line.pan(by: line.maxScroll)
        pause(0.20)
        precondition(line.clipRects[line.memos.last!.id] != nil && line.clipRects[line.memos.first!.id] == nil)
        moveAwayAndRecover { notifySpaceChange() }
        let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                            wheel1: 0, wheel2: 85, wheel3: 0)!
        panel.sendEvent(NSEvent(cgEvent: wheel)!)
        pause(0.15)
        precondition(line.scrollOffset < line.maxScroll, "Horizontal wheel event was not routed")
        try dumpView(root, "scrolled")
        precondition(line.memos.allSatisfy { line.stackCount($0.id) == 1 })
        print("PASS continuous rope, arrow, event routing and scrolling")
        let reloaded = Line(defaults:defaults)
        reloaded.resize(width:line.panelWidth)
        reloaded.sync(try store.all())
        precondition(reloaded.memos == line.memos)
        delegate.toggle()
        pause(0.37)
        delegate.openEditor()
        pause(0.12)
        let new = delegate.editor.panel!
        let pending = delegate.editor.state!.field!
        pending.insertText("保持隐藏 #测试", replacementRange:NSRange(location:NSNotFound,length:0))
        key(kVK_Return,panel:new)
        precondition(!line.revealed && !panel.isVisible && line.memos.last?.text == "保持隐藏 #测试")
        print("PASS marked text, hidden save, restore display order")
        try checkWeChat(delegate, credentials, defaults)
        try checkRecovery()
        print("PASS native panel, editor, Return, Shift-Return, Esc, drag, restore, complete, overlap, scrolling and book.")
    }
}
