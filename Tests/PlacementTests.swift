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
        try check(loaded.memos.count == 2, "Adding a note hid a pin")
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
        try check(loaded.memos == [c] && loaded.stackCount(c.id) == 3,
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

    private static func partialOverlap(_ defaults: UserDefaults) throws {
        let a = note(1), b = note(2)
        let line = fixture(defaults, [b, a])
        let anchor = line.center(of: b.id)
        for offset: CGFloat in [-64, 64] {
            let x = anchor + offset
            move(a, on: line, to: x)
            for current in [line, fixture(defaults, [b, a])] {
                try check(current.memos.count == 2 && current.stackCount(a.id) == 1,
                          "Overlapping papers became a stack")
                try near(current.center(of: a.id), x, "Free overlap snapped to another position")
                try near(current.center(of: b.id), anchor, "Overlapping a paper displaced its clip")
            }
        }
        move(a, on: line, to: anchor)
        let gap = abs(line.center(of: a.id) - line.center(of: b.id))
        try check(gap >= 39.99 && gap < Layout.cardWidth, "A quick drop should leave both pins accessible")
    }

    private static func densityAndScroll(_ defaults: UserDefaults) throws {
        let notes = (1...80).reversed().map { note($0) }
        let line = fixture(defaults, Array(notes.prefix(10)))
        func checkPins(_ expected: [Note]) throws {
            try check(Set(line.memos.map(\.id)) == Set(expected.map(\.id)) && line.memos.count == expected.count,
                      "Missing or duplicate covers on a crowded rope")
            try check(line.memos.allSatisfy { line.stackCount($0.id) == 1 }, "A stack was created automatically")
            let xs = line.memos.map { line.center(of: $0.id) }.sorted()
            for (left, right) in zip(xs, xs.dropFirst()) {
                try check(right - left >= 39.99, "Clips became too close to grab")
            }
        }
        // Ten papers still fit when the decorative gaps shrink.
        line.resize(width: Layout.cardWidth * 10 + 200)
        try checkPins(Array(notes.prefix(10)))
        let xs = line.memos.map { line.center(of: $0.id) }.sorted()
        try check(zip(xs, xs.dropFirst()).allSatisfy { pair in pair.1 - pair.0 >= Layout.cardWidth - 0.01 },
                  "Papers overlapped before the gaps were used")
        line.resize(width: width)
        line.sync(Array(notes.prefix(16)))
        try checkPins(Array(notes.prefix(16)))
        try near(line.maxScroll, 0, "Rope started scrolling before the clips needed it")
        try check(line.memos.allSatisfy { line.center(of: $0.id) >= 0 && line.center(of: $0.id) <= width },
                  "A moderately crowded rope should still show every clip")
        line.resize(width: 680)
        try checkPins(Array(notes.prefix(16)))
        try check(line.maxScroll > 0, "Narrowing the rope left no way to reach the other end")
        line.resize(width: width)
        line.sync(notes)
        try checkPins(notes)
        try check(line.maxScroll > 0, "Dense rope did not extend past the screen")
        line.pan(by: -line.maxScroll * 2)
        try near(line.scrollOffset, 0, "Scroll escaped the left end")
        let before = line.center(of: notes[0].id)
        line.pan(by: 73)
        try near(line.center(of: notes[0].id), before - 73, "Pan did not translate the rope")
        line.pan(by: -73)
        var reachable = Set<String>()
        for _ in 0...Int(ceil(line.maxScroll / 300)) {
            for (id, rect) in line.clipRects where rect.width >= Layout.clipTarget.width - 0.01
                    && rect.minX >= 0 && rect.maxX <= width {
                try near(rect.midX, line.center(of: id), "Clip hit region lagged behind the paper")
                reachable.insert(id)
            }
            line.pan(by: 300)
        }
        try near(line.scrollOffset, line.maxScroll, "Scroll escaped the right end")
        try check(reachable == Set(notes.map(\.id)), "Scrolling could not reach every independent clip")
        line.sync(Array(notes.prefix(4)))
        try checkPins(Array(notes.prefix(4)))
        try near(line.scrollOffset, 0, "Removing excess notes stranded the viewport")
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

    private static func dwellStack(_ defaults: UserDefaults) throws {
        let a = note(1), b = note(2)
        let line = fixture(defaults, [b, a])
        let anchor = line.center(of: b.id)
        line.pressed(a.id)
        // Stay near the same target for over half a second, without settling.
        for delta: CGFloat in [-8, 0, 8] {
            line.drag(a.id, x: anchor + delta, distance: 0)
            RunLoop.current.run(until: Date().addingTimeInterval(0.21))
        }
        try check(!line.canStack, "Moving steadily across a target armed a merge")
        line.release(a)
        try check(line.memos.count == 2, "Slow pass merged the notes")

        let x = line.center(of: b.id)
        line.pressed(a.id)
        line.drag(a.id, x: x, distance: 0)
        // Allow scheduling jitter on both sides of the 350 ms threshold.
        let started = Date()
        RunLoop.current.run(until: started.addingTimeInterval(0.29))
        try check(!line.canStack, "A brief pause armed the stack too early")
        RunLoop.current.run(until: started.addingTimeInterval(0.42))
        try check(line.canStack && line.memos.count == 2, "Dwell should arm the drop and wait for release")
        line.drag(a.id, x: x - 70, distance: 0)
        try check(!line.canStack && line.stackTarget == nil, "Moving away left the merge armed")
        line.release(a)
        try check(line.memos.count == 2, "Moving away after the prompt still merged notes")

        line.pressed(a.id)
        line.drag(a.id, x: x, distance: 0)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        line.release(a)
        for current in [line, fixture(defaults, [b, a])] {
            try check(current.memos == [a] && current.stackCount(a.id) == 2,
                      "Releasing after the prompt did not create a persistent stack")
            try near(current.center(of: a.id), x, "Merged stack moved away from the target")
        }
    }

    private static func oldPreferences(_ defaults: UserDefaults) throws {
        let notes = (1...15).map { note($0) }
        let ids = notes.map(\.id)
        defaults.set(ids, forKey: "pinOrder")
        defaults.set(Array(ids.reversed()), forKey: "stackPriorityV1")
        defaults.set([[ids[0], ids[1]]], forKey: "manualStacksV1")
        defaults.set(["overflow": 0.2, ids[0]: 0.25, ids[5]: 0.7], forKey: "clipPositionsV1")
        let line = fixture(defaults, notes)
        try check(line.memos.count == 14 && line.stackCount(ids[0]) == 2,
                  "Old automatic overflow should dissolve without changing manual piles")
        try check(line.memos.allSatisfy { $0.id == ids[0] || line.stackCount($0.id) == 1 },
                  "Old overflow turned into a saved group")
        line.recenter()
        line.resize(width: 640)
        line.pan(by: line.maxScroll)
        let a = line.memos.last!, b = line.memos.dropLast().last!
        let x = line.center(of: b.id)
        line.pressed(a.id)
        line.drag(a.id, x: x, distance: 0)
        try check(line.stackTarget == b.id, "A scrolled drag used the wrong coordinate space")
        line.drag(a.id, x: 1000, distance: 0)
        try check(line.stackTarget == nil, "Dragging beyond the rope armed a hidden stack")
        line.resetDrag()
        let fresh = note(16)
        line.pan(by: -line.maxScroll)
        line.sync([fresh] + notes, bringForward: fresh.id)
        try check(line.clipRects[fresh.id] != nil && line.scrollOffset > 0,
                  "A newly hung card stayed outside the viewport")
        line.resize(width: width)
        try check(line.stackCount(ids[0]) == 2, "Manual group changed during scrolling")
    }

    private static func edgeDwell(_ defaults: UserDefaults) throws {
        let a = note(1), b = note(2), c = note(3)
        let line = fixture(defaults, [c, b, a])
        move(c, on: line, to: width)
        let x = line.center(of: c.id)
        let neighbor = line.center(of: b.id)
        line.pressed(a.id)
        line.drag(a.id, x: x + 75, distance: 0)
        try check(line.stackTarget == nil, "Clamping the last clip should not imply alignment")
        line.drag(a.id, x: x, distance: 0)
        try check(line.stackTarget == c.id, "The last clip cannot be stacked")
        line.drag(a.id, x: x + 60, distance: 0)
        try check(line.stackTarget == nil, "Leaving past the last clip did not cancel")
        line.resetDrag()
        line.merge(a.id, onto: c.id)
        try near(line.center(of: b.id), neighbor, "A merge moved an unrelated neighbor")
        try near(line.center(of: a.id), x, "Merged cover left the end of the rope")
    }

    private static func mixedStacks(_ defaults: UserDefaults) throws {
        let a = note(1), b = note(2)
        let line = fixture(defaults, [b, a])
        line.merge(b.id, onto: a.id)
        let notes = (3...50).reversed().map { note($0) } + [b, a]
        line.sync(notes)
        let loaded = fixture(defaults, notes)
        for w in [width, 680, width * 3] {
            loaded.resize(width: w)
            try check(loaded.memos.count == notes.count - 1 && loaded.stackCount(b.id) == 2,
                      "Crowding changed a manual stack")
            loaded.expand(b.id)
            try check(Set(loaded.memos.map(\.id)) == Set(notes.map(\.id)),
                      "Opening a stack hid nearby notes or lost members")
            loaded.collapse()
        }
    }

    static func main() throws {
        let checks: [(String, (UserDefaults) throws -> Void)] = [
            ("free drag, grab offset, archive direction", dragAndArchive),
            ("persistence, edit, insertion", persistenceAndEdits),
            ("edge clamping and relative resizing", edgesAndResize),
            ("crossing, order, persistent recentering", crossAndRecenter),
            ("manual stacks, extraction and persistence", manualStacks),
            ("archived stack members stay archived", archivedMembers),
            ("partial overlap and pin accessibility", partialOverlap),
            ("crowding, resize and scroll reachability", densityAndScroll),
            ("cancel and quick drag do not merge", cancelStack),
            ("stationary dwell, cancellation and release", dwellStack),
            ("last clip dwell and stable neighbors", edgeDwell),
            ("legacy preferences, scrolled drag and arrival", oldPreferences),
            ("manual piles survive crowding", mixedStacks)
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
