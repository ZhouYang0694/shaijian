import SwiftUI
import AppKit

// Use the property wrapper even when Command Line Tools omit the SwiftUI macro plug-in.
private typealias HistoryState<Value> = SwiftUI.State<Value>

final class HistoryModel: ObservableObject {
    @Published var notes: [Note] = [] {
        didSet { tags = HistoryTag.ranked(in: notes) }
    }
    fileprivate private(set) var tags: [HistoryTag] = []
}

private enum HistoryScope: String, CaseIterable {
    case all = "全部", hanging = "晾晒中", archived = "已收好", completed = "已完成"

    func includes(_ note: Note) -> Bool {
        switch self {
        case .all: true
        case .hanging: note.archivedAt == nil
        case .archived: note.archivedAt != nil
        case .completed: note.completedAt != nil
        }
    }
}

private struct HistoryTag: Identifiable {
    let name: String
    let count: Int
    var id: String { name }

    static func ranked(in notes: [Note]) -> [Self] {
        var counts: [String: Int] = [:]
        for note in notes {
            for tag in Set(note.tags) { counts[tag, default: 0] += 1 }
        }
        return counts.map { Self(name: $0.key, count: $0.value) }.sorted {
            if $0.count == $1.count { return $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return $0.count > $1.count
        }
    }
}

private struct HistoryFilter: Equatable {
    var scope: HistoryScope = .all
    var query = ""
    var tag: String?

    func matches(in notes: [Note]) -> [Note] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return notes.filter { note in
            guard scope.includes(note) else { return false }
            if let tag, !note.tags.contains(tag) { return false }
            return terms.allSatisfy { term in
                if term.hasPrefix("#") {
                    let fragment = String(term.dropFirst())
                    return note.tags.contains { fragment.isEmpty || $0.localizedStandardContains(fragment) }
                }
                return note.text.localizedStandardContains(term) || note.tags.contains { $0.localizedStandardContains(term) }
            }
        }
    }
}

private extension Note {
    var historyStatus: String { archivedAt == nil ? "晾晒中" : "已收好" }
    var historyArchiveAction: String { archivedAt == nil ? "收好" : "挂回" }
    var historyCheckAction: String { completedAt == nil ? "标记完成" : "取消完成" }
}

struct HistoryView: View {
    @ObservedObject var model: HistoryModel
    @ObservedObject var appearance: NoteAppearance
    let onEdit: (Note) -> Void
    let onToggleArchive: (Note) -> Void
    let onExport: () -> Void
    let onNew: () -> Void
    let onToggleComplete: (Note) -> Void

    @HistoryState private var filter = HistoryFilter()
    @HistoryState private var selectedID: String?
    @HistoryState private var reviewing = false
    @FocusState private var searching: Bool

    var body: some View {
        let visible = filter.matches(in: model.notes)
        let current = visible.first { $0.id == selectedID } ?? visible.first
        HStack(spacing: 20) {
            sidebar(visible, selected: current?.id, tags: model.tags)
                .frame(width: 264)
                .background { Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 24)) }
                .padding([.vertical, .leading], 12)

            VStack(alignment: .leading, spacing: 16) {
                header(current)
                if reviewing {
                    HistoryReview(notes: model.notes, tags: model.tags, chooseTag: browseTag)
                } else if let note = current {
                    HistoryDetail(note: note, font: Font(appearance.readingFont), onEdit: { onEdit(note) },
                                  onArchive: { onToggleArchive(note) },
                                  onComplete: { onToggleComplete(note) }, chooseTag: browseTag)
                        .id(note.id)
                } else {
                    emptyState
                }
            }
            .padding([.vertical, .trailing], 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background {
            let tint: Color = reviewing ? .accentColor : (current?.paper.accent ?? .accentColor)
            LinearGradient(colors: [tint.opacity(0.11), .clear, Color.accentColor.opacity(0.06)],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .onChange(of: filter) { reviewing = false }
        .onChange(of: visible.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) { self.selectedID = ids.first }
        }
    }

    private func browseTag(_ tag: String) {
        filter = HistoryFilter(tag: tag)
        selectedID = nil
        reviewing = false
    }

    private func sidebar(_ notes: [Note], selected: String?, tags: [HistoryTag]) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Button("搜索", systemImage: "magnifyingglass") { searching = true }
                        .keyboardShortcut("f").help("搜索便签 (⌘F)")
                    TextField("搜索便签或 #标签", text: $filter.query)
                        .textFieldStyle(.plain)
                        .focused($searching)
                    if !filter.query.isEmpty {
                        Button("清除搜索", systemImage: "xmark.circle.fill") { filter.query = "" }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10).frame(height: 30)
                .background(.quaternary.opacity(0.6), in: Capsule())
                .overlay(Capsule().stroke(searching ? Color.accentColor : .clear, lineWidth: 1.5))
                Menu("按标签筛选", systemImage: filter.tag == nil ? "tag" : "tag.fill") {
                    Button("全部标签") { filter.tag = nil }
                    Divider()
                    ForEach(tags) { tag in
                        Button("#\(tag.name)  ·  \(tag.count)") { filter.tag = tag.name }
                    }
                }
                .menuIndicator(.hidden)
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("按标签筛选")
                .disabled(tags.isEmpty && filter.tag == nil)
            }
            .labelStyle(.iconOnly)
            .padding(.horizontal, 14).padding(.top, 16)

            Picker("筛选", selection: $filter.scope) {
                ForEach(HistoryScope.allCases, id: \.self) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .labelsHidden().pickerStyle(.segmented)
            .padding(.horizontal, 12)
            if let tag = filter.tag {
                Button { filter.tag = nil } label: {
                    HStack {
                        Text("#\(tag)").lineLimit(1).truncationMode(.middle)
                        Image(systemName: "xmark.circle.fill")
                    }
                }
                .help("移除标签筛选").padding(.horizontal, 14)
            }

            List(notes, selection: Binding<String?>(
                get: { reviewing ? nil : selected },
                set: { id in
                    guard let id else { return }
                    selectedID = id
                    reviewing = false
                }
            )) { note in
                HistoryRow(note: note, font: Font(appearance.noteFont))
                    .tag(note.id)
                    .contextMenu {
                        Button("编辑") { onEdit(note) }
                        Button(note.historyCheckAction) { onToggleComplete(note) }
                        Button(note.historyArchiveAction) { onToggleArchive(note) }
                    }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .overlay {
                if notes.isEmpty {
                    Text(model.notes.isEmpty ? "暂无便签" : "没有匹配的便签").foregroundStyle(.secondary)
                }
            }

            HStack {
                Button(reviewing ? "返回便签" : "回顾", systemImage: reviewing ? "note.text" : "chart.bar") {
                    reviewing.toggle()
                    searching = false
                }
                .buttonStyle(.glass)
                Spacer()
                Text("\(notes.count) 张").font(.callout).foregroundStyle(.secondary)
                Button("导出全部便签", systemImage: "square.and.arrow.up", action: onExport)
                    .buttonStyle(.glass)
                    .labelStyle(.iconOnly)
                    .disabled(model.notes.isEmpty)
                    .help("导出全部便签")
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
    }

    private func header(_ note: Note?) -> some View {
        HStack {
            if reviewing {
                Text("便签回顾").font(.title2.bold())
            } else if let note {
                Label(note.historyStatus, systemImage: note.archivedAt == nil ? "sun.max" : "tray")
                    .font(.headline)
                Text(note.createdAt, format: .dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute())
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .help("创建时间")
            } else {
                Text("便签本").font(.title2.bold())
            }
            Spacer()
            Button("新建", systemImage: "plus", action: onNew)
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .keyboardShortcut("n")
        }
        .lineLimit(1)
    }

    @ViewBuilder private var emptyState: some View {
        if model.notes.isEmpty {
            ContentUnavailableView("还没有便签", systemImage: "square.and.pencil",
                                   description: Text("点「新建」，记下第一个想法。"))
        } else {
            ContentUnavailableView {
                Label("没有匹配的便签", systemImage: "magnifyingglass")
            } actions: {
                Button("清除筛选") { filter = HistoryFilter() }.buttonStyle(.glass)
            }
        }
    }
}

private struct HistoryRow: View {
    let note: Note
    let font: Font
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Circle().fill(note.paper.accent)
                .overlay(Circle().stroke(.primary.opacity(0.12)))
                .frame(width: 10, height: 10)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 5) {
                Text(String(note.text.prefix(120)).replacingOccurrences(of: "\n", with: " "))
                    .font(font)
                    .lineLimit(2)
                    .strikethrough(note.completedAt != nil)
                HStack(spacing: 6) {
                    Text(note.createdAt, format: .dateTime.month(.twoDigits).day(.twoDigits))
                    Text(note.historyStatus)
                    if let tag = note.tags.first {
                        Text("#\(tag)").lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    if note.completedAt != nil {
                        Image(systemName: "checkmark.circle.fill").accessibilityLabel("已完成")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}

private struct HistoryDetail: View {
    let note: Note
    let font: Font
    let onEdit: () -> Void
    let onArchive: () -> Void
    let onComplete: () -> Void
    let chooseTag: (String) -> Void
    @HistoryState private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    Text(verbatim: note.text)
                        .font(font)
                        .lineSpacing(6)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                }
                if !note.tags.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(note.tags, id: \.self) { tag in
                                Button("#\(tag)") { chooseTag(tag) }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .help("查看全部 #\(tag) 便签")
                            }
                        }
                        .padding(.horizontal, 24).padding(.vertical, 18)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .background(note.paper.accent.opacity(0.1))
            .background(.thinMaterial, in: .rect(cornerRadius: 18))
            .clipShape(.rect(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(note.paper.accent.opacity(0.22)))
            HStack(spacing: 10) {
                Button(note.completedAt == nil ? "完成" : "已完成",
                       systemImage: note.completedAt == nil ? "circle" : "checkmark.circle.fill",
                       action: onComplete)
                    .help(note.historyCheckAction)
                Spacer(minLength: 4)
                Button(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(note.text, forType: .string)
                }
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    if !Task.isCancelled { copied = false }
                }
                Button("编辑", systemImage: "pencil", action: onEdit)
                Button(note.historyArchiveAction,
                       systemImage: note.archivedAt == nil ? "tray.and.arrow.down" : "sun.max",
                       action: onArchive)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .lineLimit(1)
        }
    }
}

private struct HistoryWeek {
    let dates: [Date]
    let counts: [Int]

    init(notes: [Note], now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let days = (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        var byDate: [Date: Int] = [:]
        for note in notes where note.createdAt >= (days.first ?? today) && note.createdAt <= now {
            byDate[calendar.startOfDay(for: note.createdAt), default: 0] += 1
        }
        dates = days
        counts = days.map { byDate[$0, default: 0] }
    }
}

private struct HistoryReview: View {
    let notes: [Note]
    let tags: [HistoryTag]
    let chooseTag: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                TimelineView(.everyMinute) { _ in
                    activity(HistoryWeek(notes: notes, now: Date()))
                }
                if !tags.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("常用标签").font(.headline)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                            ForEach(tags.prefix(6)) { tag in
                                Button {
                                    chooseTag(tag.name)
                                } label: {
                                    HStack {
                                        Text("#\(tag.name)").lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 4)
                                        Text("\(tag.count)").foregroundStyle(.secondary)
                                    }
                                }
                                .help("查看全部 #\(tag.name) 便签")
                            }
                        }
                    }
                    .padding(18)
                    .background(.thinMaterial, in: .rect(cornerRadius: 18))
                }
                InsightSection(notes: notes)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !notes.isEmpty {
                    TimelineView(.everyMinute) { _ in
                        HistoryHeatmap(data: HistoryHours(notes: notes, now: Date()))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func activity(_ week: HistoryWeek) -> some View {
        let maximum = max(1, week.counts.max() ?? 0)
        let completed = notes.filter { $0.completedAt != nil }.count
        let ratio = notes.isEmpty ? nil : Double(completed) / Double(notes.count)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("近七天新增").font(.headline)
                Spacer()
                Text("\(week.counts.reduce(0, +)) 张").font(.headline)
            }
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(week.dates.indices, id: \.self) { index in
                    let count = week.counts[index]
                    let isToday = index == week.dates.count - 1
                    VStack(spacing: 6) {
                        Text("\(count)").font(.callout.monospacedDigit())
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.accentColor.opacity(isToday ? 1 : 0.5))
                            .frame(width: 24, height: max(2, 54 * CGFloat(count) / CGFloat(maximum)))
                        Group {
                            if isToday { Text("今天") }
                            else { Text(week.dates[index], format: .dateTime.month(.twoDigits).day(.twoDigits)) }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(week.dates[index], format: .dateTime.month().day()))
                    .accessibilityValue("\(count) 张")
                }
            }
            Divider()
            HStack {
                Text("全部 \(notes.count) 张（含已收好）")
                Spacer()
                Label("已完成 \(completed) 张", systemImage: "checkmark.circle")
                if let ratio {
                    Text(ratio, format: .percent.precision(.fractionLength(0...1)))
                        .fontWeight(.semibold).foregroundStyle(.primary)
                }
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .padding(18)
        .background(.thinMaterial, in: .rect(cornerRadius: 18))
    }
}

/// Local calendar days, including today. Rows are four-hour slots, columns start on Monday.
private struct HistoryHours {
    static let weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
    static let slots = (0..<6).map { String(format: "%02d:00–%02d:00", $0 * 4, $0 * 4 + 4) }
    private(set) var counts = Array(repeating: Array(repeating: 0, count: 7), count: 6)
    private(set) var totals = Array(repeating: 0, count: 6)
    private(set) var maximum = 0

    init(notes: [Note], now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -27, to: today) else { return }
        for note in notes where note.createdAt >= start && note.createdAt <= now {
            let time = calendar.dateComponents([.hour, .weekday], from: note.createdAt)
            guard let hour = time.hour, let weekday = time.weekday else { continue }
            let row = hour / 4, column = (weekday + 5) % 7
            counts[row][column] += 1
            totals[row] += 1
            maximum = max(maximum, counts[row][column])
        }
    }

    var peak: String {
        guard let best = totals.max(), best > 0, let first = totals.firstIndex(of: best) else { return "" }
        let ties = totals.filter { $0 == best }.count
        if ties == 6 { return "各时段记录均为 \(best) 张" }
        if ties > 1 { return "\(Self.slots[first]) 等 \(ties) 个时段并列最多，各 \(best) 张" }
        return "\(Self.slots[first]) 记录最多，共 \(best) 张"
    }
}

private struct HistoryHeatmap: View {
    let data: HistoryHours
    @HistoryState private var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("创建时段").font(.headline)
                Spacer()
                if let hovered, data.maximum > 0 {
                    Text(value(hovered / 7, hovered % 7)).font(.callout.monospacedDigit())
                } else {
                    Text("近 28 天新增 \(data.totals.reduce(0, +)) 张").font(.callout)
                }
            }
            if data.maximum > 0 {
                HStack(spacing: 4) {
                    Text("含今天，按本地时间统计")
                    Spacer()
                    Text("少")
                    ForEach(1...4, id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.accentColor.opacity(Double(level) / 4))
                            .frame(width: 11, height: 10)
                    }
                    Text("多")
                }
                .font(.caption).foregroundStyle(.secondary)
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        Text(HistoryHours.slots[0]).monospacedDigit().fixedSize().hidden()
                        ForEach(HistoryHours.weekdays, id: \.self) { Text($0).frame(maxWidth: .infinity) }
                    }
                    ForEach(HistoryHours.slots.indices, id: \.self) { row in
                        HStack(spacing: 5) {
                            Text(HistoryHours.slots[row]).monospacedDigit().fixedSize()
                            ForEach(HistoryHours.weekdays.indices, id: \.self) { column in
                                cell(row, column)
                            }
                        }
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                Label(data.peak, systemImage: "clock").font(.callout)
            }
        }
        .padding(18)
        .background(.thinMaterial, in: .rect(cornerRadius: 18))
    }

    private func value(_ row: Int, _ column: Int) -> String {
        "\(HistoryHours.weekdays[column]) \(HistoryHours.slots[row]) · \(data.counts[row][column]) 张"
    }

    private func cell(_ row: Int, _ column: Int) -> some View {
        let id = row * 7 + column
        let count = data.counts[row][column]
        let strength = 0.22 + 0.78 * Double(count) / Double(max(1, data.maximum))
        let shape = RoundedRectangle(cornerRadius: 4)
        return shape.fill(count == 0 ? Color.primary.opacity(0.065) : Color.accentColor.opacity(strength))
            .frame(maxWidth: .infinity).frame(height: 18)
            .overlay(shape.strokeBorder(hovered == id ? Color.primary : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hovered = id }
                else if hovered == id { hovered = nil }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(value(row, column))
    }
}
