// Layout, rope and reveal adapted from MemoLine / Tendedero.
import SwiftUI

enum Layout {
    enum Size: String, CaseIterable {
        case compact, small, medium, large
        var scale: CGFloat {
            switch self {
            case .compact: 144 / 184
            case .small: 0.84
            case .medium: 1
            case .large: 1.22
            }
        }
        var width: CGFloat { (184 * scale).rounded() }
        var height: CGFloat { self == .compact ? 100 : (139 * scale).rounded() }
        var cornerRadius: CGFloat { (width / 12).rounded() }
        var label: String {
            let name = switch self {
            case .compact: "紧凑"
            case .small: "小"
            case .medium: "中"
            case .large: "大"
            }
            return "\(name)  \(Int(width))×\(Int(height))"
        }
    }
    static var size: Size {
        get { Size(rawValue: UserDefaults.standard.string(forKey: "lineSize") ?? "") ?? .compact }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "lineSize") }
    }
    static var cardWidth: CGFloat { size.width }
    static var cardHeight: CGFloat { size.height }
    static var panelHeight: CGFloat { cardHeight + 282 }
    static let ropeTop: CGFloat = 17
    static let pinAbove: CGFloat = 13
    // Keep the drag target generous even though the silver tab itself is only 6 pt wide.
    static let clipTarget = CGSize(width: 28, height: 36)
    static let cardOffset: CGFloat = 19
    static let pinSpacing = cardOffset - clipTarget.height
    static func sag(width: CGFloat) -> CGFloat { min(44, width * 0.026) }
    static func ropeY(x: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return ropeTop }
        let f = x / width
        return ropeTop + 4 * sag(width: width) * f * (1 - f)
    }
}

struct LineView: View {
    @ObservedObject var line: Line
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .topLeading) {
                Rope(width: width)
                if line.memos.isEmpty {
                    VStack(spacing: Layout.pinSpacing) {
                        Clothespin(open: 0).zIndex(1)
                        Button { line.onEdit(nil) } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "square.and.pencil")
                                    .font(.system(size: 20, weight: .medium))
                                Text("写下一个想法").font(.system(size: 14, weight: .semibold))
                                Text(line.newKeyTitle).font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 6)
                            .frame(width: line.size.width, height: line.size.height)
                            .background(.regularMaterial, in: .rect(cornerRadius: line.size.cornerRadius))
                        }.buttonStyle(.plain).trackButton()
                    }
                    .rotationEffect(.degrees(reduce ? 0 : -2), anchor: .top)
                    .position(x: width / 2, y: Layout.ropeY(x: width/2, width: width) - Layout.pinAbove
                              + (line.size.height + Layout.cardOffset) / 2)
                    .transition(.opacity)
                }
                ZStack(alignment: .topLeading) {
                    ForEach(line.onScreen) { note in
                        let x = line.center(of: note.id)
                        let y = Layout.ropeY(x: x, width: width)
                        MemoView(memo: note, line: line)
                            .position(x: x, y: y - Layout.pinAbove + (line.size.height + Layout.cardOffset) / 2)
                            .animation(reduce || line.reorderID != nil || line.maxScroll > 0
                                       ? nil : .easeOut(duration: 0.17), value: x)
                            .zIndex(line.pressedID == note.id || line.falling.contains(note.id) ? 2
                                    : line.hoverID == note.id ? 1 : 0)
                            .transition(.identity)
                    }
                }
                .frame(width: width, height: Layout.panelHeight, alignment: .topLeading)
                .clipShape(Path(line.viewport))
                LineControls(line: line, width: width)
                    .frame(width: width, height: Layout.panelHeight, alignment: .topLeading)
            }
            .frame(width: width, height: Layout.panelHeight, alignment: .topLeading)
            .animation(reduce || line.reorderID != nil ? nil : .spring(response: 0.46, dampingFraction: 0.78),
                       value: line.memos.map(\.id))
            .offset(y: line.revealed || reduce ? 0 : -(Layout.panelHeight + 12))
            .opacity(reduce && !line.revealed ? 0 : 1)
            .animation(reduce ? .easeOut(duration: 0.12) :
                            (line.revealed ? .spring(response: 0.47, dampingFraction: 0.81)
                                           : .easeIn(duration: 0.26)), value: line.revealed)
        }
        .onPreferenceChange(ControlRectsKey.self) { line.controlRects = $0 }
    }
}

struct Rope: View {
    let width: CGFloat
    @Environment(\.colorScheme) private var scheme
    private var path: Path {
        Path { p in
            let top = Layout.ropeTop
            p.move(to: CGPoint(x: 0, y: top))
            p.addQuadCurve(to: CGPoint(x: width, y: top),
                           control: CGPoint(x: width / 2, y: top + 2 * Layout.sag(width: width)))
        }
    }
    var body: some View {
        let dark = scheme == .dark
        let graphite = dark ? Color(red: 0.54, green: 0.58, blue: 0.64)
                            : Color(red: 0.26, green: 0.30, blue: 0.35)
        ZStack {
            path.stroke((dark ? Color.black : Color.white).opacity(0.34), lineWidth: 1).offset(y: 0.75)
            path.stroke(graphite, lineWidth: 1.04)
        }
        .allowsHitTesting(false)
    }
}

private struct LineControls: View {
    @ObservedObject var line: Line
    let width: CGFloat
    var body: some View {
        let narrow = width < 540
        let left: CGFloat = 40
        let right = width - (narrow ? 34 : 62)
        control("books.vertical", "便签本和回顾") { line.onHistory() }
            .padding(3).glassEffect(.regular, in: Capsule()).trackButton()
            .position(x: left, y: Layout.ropeY(x: left, width: width) + 24)
        if line.maxScroll > 0 {
            let distance = max(line.size.width, line.viewport.width * 0.7)
            control("chevron.left", "向左浏览") { line.pan(by: -distance) }
                .disabled(line.scrollOffset <= 0)
                .padding(3).glassEffect(.regular, in: Capsule()).trackButton()
                .position(x: left, y: Layout.ropeY(x: left, width: width) + 70)
            control("chevron.right", "向右浏览") { line.pan(by: distance) }
                .disabled(line.scrollOffset >= line.maxScroll)
                .padding(3).glassEffect(.regular, in: Capsule()).trackButton()
                .position(x: right, y: Layout.ropeY(x: right, width: width) + 70)
        }
        if line.isExpanded {
            Button { line.collapse() } label: {
                Label("收拢", systemImage: "square.stack")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 8).frame(height: 28)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain).glassEffect(.regular, in: Capsule()).trackButton()
            .position(x: left, y: Layout.ropeY(x: left, width: width) + (line.maxScroll > 0 ? 114 : 68))
        }
        HStack(spacing: 0) {
            if !narrow {
                control("plus", "新建便签") { line.onEdit(nil) }
                Divider().frame(height: 16)
            }
            control("chevron.up", "收起晾衣绳") { line.onHide() }
        }
        .padding(3).glassEffect(.regular, in: Capsule()).trackButton()
        .position(x: right, y: Layout.ropeY(x: right, width: width) + 24)
    }

    private func control(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .frame(width: 34, height: 32).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).help(title)
    }
}

private extension View {
    func trackButton() -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: ControlRectsKey.self, value: [g.frame(in: .global)])
        })
    }
}

struct ControlRectsKey: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}
