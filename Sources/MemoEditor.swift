// AppKit text editing bridge derived from MemoLine's MemoEditor.
import AppKit
import SwiftUI
import Carbon

final class ComposerModel: ObservableObject {
    let original: Note?
    @Published var text: String
    @Published var paper: Paper
    @Published var problem: String?
    var toggleTitle: String?
    var save: (String, Int) throws -> Void = { _,_ in }
    var dismiss: () -> Void = {}
    weak var field: NoteField?
    var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var dirty: Bool { text != (original?.text ?? "") || (original != nil && paper != original?.paper) }

    init(note: Note?, color: Int) {
        original = note
        text = note?.text ?? ""
        paper = note?.paper ?? Paper(rawValue: color) ?? .lemon
    }

    func submit() {
        guard !empty else { field?.window?.makeFirstResponder(field); return }
        do {
            try save(text, paper.rawValue)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

final class ComposerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command,.control,.option,.shift]) == [.command],
           event.charactersIgnoringModifiers == "w" {
            if let state = (firstResponder as? NoteField)?.model {
                if state.dirty { state.problem = "按回车保存，或按 Esc 放弃" }
                else { state.dismiss() }
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class MemoEditor {
    private let appearance: NoteAppearance
    init(appearance: NoteAppearance) { self.appearance = appearance }

    private(set) var panel: ComposerPanel?
    private(set) var state: ComposerModel?
    static let size = NSSize(width: 458, height: 255)

    func open(note: Note?, color: Int, screen: NSScreen?, toggleTitle: String?,
              save: @escaping (String, Int) throws -> Void) {
        if let panel, let state {
            if state.original?.id == note?.id || state.dirty {
                if state.original?.id != note?.id { state.problem = "先保存这张便签，或按 Esc 取消" }
                panel.makeKeyAndOrderFront(nil)
                panel.makeFirstResponder(state.field)
                return
            }
            close()
        }
        let draft = ComposerModel(note: note, color: color)
        state = draft
        draft.toggleTitle = toggleTitle
        draft.save = save
        draft.dismiss = { [weak self] in self?.close() }
        let frame = NSRect(origin: .zero, size: Self.size)
        let host = NSHostingView(rootView: EditorView(model: draft, appearance: appearance))
        host.sizingOptions = []
        host.frame = frame
        let window = ComposerPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        window.title = note == nil ? "晒笺 · 新便签" : "晒笺 · 编辑"
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 3)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.moveToActiveSpace, .ignoresCycle, .fullScreenAuxiliary]
        window.contentView = host
        panel = window
        if let area = screen?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: floor(area.midX - frame.width/2),
                                          y: floor(area.midY - frame.height/2 + min(54,area.height * 0.04))))
        } else { window.center() }
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        if let field = draft.field { window.makeFirstResponder(field) }
        DispatchQueue.main.async { [weak window, weak draft] in
            guard let window, window.isVisible, let field = draft?.field else { return }
            window.makeFirstResponder(field)
            field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
            field.scrollRangeToVisible(field.selectedRange())
        }
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel?.close()
        panel = nil
        state = nil
    }
}

struct EditorView: View {
    @ObservedObject var model: ComposerModel
    @ObservedObject var appearance: NoteAppearance
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 29, style: .continuous)
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 19)).foregroundStyle(model.paper.accent)
                    .shadow(color: model.paper.accent.opacity(0.4), radius: 4)
                Text(model.original == nil ? "新便签" : "编辑便签")
                    .font(.system(size: 15, weight: .semibold))
                if let shortcut = model.toggleTitle {
                    Text("\(shortcut) 收放晾衣绳")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer()
                ForEach(Paper.allCases) { option in
                    Button {
                        model.paper = option
                        model.field?.window?.makeFirstResponder(model.field)
                    } label: {
                        Circle().fill(option.accent)
                            .overlay(Circle().strokeBorder(.white.opacity(0.45), lineWidth: 0.8))
                            .frame(width: 17, height: 17)
                            .padding(3)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(option == model.paper ? 0.72 : 0), lineWidth: 1.4))
                            .contentShape(Circle())
                    }.buttonStyle(.plain).help(option.name).accessibilityLabel(option.name)
                        .accessibilityAddTraits(option == model.paper ? [.isSelected] : [])
                }
            }
            .padding(.horizontal, 2)
            ZStack(alignment: .topLeading) {
                if model.text.isEmpty {
                    Text("刚刚想到了什么？").font(Font(appearance.readingFont))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 5).padding(.top, 5).allowsHitTesting(false)
                }
                EditorText(model: model, font: appearance.readingFont)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 12) {
                if let hint = model.problem {
                    Text(hint).lineLimit(2).font(.caption).foregroundStyle(.red)
                } else {
                    Text("⇧↩ 换行     # 添加标签").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("取消") { model.dismiss() }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("取消  Esc")
                Button { model.submit() } label: {
                    HStack(spacing: 8) {
                        Text(model.original == nil ? "挂上去" : "保存")
                        Image(systemName: "return").font(.system(size: 12, weight: .semibold))
                    }.fontWeight(.medium).padding(.horizontal, 5)
                }
                .buttonStyle(.glassProminent).controlSize(.large)
                .disabled(model.empty)
            }
        }
        .padding(.horizontal, 23).padding(.vertical, 19)
        .background(LinearGradient(colors: [model.paper.accent.opacity(0.14), .clear], startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
        .background { Color.clear.glassEffect(.regular.tint(model.paper.accent.opacity(0.1)), in: shape) }
        .overlay(shape.strokeBorder(.white.opacity(0.26), lineWidth: 1))
        .padding(2)
        .frame(width: MemoEditor.size.width, height: MemoEditor.size.height)
    }
}

final class NoteField: NSTextView {
    weak var model: ComposerModel?
    private var appliedFont: NSFont?
    private var pendingFont: NSFont?

    // A font change must leave both the draft and any active IME composition intact.
    func setNoteFont(_ newFont: NSFont) {
        if hasMarkedText() { pendingFont = newFont; return }
        pendingFont = nil
        guard appliedFont != newFont else { return }
        appliedFont = newFont
        font = newFont
        typingAttributes[.font] = newFont
    }
    override func unmarkText() {
        super.unmarkText()
        if let pendingFont { setNoteFont(pendingFont) }
    }

    override func keyDown(with event: NSEvent) {
        // The input method owns Return and Escape while composing marked text.
        if !hasMarkedText(), let model {
            switch Int(event.keyCode) {
            case kVK_Return, kVK_ANSI_KeypadEnter:
                if event.modifierFlags.intersection([.shift,.option]).isEmpty {
                    if !event.isARepeat { model.submit() }
                } else { insertNewline(nil) }
                return
            case kVK_Escape:
                model.dismiss()
                return
            default: break
            }
        }
        super.keyDown(with: event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command,.shift,.option,.control])
        guard flags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
        case ([.command], "a"): selectAll(nil)
        case ([.command], "c"): copy(nil)
        case ([.command], "x"): cut(nil)
        case ([.command], "v"): paste(nil)
        case ([.command], "z"): undoManager?.undo()
        case ([.command,.shift], "z"): undoManager?.redo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
    override func didChangeText() {
        super.didChangeText()
        if let pendingFont { setNoteFont(pendingFont) }
        model?.text = string
        model?.problem = nil
    }
}

private struct EditorText: NSViewRepresentable {
    let model: ComposerModel
    let font: NSFont
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 390, height: 120))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        let field = NoteField(frame: scroll.contentView.bounds)
        field.drawsBackground = false
        field.isRichText = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.allowsUndo = true
        field.setNoteFont(font)
        field.textColor = .labelColor
        field.insertionPointColor = .labelColor
        field.textContainerInset = NSSize(width: 0, height: 5)
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.autoresizingMask = [.width]
        field.minSize = .zero
        field.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        field.textContainer?.widthTracksTextView = true
        field.defaultParagraphStyle = paragraph
        field.typingAttributes = [.font: font,
                                   .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
        field.string = model.text
        field.setAccessibilityLabel("便签正文")
        scroll.documentView = field
        model.field = field
        field.model = model
        return scroll
    }
    func updateNSView(_ nsView: NSScrollView, context: Context) {
        (nsView.documentView as? NoteField)?.setNoteFont(font)
    }
}
