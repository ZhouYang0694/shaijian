import Foundation

/// Model-level drag regression tests. No windows, hotkeys, pasteboard or SQLite store.
@main
@MainActor
enum PlacementTests {
    private static let width: CGFloat = 1440

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func check(_ ok: Bool, _ message: String, line: Int = #line) throws {
        guard ok else { throw Failure(description: "PlacementTests.swift:\(line) \(message)") }
    }

    private static func near(_ actual: CGFloat, _ expected: CGFloat, _ message: String, line: Int = #line) throws {
        try check(abs(actual - expected) <= 0.75, "\(message): expected \(expected), got \(actual)", line: line)
    }

    private static func note(_ index: Int) -> Note {
        let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index))
        return Note(id: UUID().uuidString, text: "测试 \(index)", color: index % 5, createdAt: date,
                    updatedAt: date, archivedAt: nil, completedAt: nil, tags: [])
    }

    private static func fixture(_ defaults: UserDefaults, _ notes: [Note]) -> Line {
        let line = Line(defaults: defaults)
        line.resize(width: width)
        line.sync(notes)
        line.revealed = true
        return line
    }

    private static func move(_ note: Note, on line: Line, to x: CGFloat) {
        line.pressed(note.id, pointerX: line.center(of: note.id))
        line.drag(note.id, x: x, distance: 0)
        line.release(note)
    }

    private static func dragAndArchive(_ defaults: UserDefaults) throws {
        let a = note(1)
        let line = fixture(defaults, [a])
        var archived: [String] = []
        line.onArchive = { archived.append($0.id) }

        let start = line.center(of: a.id)
        try near(start, width / 2, "Initial single note should be centered")
        move(a, on: line, to: start + 37)
        try near(line.center(of: a.id), start + 37, "A small free drag must not snap to a slot")

        // The pointer is left of the pin. Every drag event uses an absolute window x.
        let pin = line.center(of: a.id)
        let grab = pin - 49
        line.pressed(a.id, pointerX: grab)
        line.drag(a.id, x: grab + 16, distance: 0)
        try near(line.center(of: a.id), pin + 16, "Off-center grab jumped to pointer")
        line.drag(a.id, x: grab + 37, distance: 0)
        try near(line.center(of: a.id), pin + 37, "Repeated events accumulated absolute positions")
        line.release(a)
        try near(line.center(of: a.id), pin + 37, "Off-center release changed the pin")

        let x = line.center(of: a.id)
        line.pressed(a.id, pointerX: x)
        line.drag(a.id, x: x + 185, distance: 65)
        line.release(a)
        try check(archived.isEmpty, "A mostly horizontal gesture archived the note")
        try near(line.center(of: a.id), x + 185, "Diagonal movement should follow the horizontal drag")

        let down = line.center(of: a.id) + 33
        line.pressed(a.id, pointerX: down)
        line.drag(a.id, x: down, distance: 25)
        line.release(a)
        try check(archived.isEmpty, "A short tug archived the note")
        line.pressed(a.id, pointerX: down)
        line.drag(a.id, x: down, distance: 65)
        try check(archived.isEmpty, "A downward pull archived before release")
        line.release(a)
        try check(archived == [a.id], "A straight pull should archive exactly once on release")
    }

    private static func persistenceAndEdits(_ defaults: UserDefaults) throws {
        let a = note(1)
        let line = fixture(defaults, [a])
        let target = width / 2 - 310
        move(a, on: line, to: target)
        line.revealed = false
        line.resize(width: width)
        line.revealed = true
        try near(line.center(of: a.id), target, "Hide/show lost the position")

        let loaded = fixture(defaults, [a])
        try near(loaded.center(of: a.id), target, "A new Line failed to restore the saved position")
        let edited = Note(id: a.id, text: "修改后的内容", color: 4, createdAt: a.createdAt,
                          updatedAt: a.updatedAt.addingTimeInterval(10), archivedAt: nil, completedAt: nil, tags: [])
        loaded.sync([edited])
        try check(loaded.memos == [edited], "Content changes were not applied")
        try near(loaded.center(of: a.id), target, "Editing moved the pin")
        let b = note(2)
        loaded.sync([b, edited], bringForward: b.id)
        try check(loaded.memos.count == 2, "Both notes should fit on one page")
        try near(loaded.center(of: a.id), target, "Adding a note displaced a free pin with space available")
        try check(abs(loaded.center(of: b.id) - target) >= Layout.cardWidth, "New note overlaps old note")
    }

    private static func edgesAndResize(_ defaults: UserDefaults) throws {
        let a = note(1)
        let line = fixture(defaults, [a])
        func bounds(_ w: CGFloat) throws -> (CGFloat, CGFloat) {
            line.resize(width: w)
            move(a, on: line, to: -2 * w)
            let left = line.center(of: a.id)
            move(a, on: line, to: 3 * w)
            let right = line.center(of: a.id)
            let half = Layout.cardWidth / 2
            try check(left >= half - 0.75 && left < w / 3, "Left endpoint is invalid: \(left)")
            try check(right <= w - half + 0.75 && right > 2 * w / 3, "Right endpoint is invalid: \(right)")
            return (left, right)
        }
        let wider: CGFloat = 1920
        let (newLeft, newRight) = try bounds(wider)
        let (left, right) = try bounds(width)
        let x = width / 2 + 270
        move(a, on: line, to: x)
        line.resize(width: wider)
        let actual = line.center(of: a.id)
        // Position can be normalized to the panel or to the usable span between end stops.
        let byScreen = x / width * wider
        let bySpan = newLeft + (x - left) / (right - left) * (newRight - newLeft)
        try check(min(abs(actual - byScreen), abs(actual - bySpan)) <= 1.5,
                  "Resize lost relative position: \(actual) instead of \(byScreen) or \(bySpan)")
        line.resize(width: width)
        try near(line.center(of: a.id), x, "Round-trip resize drifted")
    }

    private static func crossAndRecenter(_ defaults: UserDefaults) throws {
        let notes = [note(2), note(1)]
        let line = fixture(defaults, notes)
        guard line.memos.count == 2, let a = line.memos.first, let b = line.memos.last else {
            throw Failure(description: "Missing pair of notes")
        }
        let original = line.memos.map { line.center(of: $0.id) }
        try check(original[0] < original[1], "Initial order is not left-to-right")
        move(a, on: line, to: original[1] + Layout.cardWidth + 65)
        try check(line.memos.map(\.id) == [b.id, a.id], "Crossing another note did not update the order")
        try check(line.center(of: a.id) > line.center(of: b.id), "Visual order disagrees with stored order")
        let reloaded = fixture(defaults, notes)
        try check(reloaded.memos == line.memos, "Crossed order was not persisted")
        try near(reloaded.center(of: a.id), line.center(of: a.id), "Crossed position was not persisted")

        reloaded.recenter()
        for current in [reloaded, fixture(defaults, notes)] {
            try check(current.memos.count == original.count, "Recenter lost a note")
            for (index, memo) in current.memos.enumerated() {
                try near(current.center(of: memo.id), original[index], "Recenter did not restore default spacing")
            }
        }
    }

    private static func manualStacks(_ defaults: UserDefaults) throws {
        let a = note(1), b = note(2), c = note(3)
        let notes = [c, b, a]
        let line = fixture(defaults, notes)
        line.merge(b.id, onto: a.id)
        line.merge(c.id, onto: b.id)
        try check(line.memos == [c] && line.activeCount == 3, "Merging must change only the visible covers")
        let loaded = fixture(defaults, notes)
        try check(loaded.memos == [c] && loaded.stackCount(c.id) == 3 && !loaded.isAutomatic(c.id),
                  "The hand-made stack or its top card did not persist")
        loaded.expand(c.id)
        try check(loaded.isExpanded && Set(loaded.memos.map(\.id)) == Set(notes.map(\.id)),
                  "Expansion lost a member")
        loaded.takeOut(b.id)
        try check(!loaded.isExpanded && loaded.memos.contains(b) && loaded.stackCount(c.id) == 2,
                  "Removing the middle member should leave a pair and a single")
        let pair = fixture(defaults, notes)
        try check(pair.stackCount(c.id) == 2 && pair.stackCount(b.id) == 1, "Extraction did not persist")
        pair.unstack(c.id)
        let split = fixture(defaults, notes)
        try check(Set(split.memos.map(\.id)) == Set(notes.map(\.id)), "Unstack did not persist")
    }

    private static func archivedMembers(_ defaults: UserDefaults) throws {
        let a = note(1), b = note(2), c = note(3)
        let line = fixture(defaults, [c, b, a])
        line.merge(b.id, onto: a.id)
        line.merge(c.id, onto: b.id)
        func archived(_ n: Note) -> Note {
            Note(id: n.id, text: n.text, color: n.color, createdAt: n.createdAt, updatedAt: n.updatedAt,
                 archivedAt: Date(), completedAt: nil, tags: [])
        }
        line.sync([archived(c), b, a])
        guard let cover = line.memos.first else { throw Failure(description: "Archiving hid the whole stack") }
        try check(cover.id != c.id && line.stackCount(cover.id) == 2, "Archived cover still in the stack")
        line.expand(cover.id)
        try check(Set(line.memos.map(\.id)) == [a.id, b.id], "Archived cover resurfaced after expanding")
        let rows = [archived(c), b, archived(a)]
        line.sync(rows)
        for current in [line, fixture(defaults, rows)] {
            current.collapse()
            try check(current.memos == [b] && current.activeCount == 1 && current.stackCount(b.id) == 1,
                      "Archiving all but one member left a stale stack")
        }
    }

    private static func automaticStacks(_ defaults: UserDefaults) throws {
        let line = fixture(defaults, [])
        let capacity = line.capacity
        let notes = (1...(capacity * 2 + 2)).reversed().map { note($0) }
        line.sync(notes)
        let recent = Set(notes.prefix(capacity - 1).map(\.id))
        let older = Set(notes.dropFirst(capacity - 1).map(\.id))
        let covers = line.memos.filter { line.isAutomatic($0.id) }
        guard covers.count == 1, let cover = covers.first else {
            throw Failure(description: "Expected one automatic stack for overflow")
        }
        try check(line.memos.count == capacity && recent.isSubset(of: Set(line.memos.map(\.id))),
                  "Overflow should leave the latest cards visible")
        try check(line.stackCount(cover.id) == older.count, "Wrong automatic stack count")
        line.expand(cover.id)
        var seen = [String]()
        var oldestPage = 0
        let oldest = notes.last!
        for index in 0..<line.pages {
            line.go(to: index)
            seen += line.memos.map(\.id).filter { older.contains($0) }
            if line.memos.contains(oldest) { oldestPage = index }
        }
        try check(Set(seen) == older && seen.count == older.count, "Overflow pages skipped or repeated a card")
        line.go(to: oldestPage)
        line.takeOut(oldest.id)
        try check(!line.isExpanded && line.memos.contains(oldest) && line.stackCount(oldest.id) == 1,
                  "An extracted card immediately went back into overflow")
        line.resize(width: width * 4)
        try check(Set(line.memos.map(\.id)) == Set(notes.map(\.id)), "More space should release all overflow")
        line.resize(width: width)
        try check(line.memos.contains { line.isAutomatic($0.id) }, "Narrowing the screen failed to restack")
        line.sync(Array(notes.prefix(capacity)))
        try check(line.memos.count == capacity && line.memos.allSatisfy { line.stackCount($0.id) == 1 },
                  "A full but fitting rope should have no automatic stack")
    }

    private static func cancelStack(_ defaults: UserDefaults) throws {
        let a = note(1), b = note(2)
        let line = fixture(defaults, [b, a])
        let x = line.center(of: a.id), other = line.center(of: b.id)
        line.pressed(a.id)
        line.drag(a.id, x: other, distance: 6)
        try check(line.stackTarget == b.id && !line.canStack, "No dwell period")
        line.drag(a.id, x: x + 12, distance: 5)
        RunLoop.current.run(until: Date().addingTimeInterval(0.55))
        try check(!line.canStack && line.stackTarget == nil, "Old drop timer fired")
        line.release(a)
        move(a, on: line, to: other)
        try check(line.memos.count == 2 && line.stackCount(a.id) == 1, "Quick pass merged notes")
        line.pressed(b.id)
        line.drag(b.id, x: line.center(of: a.id), distance: 0)
        RunLoop.current.run(until: Date().addingTimeInterval(0.55))
        try check(line.canStack, "Dwell failed to arm")
        line.resetDrag()
        line.release(b)
        try check(!line.canStack && line.stackTarget == nil && line.memos.count == 2, "Cancel still merged")
    }

    private static func mixedStacks(_ defaults: UserDefaults) throws {
        let a = note(1), b = note(2)
        let line = fixture(defaults, [b, a])
        line.merge(b.id, onto: a.id)
        let recent = (3...(line.capacity + 4)).reversed().map { note($0) }
        let notes = recent + [b, a]
        line.sync(notes)
        let cover = try requireAuto(line)
        line.expand(cover.id)
        try check(line.memos.contains(a) && line.memos.contains(b), "Hidden manual notes unreachable")
        line.collapse()
        let reloaded = fixture(defaults, notes)
        reloaded.resize(width: width * 3)
        try check(reloaded.stackCount(b.id) == 2 && !reloaded.isAutomatic(b.id), "Overflow destroyed a manual pile")
        reloaded.resize(width: width)
        let target = try requireAuto(reloaded)
        let fresh = recent[0]
        reloaded.merge(fresh.id, onto: target.id)
        let newTarget = try requireAuto(reloaded)
        reloaded.expand(newTarget.id)
        try check(reloaded.memos.contains(fresh), "Explicit drop onto overflow did not move the note")
    }

    private static func requireAuto(_ line: Line) throws -> Note {
        guard let cover = line.memos.first(where: { line.isAutomatic($0.id) }) else {
            throw Failure(description: "Missing overflow")
        }
        return cover
    }

    static func main() throws {
        let checks: [(String, (UserDefaults) throws -> Void)] = [
            ("free drag, grab offset, archive direction", dragAndArchive),
            ("persistence, edit, insertion", persistenceAndEdits),
            ("edge clamping and relative resizing", edgesAndResize),
            ("crossing, order, persistent recentering", crossAndRecenter),
            ("manual stacks, extraction and persistence", manualStacks),
            ("archived stack members stay archived", archivedMembers),
            ("automatic stacks, paging, extraction and resize", automaticStacks),
            ("cancel and quick drag do not merge", cancelStack),
            ("manual piles survive automatic overflow", mixedStacks)
        ]
        for (name, run) in checks {
            let suite = "test.Placement.\(UUID().uuidString)"
            guard let defaults = UserDefaults(suiteName: suite) else {
                throw Failure(description: "Could not create isolated test preferences")
            }
            defer { defaults.removePersistentDomain(forName: suite) }
            try run(defaults)
            print("PASS \(name)")
        }
    }
}
