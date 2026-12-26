import Foundation

@main
struct InsightTests {
    private static func note(_ index: Int, _ text: String, archived: Bool = false) -> Note {
        let date = Date(timeIntervalSince1970: Double(index))
        return Note(id: String(index), text: text, color: 1, createdAt: date, updatedAt: date,
                    archivedAt: archived ? date : nil, completedAt: nil, tags: Note.extractTags(from: text))
    }

    static func main() async throws {
        let empty = try await NoteInsights.analyze([])
        precondition(empty.keywords.isEmpty && empty.changes.isEmpty && empty.related.isEmpty)
        let one = try await NoteInsights.analyze([note(0, "海边 海边")])
        precondition(one.keywords.isEmpty && one.related.isEmpty)

        let data = try await NoteInsights.analyze([
            note(2, "准备会议"), note(4, "海边 海边 #摄影"),
            note(1, "会议纪要"), note(3, "海边拍照 #摄影", archived: true)
        ])
        precondition(data.recent.first?.id == "4")
        precondition(data.keywords.count == 2)
        precondition(data.keywords.allSatisfy { $0.count == 2 })
        precondition(data.groupSize == 2)
        precondition(data.changes.contains { $0.word == "海边" && $0.delta == 2 })
        precondition(data.changes.contains { $0.word == "会议" && $0.delta == -2 })
        precondition(data.related.count == 1 && data.related[0].id == "3")
        precondition(data.related[0].note.archivedAt != nil)
        precondition(Set(data.related[0].shared) == ["#摄影", "海边"])

        let tagged = try await NoteInsights.analyze([note(1, "#Swift"), note(2, "#swift")])
        precondition(tagged.keywords.isEmpty && tagged.related.count == 1)
        let unrelated = try await NoteInsights.analyze([
            note(1, "这个 今天 1234 https://example.org/word 山林"),
            note(2, "今天 这个 1234 https://example.org/word 钢琴")
        ])
        precondition(unrelated.related.isEmpty && unrelated.keywords.isEmpty)
        let repeated = try await NoteInsights.analyze((1...25).map { index in
            note(index, "SwiftUI \"\(index)\"\n" + String(repeating: "🌞", count: 150))
        })
        precondition(repeated.keywords.first?.count == 25)
        precondition(repeated.changes.isEmpty)
        precondition(repeated.groupSize == 10 && repeated.related.count == 3)
        let source = try JSONDecoder().decode([String].self, from: Data(repeated.reviewInput().utf8))
        precondition(source.count == 8 && source[0].hasPrefix("SwiftUI \"25\"\n"))
        precondition(source.allSatisfy { $0.count == 121 && $0.hasSuffix("…") })
        print("InsightTests passed")
    }
}
