// Menu bar and panel lifecycle adapted from xbsheng/MemoLine.
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let line: Line
    let editor: MemoEditor
    let history = HistoryModel()
    let weChat: WeChatConnection
    private(set) var weChatWindow: NSWindow?
    private(set) var store: NoteStore!
    private(set) var panel: LinePanel!
    private(set) var book: NSWindow?
    private(set) var settings: NSWindow?
    private(set) var statusItem: NSStatusItem!
    private var mouseTimer: Timer?
    private var visibilityTask: Task<Void, Never>?
    private let isOnCurrentSpace: @MainActor (LinePanel) -> Bool
    private var acknowledgment: Timer?
    private(set) var toggleKey: HotKey?
    private(set) var newKey: HotKey?
    private var lastArchive: String?
    private var initialized = false

    init(defaults: UserDefaults = .standard, weChat: WeChatConnection? = nil,
         isOnCurrentSpace: @escaping @MainActor (LinePanel) -> Bool = { $0.isOnActiveSpace }) {
        self.isOnCurrentSpace = isOnCurrentSpace
        self.weChat = weChat ?? WeChatConnection(defaults: defaults)
        line = Line(defaults: defaults)
        editor = MemoEditor(appearance: line.appearance)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try start(url: NoteStore.defaultURL())
            if !UserDefaults.standard.bool(forKey: "firstOpen") {
                UserDefaults.standard.set(true, forKey: "firstOpen")
                // First run only. Saving never changes the visibility the user chose.
                setRevealed(true)
                openEditor()
            }
        } catch {
            showError(error.localizedDescription)
            NSApp.terminate(nil)
        }
    }

    func start(url: URL, enableShortcuts: Bool = true) throws {
        store = try NoteStore(url: url)
        history.notes = try store.all()
        let host = NSHostingView(rootView: LineView(line: line))
        host.sizingOptions = []
        panel = LinePanel(content: host, scope: line.appearance.scope)
        panel.placeOnScreen()
        line.resize(width: panel.frame.width)
        line.sync(history.notes)
        panel.onScroll = { [weak self] event in self?.line.scroll(event) }
        line.onEdit = { [weak self] note in self?.openEditor(note) }
        line.onHistory = { [weak self] in self?.openBook() }
        line.onHide = { [weak self] in self?.setRevealed(false) }
        line.onArchive = { [weak self] note in self?.archive(note) }
        line.onComplete = { [weak self] note in self?.complete(note) }
        line.onColor = { [weak self] note, color in
            guard let self else { return }
            self.change { try self.store.update(id: note.id, text: note.text, color: color) }
            if self.editor.state?.original?.id == note.id,
               let saved = self.history.notes.first(where: { $0.id == note.id }) {
                self.editor.state?.paper = saved.paper
            }
        }
        setUpMenu()
        if enableShortcuts { registerShortcuts() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        resetIcon()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        weChat.onLetter = { [weak self] letter in
            guard let self else { throw CancellationError() }
            guard let note = try self.store.createFromWeChat(text: letter.text, color: self.history.notes.count % 5,
                                                            receipt: letter.receipt) else { return false }
            self.apply(note, forward: true)
            self.flashSaved()
            return true
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resumeAfterWake),
                                                         name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(scheduleSpaceCheck),
                                                         name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        initialized = true
        weChat.resume()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if initialized { openEditor() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard editor.state?.dirty == true else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "有一张便签还没保存"
        alert.informativeText = "继续编辑可以保留刚才输入的内容。"
        alert.addButton(withTitle: "继续编辑")
        alert.addButton(withTitle: "放弃并退出")
        alert.window.level = .modalPanel
        if alert.runModal() == .alertSecondButtonReturn { return .terminateNow }
        editor.panel?.makeKeyAndOrderFront(nil)
        return .terminateCancel
    }

    func openEditor(_ note: Note? = nil) {
        let screen = LinePanel.screenUnderPointer()
        editor.open(note: note, color: history.notes.count % 5, screen: screen,
                    toggleTitle: (toggleKey != nil ? Shortcut.read(new: false)?.display : nil)) { [weak self] text, color in
            guard let self else { return }
            if let note {
                self.apply(try self.store.update(id: note.id, text: text, color: color))
            } else {
                let new = try self.store.create(text: text, color: color)
                self.apply(new, forward: true)
            }
            self.flashSaved()
        }
    }

    // Use the committed row directly. A failed write leaves the existing views untouched.
    private func apply(_ note: Note, forward: Bool = false, drop: Bool = false) {
        if let i = history.notes.firstIndex(where: { $0.id == note.id }) {
            history.notes[i] = note
        } else {
            history.notes.insert(note, at: 0)
        }
        line.sync(history.notes, bringForward: forward ? note.id : nil, dropping: drop ? note.id : nil)
        if drop { lastArchive = note.id }
        else if lastArchive == note.id && note.archivedAt == nil { lastArchive = nil }
    }

    private func change(forward: Bool = false, drop: Bool = false, _ operation: () throws -> Note) {
        do { apply(try operation(), forward: forward, drop: drop) }
        catch { showError(error.localizedDescription) }
    }

    func archive(_ note: Note) {
        if note.archivedAt == nil {
            change(drop: true) { try store.archive(id: note.id) }
        } else {
            change(forward: true) { try store.restore(id: note.id) }
        }
    }

    func complete(_ note: Note) {
        change { try store.setCompleted(id: note.id, completed: note.completedAt == nil) }
    }

    private func placeLine(on screen: NSScreen?, sizeChanged: Bool = false) {
        panel.placeOnScreen(screen)
        // Resizing the model also collapses an open stack. A Space switch on
        // the same display should only reposition the window.
        if sizeChanged || line.panelWidth != panel.frame.width {
            line.resize(width: panel.frame.width)
        }
    }

    @objc private func screenChanged() {
        guard panel != nil else { return }
        placeLine(on: panel.screen ?? LinePanel.screenUnderPointer())
        scheduleSpaceCheck()
    }

    // On another Space a desktop-only panel is deliberately out of view.
    // Keep its existing order and let macOS carry it back with the desktop.
    private var lineIsShown: Bool {
        guard line.revealed, panel.isVisible, !NSApp.isHidden else { return false }
        return panel.scope == .desktop || isOnCurrentSpace(panel)
    }

    func changeScope(_ scope: LineScope) {
        guard scope != panel.scope else { return }
        visibilityTask?.cancel()
        let screen = panel.screen ?? LinePanel.screenUnderPointer()
        line.appearance.setScope(scope)
        replacePanel(for: scope)
        if line.revealed {
            orderLine(on: screen)
            scheduleSpaceCheck()
        } else {
            placeLine(on: screen)
        }
    }

    // AppKit can retain a window's old Space assignment even after its flags
    // change. Replace the window on explicit mode changes or all-Spaces recovery.
    private func replacePanel(for scope: LineScope) {
        line.resetDrag()
        line.hoverID = nil
        panel = panel.replacement(for: scope)
    }

    private func presentLine(on screen: NSScreen?) {
        if panel.scope == .all && !isOnCurrentSpace(panel) {
            replacePanel(for: .all)
        }
        orderLine(on: screen)
    }

    private func orderLine(on screen: NSScreen?) {
        placeLine(on: screen)
        panel.orderFrontRegardless()
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
    }

    @objc private func scheduleSpaceCheck() {
        guard panel.scope == .all, line.revealed else { return }
        visibilityTask?.cancel()
        visibilityTask = Task { [weak self] in
            // AppKit can deliver the notification before a full-screen transition
            // settles. Coalesce rapid swipes and allow a bounded second check.
            for delay in [220, 480] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, self.panel.scope == .all, self.line.revealed, !NSApp.isHidden else { return }
                guard let screen = self.panel.screen ?? LinePanel.screenUnderPointer() else { continue }
                if self.lineIsShown {
                    self.placeLine(on: screen)
                } else {
                    self.presentLine(on: screen)
                }
            }
        }
    }

    func toggle() { setRevealed(!lineIsShown) }
    func setRevealed(_ on: Bool) {
        if on {
            guard !lineIsShown else { return }
            visibilityTask?.cancel()
            if NSApp.isHidden { NSApp.unhideWithoutActivation() }
            presentLine(on: LinePanel.screenUnderPointer())
            line.revealed = true
            if mouseTimer == nil {
                let timer = Timer(timeInterval: 1.0 / 40, target: self,
                                  selector: #selector(trackCursor), userInfo: nil, repeats: true)
                RunLoop.main.add(timer, forMode: .common)
                mouseTimer = timer
            }
            scheduleSpaceCheck()
        } else {
            guard line.revealed else { return }
            visibilityTask?.cancel()
            line.revealed = false
            line.resetDrag()
            panel.ignoresMouseEvents = true
            mouseTimer?.invalidate()
            mouseTimer = nil
            line.hoverID = nil
            visibilityTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
                guard let self, !self.line.revealed else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    // Keep desktop and other apps clickable through all the empty space.
    @objc private func trackCursor() {
        guard line.revealed, line.pressedID == nil else { return }
        if panel.scope == .desktop && !panel.occlusionState.contains(.visible) { return }
        let p = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        let point = CGPoint(x: p.x, y: panel.frame.height - p.y)
        let hit = updateHover(at: point)
        if panel.ignoresMouseEvents == hit { panel.ignoresMouseEvents = !hit }
    }

    // One source of truth for hover and event routing. A small exit margin
    // suppresses edge jitter. Only publish an actual change of hovered card.
    func updateHover(at point: CGPoint) -> Bool {
        let current = line.hoverID
        // Clips remain reachable above overlapping paper. Otherwise follow
        // the drawing order and keep the raised card active across its body.
        let id: String?
        if let clip = line.clipRects.first(where: { $0.value.contains(point) }) {
            id = clip.key
        } else if let current, let rect = line.hitRects[current],
                  rect.insetBy(dx: -4, dy: -4).contains(point) {
            id = current
        } else {
            id = line.memos.last { line.hitRects[$0.id]?.contains(point) == true }?.id
        }
        if current != id { line.hoverID = id }
        return id != nil || line.controlRects.contains { $0.insetBy(dx: -2, dy: -2).contains(point) }
    }

    func changeSize(_ size: Layout.Size) {
        guard line.size != size else { return }
        Layout.size = size
        line.size = size
        placeLine(on: panel.screen ?? LinePanel.screenUnderPointer(), sizeChanged: true)
    }

    @objc private func resumeAfterWake() {
        scheduleSpaceCheck()
        weChat.didWake()
    }

    func openWeChat() {
        if weChatWindow == nil {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: WeChatView.size),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "晒笺 · 微信连接"
            window.contentView = NSHostingView(rootView: WeChatView(connection: weChat))
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.delegate = self
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.center()
            weChatWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        weChatWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === weChatWindow {
            weChat.cancelPairing()
        }
    }

    @objc func openSettings() {
        if settings == nil {
            let view = AppearanceView(appearance: line.appearance, line: line,
                                      changeSize: { [weak self] in self?.changeSize($0) },
                                      changeScope: { [weak self] in self?.changeScope($0) })
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: AppearanceView.windowSize),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "晒笺 · 外观设置"
            window.contentView = NSHostingView(rootView: view)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.center()
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    func openBook() {
        if book == nil {
            let view = HistoryView(model: history, appearance: line.appearance, onEdit: { [weak self] in self?.openEditor($0) },
                onToggleArchive: { [weak self] in self?.archive($0) },
                onExport: { [weak self] in self?.chooseExport() },
                onNew: { [weak self] in self?.openEditor() },
                onToggleComplete: { [weak self] in self?.complete($0) })
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 570),
                                  styleMask: [.closable,.titled,.miniaturizable,.resizable],
                                  backing: .buffered, defer: false)
            window.title = "晒笺 · 便签本"
            window.contentView = host
            window.contentMinSize = NSSize(width: 750, height: 490)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.center()
            book = window
        }
        NSApp.activate(ignoringOtherApps: true)
        book?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === book || window === settings || window === weChatWindow {
            window.level = .init(rawValue: NSWindow.Level.floating.rawValue + 1)
        }
    }
    func windowDidResignKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === book || window === settings || window === weChatWindow { window.level = .normal }
    }

    private func chooseExport() {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("全部便签与操作记录（JSON）", symbol: "curlybraces") { [weak self] in self?.exportJSON() })
        menu.addItem(ClosureMenuItem("导出到文件夹（Obsidian Markdown）", symbol: "folder") { [weak self] in self?.exportMarkdown() })
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private func exportJSON() {
        NSApp.activate(ignoringOtherApps: true)
        let save = NSSavePanel()
        save.allowedContentTypes = [.json]
        save.nameFieldStringValue = "晒笺-\(Date().formatted(.iso8601.year().month().day())).json"
        save.title = "导出全部便签与操作记录"
        guard save.runModal() == .OK, let url = save.url else { return }
        do {
            try store.exportJSON(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { showError(error.localizedDescription) }
    }

    private func exportMarkdown() {
        NSApp.activate(ignoringOtherApps: true)
        let save = NSOpenPanel()
        save.title = "选择导出位置"
        save.message = "将创建一个新文件夹，每张便签保存为一个 Markdown 文件。可选择 Obsidian 仓库。"
        save.canChooseDirectories = true
        save.canChooseFiles = false
        save.allowsMultipleSelection = false
        save.canCreateDirectories = true
        save.prompt = "导出"
        guard save.runModal() == .OK, let url = save.url else { return }
        do {
            let folder = try store.exportMarkdown(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch { showError(error.localizedDescription) }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "晒笺"
        alert.informativeText = message
        alert.addButton(withTitle: "知道了")
        alert.window.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }


    private func registerShortcuts() {
        newKey = nil
        toggleKey = nil
        if let key = Shortcut.read(new: true) {
            newKey = HotKey(key) { [weak self] in self?.openEditor() }
        }
        if let key = Shortcut.read(new: false) {
            toggleKey = HotKey(key) { [weak self] in self?.toggle() }
        }
        line.newKeyTitle = newKey != nil ? (Shortcut.read(new: true)?.display ?? "点此新建") : "点此新建"
    }

    private func changeShortcut(new: Bool) {
        newKey = nil
        toggleKey = nil
        ShortcutRecorder.shared.record { [weak self] result in
            guard let self else { return }
            if let desired = result {
                if let desired, let other = Shortcut.read(new: !new), desired.keyCode == other.keyCode,
                   desired.modifiers == other.modifiers {
                    self.registerShortcuts()
                    self.showError("两个操作不能使用相同的快捷键。")
                    return
                }
                let existing = Shortcut.read(new: new)
                Shortcut.set(desired, new: new)
                self.registerShortcuts()
                if desired != nil && (new ? self.newKey : self.toggleKey) == nil {
                    Shortcut.set(existing, new: new)
                    self.registerShortcuts()
                    self.showError("这个快捷键可能已被占用，请试试其他组合。")
                }
            } else { self.registerShortcuts() }
        }
    }

    private func resetIcon() {
        let icon = NSImage(size: NSSize(width: 21, height: 18), flipped: true) { _ in
            NSColor.black.setStroke()
            let outline = NSBezierPath()
            outline.move(to: .init(x: 1.5, y: 4.5))
            outline.line(to: .init(x: 19.5, y: 4.5))
            outline.move(to: .init(x: 4.5, y: 4.5))
            outline.line(to: .init(x: 4.5, y: 15.5))
            outline.line(to: .init(x: 16.5, y: 15.5))
            outline.line(to: .init(x: 16.5, y: 4.5))
            outline.lineJoinStyle = .round
            outline.lineWidth = 1.5
            outline.stroke()
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 7.5, y: 2.5, width: 6, height: 4),
                         xRadius: 0.7, yRadius: 0.7).fill()
            return true
        }
        icon.isTemplate = true
        statusItem.button?.image = icon
        statusItem.button?.toolTip = "晒笺 · 晾衣绳便签"
        statusItem.button?.setAccessibilityLabel("晒笺")
    }

    private func flashSaved() {
        acknowledgment?.invalidate()
        let symbol = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "已保存")
        symbol?.isTemplate = true
        statusItem.button?.image = symbol
        acknowledgment = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.resetIcon() }
        }
    }

    private func setUpMenu() {
        let main = NSMenu()
        let app = NSMenu(title: "晒笺")
        let first = NSMenuItem()
        first.submenu = app
        main.addItem(first)
        app.addItem(withTitle: "外观设置…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "退出晒笺", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z").keyEquivalentModifierMask = [.command,.shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let item = NSMenuItem()
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = NSMenuItem(title: "晒笺    ·    晾晒中 \(line.activeCount) 张", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        let create = ClosureMenuItem("新建便签", symbol: "square.and.pencil") { [weak self] in self?.openEditor() }
        let show = !lineIsShown
        let toggle = ClosureMenuItem(show ? "展开晾衣绳" : "收起晾衣绳",
                                     symbol: show ? "chevron.down" : "chevron.up") { [weak self] in
            self?.setRevealed(show)
        }
        for (item, new, key) in [(create, true, newKey), (toggle, false, toggleKey)] {
            if let combo = Shortcut.read(new: new) {
                if key == nil { item.title += "（快捷键已占用）" }
                else if combo.key.count == 1 {
                    item.keyEquivalent = combo.key
                    item.keyEquivalentModifierMask = combo.modifiers
                }
            }
            menu.addItem(item)
        }
        menu.addItem(ClosureMenuItem("便签本与回顾", symbol: "books.vertical") { [weak self] in self?.openBook() })
        if let id = lastArchive, let note = history.notes.first(where: { $0.id == id && $0.archivedAt != nil }) {
            menu.addItem(ClosureMenuItem("挂回刚收好的便签", symbol: "arrow.uturn.backward") { [weak self] in self?.archive(note) })
        }
        menu.addItem(.separator())
        func submenu(_ title: String, _ symbol: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            let sub = NSMenu()
            sub.autoenablesItems = false
            item.submenu = sub
            menu.addItem(item)
            return sub
        }
        let export = submenu("导出全部便签", "square.and.arrow.up")
        export.addItem(ClosureMenuItem("便签与操作记录（JSON）…") { [weak self] in self?.exportJSON() })
        export.addItem(ClosureMenuItem("Obsidian Markdown…") { [weak self] in self?.exportMarkdown() })
        if line.isExpanded {
            menu.addItem(ClosureMenuItem("收拢便签叠", symbol: "square.stack") { [weak self] in self?.line.collapse() })
        }
        let tidy = ClosureMenuItem("居中排列", symbol: "align.horizontal.center") { [weak self] in
            self?.line.recenter()
        }
        tidy.isEnabled = !line.memos.isEmpty
        menu.addItem(tidy)
        let chatSymbol = weChat.phase == .failed ? "exclamationmark.bubble" : "bubble.left.and.bubble.right"
        let chat = ClosureMenuItem("微信连接…", symbol: chatSymbol) { [weak self] in self?.openWeChat() }
        chat.state = weChat.phase == .online ? .on : .off
        menu.addItem(chat)
        menu.addItem(ClosureMenuItem("外观设置…", symbol: "textformat.size", key: ",") { [weak self] in
            self?.openSettings()
        })
        let sizes = submenu("便签大小", "rectangle.3.group")
        for size in Layout.Size.allCases {
            let option = ClosureMenuItem(size.label) { [weak self] in
                self?.changeSize(size)
            }
            option.state = size == Layout.size ? .on : .off
            sizes.addItem(option)
        }
        let keys = submenu("快捷键", "keyboard")
        for (name, new) in [("新建便签",true), ("收放晾衣绳",false)] {
            let shortcut = Shortcut.read(new: new)?.display ?? "已停用"
            keys.addItem(ClosureMenuItem("\(name)    \(shortcut)…") { [weak self] in self?.changeShortcut(new: new) })
        }
        keys.addItem(.separator())
        keys.addItem(ClosureMenuItem("恢复默认快捷键") { [weak self] in
            Shortcut.set(.newNote, new: true)
            Shortcut.set(.standard, new: false)
            self?.registerShortcuts()
        })
        let login = ClosureMenuItem("登录时启动") { [weak self] in
            do {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
                else { try SMAppService.mainApp.register() }
            } catch { self?.showError("无法更改登录项。请把晒笺移入「应用程序」文件夹后重试。") }
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("使用说明", symbol: "questionmark.circle") { [weak self] in
            if let url = Bundle.main.url(forResource: "使用说明", withExtension: "txt") {
                NSWorkspace.shared.open(url)
            } else { self?.openBook() }
        })
        menu.addItem(ClosureMenuItem("退出晒笺", key: "q") { NSApp.terminate(nil) })
    }
}
