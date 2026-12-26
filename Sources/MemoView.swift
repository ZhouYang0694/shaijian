// Clip and arrival adapted from MemoLine.
import SwiftUI
private typealias MemoState<Value> = SwiftUI.State<Value>

struct MemoView: View {
    let memo: Note
    @ObservedObject var line: Line
    @ObservedObject private var appearance: NoteAppearance
    init(memo: Note, line: Line) {
        self.memo = memo
        self.line = line
        self.appearance = line.appearance
    }

    @Environment(\.accessibilityReduceMotion) var reduce
    @Environment(\.colorScheme) var scheme
    @MemoState private var swing: Double = 0
    @MemoState private var arrived = false
    private var hovering: Bool { line.hoverID == memo.id }

    private var count: Int { line.stackCount(memo.id) }
    private var spread: Bool { line.isSpread(memo.id) }
    private var stacking: Bool { line.reorderID == memo.id && line.stackTarget != nil }
    private var pressed: Bool { line.pressedID == memo.id }
    private var falling: Bool { line.falling.contains(memo.id) }
    private var copied: Bool { line.copiedID == memo.id }
    private var pull: CGFloat { pressed ? line.pull : 0 }
    private var ready: Bool { pull >= Line.releaseDistance }
    private var completed: Bool { memo.completedAt != nil }

    var body: some View {
        VStack(spacing: Layout.pinSpacing) {
            Clothespin(open: falling ? 1 : min(1, pull / Line.releaseDistance))
                .overlay(GrabArea(memo: memo, line: line, clip: true))
                .opacity(falling ? 0 : 1)
                .offset(y: falling && !reduce ? -16 : 0)
                .animation(.easeOut(duration: 0.32), value: falling)
                .zIndex(1)
            card
                .background { backs }
                .overlay {
                    if stacking && line.canStack {
                        Text("松手叠放")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(Color.accentColor, in: Capsule())
                            .allowsHitTesting(false)
                    }
                }
                .rotationEffect(.degrees(reduce ? 0 : (falling ? 15 : swing + memo.tilt - pull * 0.045)), anchor: .top)
                .offset(y: reduce ? 0 : (falling ? 198 : pull * 0.77))
                .opacity(falling ? 0 : 1)
                .animation(pressed || reduce ? nil : .spring(response: 0.37, dampingFraction: 0.62), value: pressed)
                .animation(.easeIn(duration: reduce ? 0.10 : 0.43), value: falling)
        }
        .frame(width: line.size.width, height: line.size.height + Layout.cardOffset)
        .offset(y: arrived || reduce ? 0 : -34)
        .opacity(arrived ? 1 : 0)
        .onAppear {
            if line.maxScroll > 0 { arrived = true; return }
            swing = 12
            withAnimation(reduce ? nil : .spring(response: 0.48, dampingFraction: 0.72)) { arrived = true }
            withAnimation(.interpolatingSpring(stiffness: 48, damping: 4.2)) { swing = 0 }
        }
        .onChange(of: line.revealed) { _, down in if down { nudge(7) } }
        .onChange(of: copied) { _, isCopied in if isCopied { nudge(-3) } }
    }

    private var cardText: String {
        // A trailing tag also appears in the footer. Keep the body for the thought itself.
        guard let tag = memo.tags.first else { return memo.text }
        let suffix = "#" + tag
        let trimmed = memo.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(suffix) else { return memo.text }
        let body = trimmed.dropLast(suffix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? trimmed : body
    }

    private var backs: some View {
        let colors = line.backingColors(memo.id)
        let shape = RoundedRectangle(cornerRadius: line.size.cornerRadius, style: .continuous)
        return ZStack {
            ForEach(colors.indices.reversed(), id: \.self) { i in
                shape.fill(Color(nsColor: .windowBackgroundColor))
                    .overlay(shape.fill(colors[i].opacity(scheme == .dark ? 0.28 : 0.4)))
                    .overlay(shape.strokeBorder(.white.opacity(0.42), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    .rotationEffect(.degrees(i == 0 ? 2.4 : -3))
                    .offset(x: i == 0 ? 4 : -3, y: i == 0 ? 4 : 6)
            }
        }.allowsHitTesting(false)
    }

    private var card: some View {
        let scale = line.size.scale
        let shape = RoundedRectangle(cornerRadius: line.size.cornerRadius, style: .continuous)
        let ink = memo.paper.accent
        return VStack(alignment: .leading, spacing: 4 * scale) {
            Text(cardText)
                .font(Font(appearance.noteFont))
                .foregroundStyle(Color(white: scheme == .dark ? 0.97 : 0.15))
                .lineSpacing(2)
                .truncationMode(.tail)
                .strikethrough(completed)
                .opacity(completed ? 0.72 : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            footer(scale: scale, ink: ink).frame(height: 19 * scale)
        }
        .padding(.horizontal, (18 * scale).rounded())
        .padding(.top, (22 * scale).rounded())
        .padding(.bottom, (10 * scale).rounded())
        .frame(width: line.size.width, height: line.size.height)
        // A stationary frosted surface: no interactive glass halo, scale changes
        // or animated shadow radius under a stationary pointer.
        .background(LinearGradient(colors: [ink.opacity(scheme == .dark ? 0.26 : 0.38), ink.opacity(0.14)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
        .background(.regularMaterial, in: shape)
        .background {
            // Text on a neighboring sheet should never show through this one.
            if line.overlapping.contains(memo.id) || line.reorderID == memo.id {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            }
        }
        .background { shape.fill(.black.opacity(0.08)).shadow(color: .black.opacity(0.18), radius: 6, y: 4) }
        .overlay(shape.strokeBorder(.white.opacity(ready ? 0.96 : 0.36), lineWidth: ready ? 2 : 0.75))
        .overlay(GrabArea(memo: memo, line: line))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count > 1 ? "便签叠，\(count) 张，\(memo.text)" : memo.text)
        .accessibilityHint(count > 1 ? "点击展开" : "点击编辑，左右拖动调整位置，下拉收好")
        .accessibilityAction { line.activate(memo) }
        .accessibilityActions {
            if count > 1 {
                Button("取出最上面一张") { line.takeOut(memo.id) }
                Button("拆开整叠") { line.unstack(memo.id) }
            } else {
                if spread { Button("单独挂出") { line.takeOut(memo.id) } }
                Button("收好") { line.onArchive(memo) }
                Button("复制") { line.copy(memo) }
                Button(completed ? "取消完成" : "标为完成") { line.onComplete(memo) }
            }
        }
    }

    @ViewBuilder private func footer(scale: CGFloat, ink: Color) -> some View {
        if count > 1 {
            HStack(spacing: 5) {
                Image(systemName: "square.stack")
                Text("\(count) 张").monospacedDigit()
                Spacer(minLength: 1)
                Text(stacking ? (line.canStack ? "移开取消" : "停稳叠放") : (hovering ? "点击展开" : "展开"))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: max(11, 12 * scale), weight: .medium))
            .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        } else {
            HStack(spacing: 5 * scale) {
                Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(completed ? Color.primary : Color.secondary)
                    .font(.system(size: max(13, 15 * scale), weight: .medium))
                if spread && pull <= 7 { Spacer(minLength: 0) }
                Group {
                    if pull > 7 {
                        Text(ready ? "松手收好" : "继续下拉")
                    } else if copied {
                        Text("已复制")
                    } else if stacking {
                        Text(line.canStack ? "移开取消" : "停稳叠放")
                    } else if spread {
                        Text(line.reorderID == memo.id ? "松手取出" : "单独挂出")
                    } else if line.reorderID == memo.id {
                        Text("松手定位")
                    } else if hovering {
                        Text("左右移 · 下拉收好")
                    } else if completed {
                        Text("已完成")
                    } else if let tag = memo.tags.first {
                        Text("#" + tag)
                    } else {
                        Text(memo.createdAt, format: .dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
                    }
                }
                .font(.system(size: max(10, 11 * scale), weight: .medium))
                .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                if !spread || pull > 7 { Spacer(minLength: 0) }
                if spread && pull <= 7 {
                    Image(systemName: "arrow.up.right.square").font(.system(size: 13))
                } else if hovering || pull > 7 {
                    Image(systemName: pull > 7 ? (ready ? "archivebox.fill" : "arrow.down") : "square.on.square")
                        .font(.system(size: max(12, 13 * scale), weight: .medium))
                } else {
                    Circle().fill(ink).frame(width: 9, height: 9).overlay(Circle().strokeBorder(.white.opacity(0.6)))
                }
            }
        }
    }

    private func nudge(_ degrees: Double) {
        guard !reduce, !pressed, !hovering, line.revealed else { return }
        withAnimation(.easeOut(duration: 0.26)) { swing = degrees }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
            withAnimation(.interpolatingSpring(stiffness: 38, damping: 3.6)) { swing = 0 }
        }
    }
}

/// The seam sits on the rope and acts as the hinge when pulling a note free.
struct Clothespin: View {
    let open: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduce
    private static let silver = LinearGradient(colors: [
        Color(red: 0.66, green: 0.69, blue: 0.72),
        Color(red: 0.91, green: 0.93, blue: 0.95),
        Color(red: 0.83, green: 0.85, blue: 0.87),
        Color(red: 0.74, green: 0.76, blue: 0.80),
        Color(red: 0.58, green: 0.62, blue: 0.65)
    ], startPoint: .leading, endPoint: .trailing)

    var body: some View {
        let tab = RoundedRectangle(cornerRadius: 1.6, style: .continuous)
        tab.fill(Self.silver)
            .overlay(tab.strokeBorder(.white.opacity(0.36), lineWidth: 0.5))
            .frame(width: 6, height: 23)
            .overlay(alignment: .top) {
                Rectangle().fill(.black.opacity(0.19)).frame(width: 5, height: 0.75)
                    .shadow(color: .white.opacity(0.8), radius: 0, y: 0.75)
                    .offset(y: 7.5)
            }
            .shadow(color: .black.opacity(0.22), radius: 1, x: 0.5, y: 1)
            .rotationEffect(.degrees(reduce ? 0 : 12 * open), anchor: UnitPoint(x: 0.5, y: 8 / 23))
            .offset(y: Layout.pinAbove - 8)
            .frame(width: Layout.clipTarget.width, height: Layout.clipTarget.height, alignment: .top)
            .allowsHitTesting(false)
    }
}
