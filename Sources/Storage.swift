import Foundation
import SQLite3

struct Note: Codable, Equatable, Identifiable {
    let id: String
    let text: String
    let color: Int
    let createdAt: Date
    let updatedAt: Date
    let archivedAt: Date?
    let completedAt: Date?
    let tags: [String]

    // Keep the first appearance of each tag. A word boundary avoids C# and URL fragments.
    static func extractTags(from text: String) -> [String] {
        var seen = Set<String>()
        var tags: [String] = []
        var boundary = true
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let character = text[cursor]
            text.formIndex(after: &cursor)
            if boundary && character == "#" {
                let start = cursor
                while cursor < text.endIndex {
                    let part = text[cursor]
                    guard part.isLetter || part.isNumber || part == "_" || part == "-" else { break }
                    text.formIndex(after: &cursor)
                }
                let tag = String(text[start..<cursor])
                if !tag.isEmpty, seen.insert(tag).inserted { tags.append(tag) }
            }
            boundary = character.isWhitespace || "，。；、！？：“‘（【《「『,([{".contains(character)
        }
        return tags
    }
}

private struct NoteEvent: Encodable {
    let id: Int64
    let noteID: String
    let kind: String
    let occurredAt: Date
    let color: Int
    let characterCount: Int
}

private struct Snapshot: Encodable {
    let schemaVersion = 1
    let exportedAt: Date
    let notes: [Note]
    let events: [NoteEvent]
}

private struct StorageError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

final class NoteStore {
    private let db: OpaquePointer
    private let databaseURL: URL
    private let lock = NSLock()

    static func defaultURL() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appendingPathComponent("Clothesline", isDirectory: true)
            .appendingPathComponent("notes.sqlite3")
    }

    init(url: URL) throws {
        guard url.isFileURL else { throw StorageError("请选择本机上的便签文件夹。") }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw StorageError("无法创建便签文件夹，请检查磁盘空间和写入权限。")
        }
        var connection: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &connection, flags, nil) == SQLITE_OK, let connection else {
            if let connection { sqlite3_close_v2(connection) }
            throw StorageError("无法打开便签数据库，请检查文件夹权限。")
        }
        databaseURL = url.standardizedFileURL.resolvingSymlinksInPath()
        db = connection
        sqlite3_busy_timeout(db, 1_000)
        try execute("PRAGMA foreign_keys = ON")
        try transaction(writing: true) {
            let versions = try query("PRAGMA user_version") { sqlite3_column_int($0, 0) }
            if versions.first == 1 { return }
            guard versions.first == 0 else {
                throw StorageError("数据库版本与当前应用不兼容，请使用对应版本的晒笺。")
            }
            // Store UTC Unix seconds with subsecond precision in both tables.
            try execute("""
                CREATE TABLE notes (
                    id TEXT PRIMARY KEY NOT NULL,
                    text TEXT NOT NULL,
                    color INTEGER NOT NULL CHECK (color BETWEEN 0 AND 4),
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    archived_at REAL,
                    completed_at REAL
                )
                """)
            try execute("""
                CREATE TABLE note_tags (
                    note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                    position INTEGER NOT NULL,
                    tag TEXT NOT NULL,
                    PRIMARY KEY (note_id, position),
                    UNIQUE (tag, note_id)
                ) WITHOUT ROWID
                """)
            try execute("""
                CREATE TABLE note_events (
                    id INTEGER PRIMARY KEY,
                    note_id TEXT NOT NULL REFERENCES notes(id),
                    kind TEXT NOT NULL CHECK (kind IN
                        ('created','updated','archived','restored','completed','reopened')),
                    occurred_at REAL NOT NULL,
                    color INTEGER NOT NULL,
                    character_count INTEGER NOT NULL
                )
                """)
            try execute("CREATE INDEX events_by_note ON note_events(note_id, id)")
            try execute("CREATE INDEX events_by_time ON note_events(occurred_at)")
            try execute("PRAGMA user_version = 1")
        }
    }

    deinit { sqlite3_close_v2(db) }

    func all() throws -> [Note] {
        try transaction { try loadNotes() }
    }

    @discardableResult
    func create(text: String, color: Int) throws -> Note {
        try validate(text, color)
        return try transaction(writing: true) { try insert(text: text, color: color) }
    }

    /// Claim the caller's opaque message fingerprint and save the note in one
    /// transaction. A replay returns nil, even if the original was edited or archived.
    @discardableResult
    func createFromWeChat(text: String, color: Int, receipt: String) throws -> Note? {
        try validate(text, color)
        guard !receipt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StorageError("缺少微信消息标识。")
        }
        return try transaction(writing: true) {
            try execute("""
                CREATE TABLE IF NOT EXISTS wechat_receipts (
                    receipt TEXT PRIMARY KEY NOT NULL
                ) WITHOUT ROWID
                """)
            try execute("""
                INSERT INTO wechat_receipts (receipt) VALUES (?1)
                ON CONFLICT(receipt) DO NOTHING
                """, [.text(receipt)])
            guard sqlite3_changes(db) == 1 else { return nil }
            return try insert(text: text, color: color)
        }
    }

    private func insert(text: String, color: Int) throws -> Note {
        let id = UUID().uuidString
        let now = Value.seconds(Date().timeIntervalSince1970)
        try execute("""
            INSERT INTO notes (id, text, color, created_at, updated_at)
            VALUES (?1, ?2, ?3, ?4, ?4)
            """, [.text(id), .text(text), .integer(color), now])
        return try recordChange(id, "created", newText: text, now: now)
    }

    @discardableResult
    func update(id: String, text: String, color: Int) throws -> Note {
        try validate(text, color)
        return try change(id, "updated", newText: text) { now in
            try execute("""
                UPDATE notes SET text = ?1, color = ?2, updated_at = ?3
                WHERE id = ?4 AND (text <> ?1 OR color <> ?2)
                """, [.text(text), .integer(color), now, .text(id)])
        }
    }

    @discardableResult
    func archive(id: String) throws -> Note {
        try change(id, "archived") { now in
            try execute("""
                UPDATE notes SET archived_at = ?1, updated_at = ?1
                WHERE id = ?2 AND archived_at IS NULL
                """, [now, .text(id)])
        }
    }

    @discardableResult
    func restore(id: String) throws -> Note {
        try change(id, "restored") { now in
            try execute("""
                UPDATE notes SET archived_at = NULL, updated_at = ?1
                WHERE id = ?2 AND archived_at IS NOT NULL
                """, [now, .text(id)])
        }
    }

    @discardableResult
    func setCompleted(id: String, completed: Bool) throws -> Note {
        try change(id, completed ? "completed" : "reopened") { now in
            let sql = completed
                ? "UPDATE notes SET completed_at = ?1, updated_at = ?1 WHERE id = ?2 AND completed_at IS NULL"
                : "UPDATE notes SET completed_at = NULL, updated_at = ?1 WHERE id = ?2 AND completed_at IS NOT NULL"
            try execute(sql, [now, .text(id)])
        }
    }

    func exportJSON(to url: URL) throws {
        guard url.isFileURL,
              url.standardizedFileURL.resolvingSymlinksInPath() != databaseURL else {
            throw StorageError("请选择新的 JSON 文件，避免覆盖便签数据库。")
        }
        // Capture both collections in one read transaction, then release the database before writing.
        let snapshot = try transaction {
            let notes = try loadNotes()
            let events = try query("""
                SELECT id, note_id, kind, occurred_at, color, character_count
                FROM note_events ORDER BY id
                """) { row in
                NoteEvent(id: sqlite3_column_int64(row, 0), noteID: try string(row, 1),
                    kind: try string(row, 2), occurredAt: date(row, 3),
                    color: Int(sqlite3_column_int(row, 4)),
                    characterCount: Int(sqlite3_column_int64(row, 5)))
            }
            return Snapshot(exportedAt: Date(), notes: notes, events: events)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.ISO8601Format(.init(includingFractionalSeconds: true)))
        }
        do {
            try encoder.encode(snapshot).write(to: url, options: .atomic)
        } catch {
            throw StorageError("无法导出便签，请检查磁盘空间或选择其他保存位置。")
        }
    }

    private func validate(_ text: String, _ color: Int) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StorageError("请先写下便签内容。")
        }
        guard (0...4).contains(color) else { throw StorageError("请选择一种可用的便签颜色。") }
    }

    private func loadNotes(id: String? = nil) throws -> [Note] {
        // Two indexed reads per snapshot, independent of the number of notes.
        let parameters: [Value] = id.map { [.text($0)] } ?? []
        var tags: [String: [String]] = [:]
        let tagFilter = id == nil ? "" : "WHERE note_id = ?1 "
        _ = try query("SELECT note_id, tag FROM note_tags " + tagFilter + "ORDER BY note_id, position",
                      parameters) { row in
            let noteID = try string(row, 0)
            tags[noteID, default: []].append(try string(row, 1))
        }
        let sql = "SELECT id, text, color, created_at, updated_at, archived_at, completed_at FROM notes "
        let filter = id == nil ? "ORDER BY created_at DESC, rowid DESC" : "WHERE id = ?1"
        return try query(sql + filter, parameters) { row in
            let noteID = try string(row, 0)
            return Note(id: noteID, text: try string(row, 1),
                        color: Int(sqlite3_column_int(row, 2)), createdAt: date(row, 3),
                        updatedAt: date(row, 4),
                        archivedAt: sqlite3_column_type(row, 5) == SQLITE_NULL ? nil : date(row, 5),
                        completedAt: sqlite3_column_type(row, 6) == SQLITE_NULL ? nil : date(row, 6),
                        tags: tags[noteID] ?? [])
        }
    }

    // A repeated archive, restore or unchanged edit should not skew usage statistics.
    private func change(_ id: String, _ kind: String, newText: String? = nil,
                        apply: (Value) throws -> Void) throws -> Note {
        try transaction(writing: true) {
            let now = Value.seconds(Date().timeIntervalSince1970)
            try apply(now)
            return try recordChange(id, kind, newText: newText, now: now)
        }
    }

    // Called immediately after the note write, inside its transaction.
    private func recordChange(_ id: String, _ kind: String, newText: String?, now: Value) throws -> Note {
        let changed = sqlite3_changes(db) == 1
        if changed, let newText {
            try execute("DELETE FROM note_tags WHERE note_id = ?1", [.text(id)])
            for (position, tag) in Note.extractTags(from: newText).enumerated() {
                try execute("INSERT INTO note_tags (note_id, position, tag) VALUES (?1, ?2, ?3)",
                            [.text(id), .integer(position), .text(tag)])
            }
        }
        guard let note = try loadNotes(id: id).first else {
            throw StorageError("找不到这张便签，请重新打开便签列表。")
        }
        if changed {
            try execute("""
                INSERT INTO note_events (note_id, kind, occurred_at, color, character_count)
                VALUES (?1, ?2, ?3, ?4, ?5)
                """, [.text(id), .text(kind), now, .integer(note.color), .integer(note.text.count)])
        }
        return note
    }

    private func transaction<T>(writing: Bool = false, _ work: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        try execute(writing ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try work()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private enum Value {
        case text(String), integer(Int), seconds(Double)
    }

    private func execute(_ sql: String, _ values: [Value] = []) throws {
        _ = try query(sql, values) { _ in () }
    }

    private func query<T>(_ sql: String, _ values: [Value] = [],
                          row: (OpaquePointer) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw databaseError() }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let slot = Int32(offset + 1)
            let result: Int32
            switch value {
            case .text(let text):
                guard let length = Int32(exactly: text.utf8.count) else {
                    throw StorageError("便签内容太长，请分成几张保存。")
                }
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                result = sqlite3_bind_text(statement, slot, text, length, transient)
            case .integer(let number):
                result = sqlite3_bind_int64(statement, slot, Int64(number))
            case .seconds(let time):
                result = sqlite3_bind_double(statement, slot, time)
            }
            guard result == SQLITE_OK else { throw databaseError() }
        }
        var results: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: results.append(try row(statement))
            case SQLITE_DONE: return results
            default: throw databaseError()
            }
        }
    }

    private func string(_ row: OpaquePointer, _ index: Int32) throws -> String {
        guard let bytes = sqlite3_column_text(row, index) else { throw databaseError() }
        let count = Int(sqlite3_column_bytes(row, index))
        return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
    }

    private func date(_ row: OpaquePointer, _ index: Int32) -> Date {
        Date(timeIntervalSince1970: sqlite3_column_double(row, index))
    }

    private func databaseError() -> StorageError {
        switch sqlite3_errcode(db) {
        case SQLITE_BUSY, SQLITE_LOCKED: return StorageError("便签数据库正忙，请稍后重试。")
        case SQLITE_READONLY, SQLITE_PERM: return StorageError("无法写入便签数据库，请检查文件权限。")
        case SQLITE_FULL: return StorageError("磁盘空间不足，请腾出空间后重试。")
        case SQLITE_NOTADB, SQLITE_CORRUPT: return StorageError("便签数据库已损坏，请保留原文件并从备份恢复。")
        case SQLITE_TOOBIG: return StorageError("便签内容太长，请分成几张保存。")
        default: return StorageError("读写便签数据库失败，请稍后重试。")
        }
    }
}

extension NoteStore {
    @discardableResult
    func exportMarkdown(to directory: URL) throws -> URL {
        guard directory.isFileURL else { throw StorageError("请选择本机上的导出文件夹。") }
        let notes = try all()
        do {
            let folder = try makeExportFolder(in: directory)
            for (index, note) in notes.enumerated() {
                let file = folder.appendingPathComponent(note.markdownFilename(index: index + 1))
                try note.markdown().write(to: file, options: .withoutOverwriting)
            }
            return folder
        } catch {
            throw StorageError("未能完整导出 Markdown，请检查磁盘空间或选择其他文件夹。")
        }
    }

    private func makeExportFolder(in directory: URL) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = "晒笺-" + formatter.string(from: Date())
        var name = base
        var suffix = 1
        while true {
            let folder = directory.appendingPathComponent(name, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                return folder
            } catch CocoaError.fileWriteFileExists {
                suffix += 1
                name = "\(base)-\(suffix)"
            }
        }
    }
}

private extension Note {
    func markdownFilename(index: Int) -> String {
        let firstLine = text.prefix { !$0.isNewline }
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]").union(.controlCharacters)
        let title = String(firstLine.unicodeScalars.prefix(32))
            .components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(format: "%04d", index) + (title.isEmpty ? "" : "-" + title) + ".md"
    }

    func markdown() throws -> Data {
        func stamp(_ date: Date?) -> String {
            date?.ISO8601Format(.init(includingFractionalSeconds: true)) ?? "null"
        }
        // Quoted JSON strings and arrays are valid YAML, even for tags like #true and #123.
        let encoder = JSONEncoder()
        let safeID = String(decoding: try encoder.encode(id), as: UTF8.self)
        let safeTags = String(decoding: try encoder.encode(tags), as: UTF8.self)
        let document = """
            ---
            id: \(safeID)
            createdAt: \(stamp(createdAt))
            updatedAt: \(stamp(updatedAt))
            archivedAt: \(stamp(archivedAt))
            completedAt: \(stamp(completedAt))
            color: \(color)
            tags: \(safeTags)
            ---
            \(text)
            """
        return Data(document.utf8)
    }
}
