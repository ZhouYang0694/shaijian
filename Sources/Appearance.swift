import AppKit
import SwiftUI

enum LineScope: String, CaseIterable {
    case desktop, all

    var label: String { self == .desktop ? "仅主桌面" : "所有桌面" }
    var hint: String {
        switch self {
        case .desktop: return "晾衣绳留在普通桌面，全屏时仍可用快捷键记便签。"
        case .all: return "晾衣绳跟随当前桌面，也会显示在全屏应用上方。"
        }
    }
}

/// Store the family name rather than a localized menu title or the font file.
final class NoteAppearance: ObservableObject {
    static let wenkai = "LXGW WenKai"
    static let sizes = 11...22
    static let defaultSize = 13
    private let defaults: UserDefaults
    @Published private(set) var scope: LineScope
    @Published private(set) var family: String
    @Published private(set) var pointSize: Int

    init(defaults: UserDefaults) {
        self.defaults = defaults
        // Preserve the original all-Spaces behavior until this Mac chooses otherwise.
        scope = defaults.string(forKey: "lineDisplayScope").flatMap(LineScope.init(rawValue:)) ?? .all
        let saved = defaults.string(forKey: "noteFontFamily") ?? Self.wenkai
        family = Self.available(saved) ? saved : ""
        pointSize = Self.clamped(defaults.object(forKey: "notePointSize") as? Int ?? Self.defaultSize)
    }

    private static func clamped(_ value: Int) -> Int {
        min(sizes.upperBound, max(sizes.lowerBound, value))
    }

    private static func available(_ family: String) -> Bool {
        !family.isEmpty && NSFontManager.shared.availableFontFamilies.contains(family)
    }

    func setScope(_ selection: LineScope) {
        guard scope != selection else { return }
        defaults.set(selection.rawValue, forKey: "lineDisplayScope")
        scope = selection
    }

    func select(family choice: String) {
        let value = Self.available(choice) ? choice : ""
        defaults.set(value, forKey: "noteFontFamily")
        if family != value { family = value }
    }

    func setPointSize(_ size: Int) {
        let value = Self.clamped(size)
        guard value != pointSize else { return }
        defaults.set(value, forKey: "notePointSize")
        pointSize = value
    }

    var noteFont: NSFont { font(at: CGFloat(pointSize)) }
    var readingFont: NSFont { font(at: CGFloat(pointSize + 3)) }

    private func font(at size: CGFloat) -> NSFont {
        if !family.isEmpty {
            if let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
                ?? NSFont(name: family, size: size) { return font }
        }
        return .systemFont(ofSize: size)
    }
}

struct AppearanceView: View {
    @ObservedObject var appearance: NoteAppearance
    @ObservedObject var line: Line
    let changeSize: (Layout.Size) -> Void
    let changeScope: (LineScope) -> Void

    static let windowSize = CGSize(width: 438, height: 512)
    private static let sample = Note(id: "appearance-preview", text: "周末去看海，\n带上相机。", color: 0,
                                     createdAt: .now, updatedAt: .now, archivedAt: nil,
                                     completedAt: nil, tags: ["灵感"])

    private struct Family: Identifiable {
        let id: String
        let title: String
    }

    private let families: [Family] = {
        let manager = NSFontManager.shared
        let names = manager.availableFontFamilies.filter { !$0.hasPrefix(".") }
        var choices = [Family(id: "", title: "系统字体")]
        if names.contains(NoteAppearance.wenkai) {
            choices.append(Family(id: NoteAppearance.wenkai, title: "霞鹜文楷"))
        }
        choices += names.filter { $0 != NoteAppearance.wenkai }.map { family in
            Family(id: family, title: manager.localizedName(forFamily: family, face: nil))
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return choices
    }()

    var body: some View {
        VStack(spacing: 16) {
            preview.padding(.top, 8)
            VStack(spacing: 12) {
                HStack {
                    Text("正文字体")
                    Spacer()
                    Picker("正文字体", selection: Binding(get: { appearance.family },
                                                  set: { appearance.select(family: $0) })) {
                        ForEach(families) { font in Text(font.title).tag(font.id) }
                    }.labelsHidden().frame(width: 220, alignment: .trailing)
                }
                Divider()
                HStack(spacing: 12) {
                    Text("正文字号")
                    Slider(value: Binding(get: { Double(appearance.pointSize) },
                                          set: { appearance.setPointSize(Int($0.rounded())) }),
                           in: Double(NoteAppearance.sizes.lowerBound)...Double(NoteAppearance.sizes.upperBound),
                           step: 1)
                        .accessibilityLabel("正文字号")
                    Text("\(appearance.pointSize) pt").monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
                Divider()
                HStack {
                    Text("便签大小")
                    Spacer()
                    Picker("便签大小", selection: Binding(get: { line.size }, set: changeSize)) {
                        ForEach(Layout.Size.allCases, id: \.self) { size in Text(size.label).tag(size) }
                    }.labelsHidden().frame(width: 220, alignment: .trailing)
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("显示范围")
                        Spacer()
                        Picker("显示范围", selection: Binding(get: { appearance.scope }, set: changeScope)) {
                            ForEach(LineScope.allCases, id: \.self) { scope in
                                Text(scope.label).tag(scope)
                            }
                        }
                        .labelsHidden().pickerStyle(.segmented).frame(width: 220)
                    }
                    Text(appearance.scope.hint).font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            .background(.background, in: .rect(cornerRadius: 16))
            HStack {
                Text("更改会自动保存").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("恢复默认外观") {
                    appearance.select(family: NoteAppearance.wenkai)
                    appearance.setPointSize(NoteAppearance.defaultSize)
                    if line.size != .compact { changeSize(.compact) }
                }
            }
        }
        .padding(.horizontal, 22).padding(.bottom, 18)
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var preview: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let y = (geo.size.height - line.size.height - Layout.cardOffset) / 2
            ZStack(alignment: .topLeading) {
                Rope(width: width)
                    .offset(y: y + Layout.pinAbove - Layout.ropeY(x: width / 2, width: width))
                MemoView(memo: Self.sample, line: line)
                    .position(x: width / 2, y: geo.size.height / 2)
            }
        }
        .background(LinearGradient(colors: [Color.blue.opacity(0.18), Color.orange.opacity(0.09)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(.rect(cornerRadius: 18))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore).accessibilityLabel("便签外观预览")
    }
}
