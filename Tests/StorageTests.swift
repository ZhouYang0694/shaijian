import Foundation
import SQLite3

@main
struct StorageTests {
    private struct Failure: Error { let reason: String }

    private static func check(_ condition: @autoclosure () throws -> Bool, line: Int = #line) throws {
        guard try condition() else { throw Failure(reason: "Check failed at line \(line)") }
    }

    private static func shouldFail(line: Int = #line, _ operation: () throws -> Void) throws {
        do { try operation() } catch { return }
        throw Failure(reason: "Expected failure at line \(line)")
    }

    private static func runSQL(_ sql: String, at url: URL) throws {
        var connection: OpaquePointer?
        defer { if let connection { sqlite3_close_v2(connection) } }
        try check(sqlite3_open(url.path, &connection) == SQLITE_OK)
        try check(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)
    }

    static func main() throws {
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("StorageTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let database = temporary.appendingPathComponent("Data/notes.sqlite3")
        let store = try NoteStore(url: database)
        try check(store.all().isEmpty)
        try shouldFail { try store.create(text: "\n  \t", color: 2) }
        try shouldFail { try store.create(text: "颜色", color: -1) }
        try shouldFail { try store.archive(id: "' OR 1 = 1 --") }

        let text = "#读书 #读书，#笔记-2 #ABC_3 #2026\n#Swift5 C# C#开发 https://a.cn/#标题 https://a.com#x"
        let first = try store.create(text: text, color: 0)
        try check(first.tags == ["读书", "笔记-2", "ABC_3", "2026", "Swift5"])
        try check(first.archivedAt == nil && first.completedAt == nil)
        try check(first.createdAt == first.updatedAt)
        try shouldFail { try store.update(id: first.id, text: "新内容", color: 5) }

        let editedText = "  今天的想法 / \" ' ); DROP TABLE notes; --  \n\n  走走 🌿 #散步 #true #123\n"
        let edited = try store.update(id: first.id, text: editedText, color: 4)
        try check(edited.tags == ["散步", "true", "123"] && edited.text == editedText)
        try check(edited.createdAt == first.createdAt && edited.color == 4)
        try check(store.update(id: first.id, text: editedText, color: 4) == edited)

        let done = try store.setCompleted(id: first.id, completed: true)
        try check(done.completedAt != nil && done.archivedAt == nil)
        try check(store.setCompleted(id: first.id, completed: true) == done)
        let archived = try store.archive(id: first.id)
        try check(archived.archivedAt != nil && archived.completedAt == done.completedAt)
        try check(store.archive(id: first.id) == archived)
        let open = try store.setCompleted(id: first.id, completed: false)
        try check(open.completedAt == nil && open.archivedAt == archived.archivedAt)
        let doneAgain = try store.setCompleted(id: first.id, completed: true)
        let restored = try store.restore(id: first.id)
        try check(restored.completedAt == doneAgain.completedAt && restored.archivedAt == nil)
        try check(store.restore(id: first.id) == restored)
        let saved = try store.archive(id: first.id)
        let second = try store.create(text: "待办 🧺  \n\n", color: 1)
        try check(second.tags.isEmpty)

        // Simulate an event insertion failure. The text and tag changes must roll back too.
        try runSQL("""
            CREATE TRIGGER block_event BEFORE INSERT ON note_events
            BEGIN SELECT RAISE(ABORT, 'simulated failure'); END;
            """, at: database)
        try shouldFail { try store.update(id: first.id, text: "#错误", color: 2) }
        try runSQL("DROP TRIGGER block_event", at: database)
        try check(store.all() == [second, saved])
        try shouldFail { try store.exportJSON(to: database) }

        let reopened = try NoteStore(url: database)
        try check(reopened.all() == [second, saved])
        let json = temporary.appendingPathComponent("晒笺.json")
        try reopened.exportJSON(to: json)
        try verifyJSON(json, saved: saved, second: second)
        let folder = try reopened.exportMarkdown(to: temporary)
        try check(folder.lastPathComponent.hasPrefix("晒笺-"))
        let folder2 = try reopened.exportMarkdown(to: temporary)
        try check(folder2 != folder)
        for root in [folder, folder2] {
            try verifyMarkdown(in: root, notes: [second, saved])
        }
        let future = temporary.appendingPathComponent("newer.sqlite3")
        try runSQL("PRAGMA user_version = 999", at: future)
        try shouldFail { _ = try NoteStore(url: future) }
        try verifyWeChat(in: temporary)
        print("StorageTests passed — notes, tags, state changes, rollback, persistence, JSON, Markdown, WeChat replay")
    }

    private static func scalar(_ sql: String, at url: URL) throws -> Int32 {
        var connection, statement: OpaquePointer?
        defer {
            sqlite3_finalize(statement)
            sqlite3_close_v2(connection)
        }
        try check(sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        try check(sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK)
        try check(sqlite3_step(statement) == SQLITE_ROW)
        return sqlite3_column_int(statement, 0)
    }

    private static func verifyWeChat(in directory: URL) throws {
        let database = directory.appendingPathComponent("wechat.sqlite3")
        let text = "  记得带书 🌿\n#读书 #周末 #读书  "
        let receipt = "example-fingerprint-1"
        do {
            let store = try NoteStore(url: database)
            try store.create(text: "原有便签", color: 0)
            try shouldFail { try store.createFromWeChat(text: "\n", color: 1, receipt: receipt) }
            try shouldFail { try store.createFromWeChat(text: text, color: 1, receipt: "") }
            try check(scalar("SELECT count(*) FROM sqlite_master WHERE name = 'wechat_receipts'", at: database) == 0)
            guard let first = try store.createFromWeChat(text: text, color: 1, receipt: receipt) else {
                throw Failure(reason: "First message should be saved")
            }
            try check(first.text == text && first.color == 1 && first.tags == ["读书", "周末"])
            try check(store.createFromWeChat(text: text, color: 2, receipt: receipt) == nil)
            try store.archive(id: first.id)
        }

        let reopened = try NoteStore(url: database)
        try check(reopened.createFromWeChat(text: text, color: 3, receipt: receipt) == nil)
        let prior = try reopened.all()
        try check(prior.count == 2 && prior.first?.archivedAt != nil)

        // A failure after the receipt, note and tags must leave the message retryable.
        let second = "example-fingerprint-2"
        try runSQL("""
            CREATE TRIGGER block_event BEFORE INSERT ON note_events
            BEGIN SELECT RAISE(ABORT, 'simulated failure'); END;
            """, at: database)
        try shouldFail { try reopened.createFromWeChat(text: text, color: 4, receipt: second) }
        try runSQL("DROP TRIGGER block_event", at: database)
        try check(reopened.all() == prior)
        try check(scalar("SELECT count(*) FROM wechat_receipts", at: database) == 1)
        try check(scalar("SELECT count(*) FROM note_tags", at: database) == 2)
        try check(reopened.createFromWeChat(text: text, color: 4, receipt: second)?.text == text)
        try check(reopened.all().count == 3)
        try check(scalar("SELECT count(*) FROM wechat_receipts", at: database) == 2)
        try check(scalar("SELECT count(*) FROM note_events WHERE kind = 'created'", at: database) == 3)
        try check(scalar("PRAGMA user_version", at: database) == 1)
        let export = directory.appendingPathComponent("wechat.json")
        try reopened.exportJSON(to: export)
        try check(!String(contentsOf: export, encoding: .utf8).contains("example-fingerprint"))
    }

    private struct Export: Decodable {
        struct Event: Decodable {
            let id: Int
            let kind: String
            let noteID: String
            let occurredAt: Date
            let color: Int
            let characterCount: Int
        }
        let schemaVersion: Int
        let exportedAt: Date
        let events: [Event]
        let notes: [Note]
    }

    private static func verifyJSON(_ url: URL, saved: Note, second: Note) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            return try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw)
        }
        let data = try decoder.decode(Export.self, from: Data(contentsOf: url))
        try check(data.schemaVersion == 1)
        try check(data.notes.map(\.id) == [second.id, saved.id])
        try check(data.notes[1].tags == saved.tags && data.notes[1].text == saved.text)
        try check(data.notes[1].completedAt != nil && data.notes[1].archivedAt != nil)
        try check(data.events.map(\.kind) == ["created", "updated", "completed", "archived",
                                            "reopened", "completed", "restored", "archived", "created"])
        try check(data.events.map(\.id) == Array(1...9))
        try check(data.events[1].characterCount == saved.text.count && data.events[1].color == saved.color)
        try check(data.events.dropLast().allSatisfy { $0.noteID == saved.id })
        try check(data.events.last?.noteID == second.id)
    }

    private static func verifyMarkdown(in directory: URL, notes: [Note]) throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        try check(files.count == notes.count)
        for (file, note) in zip(files, notes) {
            try check(file.pathExtension == "md")
            let source = try String(contentsOf: file, encoding: .utf8)
            try check(source.hasPrefix("---\nid: \"\(note.id)\"\ncreatedAt: "))
            try check(source.contains("\nupdatedAt: "))
            try check(source.contains("\narchivedAt: null\n") == (note.archivedAt == nil))
            try check(source.contains("\ncompletedAt: null\n") == (note.completedAt == nil))
            let tags = String(decoding: try JSONEncoder().encode(note.tags), as: UTF8.self)
            try check(source.hasSuffix("\ncolor: \(note.color)\ntags: \(tags)\n---\n" + note.text))
        }
    }
}
