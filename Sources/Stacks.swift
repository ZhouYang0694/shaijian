import Foundation

/// A display unit on the rope. Only explicitly merged groups are stored. A
/// temporary overflow pile can contain groups without changing their membership.
struct Pile {
    let ids: [String]  // front to back
    var automatic = false
    var front: String { ids[0] }
    var positionKey: String { automatic ? "overflow" : front }
}

struct Stacks {
    private let defaults: UserDefaults
    private var groups: [[String]]
    // Spatial order is independent of age. Moving a card must not make it newer.
    private var newest: [String]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        groups = defaults.array(forKey: "manualStacksV1") as? [[String]] ?? []
        newest = defaults.stringArray(forKey: "stackPriorityV1") ?? []
    }

    mutating func sync(_ notes: [Note], promoting id: String?) {
        let active = Set(notes.map(\.id))
        var unseen = active
        groups = groups.compactMap { group in
            let remaining = group.filter { unseen.remove($0) != nil }
            return remaining.count > 1 ? remaining : nil
        }
        unseen = active
        newest = newest.filter { unseen.remove($0) != nil }
        let arrivals = notes.filter { unseen.contains($0.id) }.sorted { $0.createdAt > $1.createdAt }
        newest.insert(contentsOf: arrivals.map(\.id), at: 0)
        if let id, active.contains(id) { promote([id]) }
        save()
    }

    func piles(in order: [String], capacity: Int) -> [Pile] {
        let byFront = Dictionary(uniqueKeysWithValues: groups.map { ($0[0], $0) })
        let hidden = Set(groups.flatMap { $0.dropFirst() })
        let all = order.compactMap { id in
            hidden.contains(id) ? nil : Pile(ids: byFront[id] ?? [id])
        }
        guard all.count > capacity else { return all }
        let priority = Dictionary(uniqueKeysWithValues: newest.enumerated().map { ($1, $0) })
        // Keep each manual pile intact even when it is inside the automatic one.
        let ranked = all.map { pile in
            (pile, pile.ids.compactMap { priority[$0] }.min() ?? Int.max)
        }.sorted { $0.1 < $1.1 }
        let overflow = ranked.dropFirst(max(0, capacity - 1)).map(\.0)
        let folded = Set(overflow.map(\.front))
        return [Pile(ids: overflow.flatMap(\.ids), automatic: true)] + all.filter { !folded.contains($0.front) }
    }

    mutating func merge(_ source: Pile, onto target: Pile) {
        if target.automatic {
            let moved = Set(source.ids)
            newest.removeAll { moved.contains($0) }
            newest.append(contentsOf: source.ids)
        } else {
            groups.removeAll { $0[0] == source.front || $0[0] == target.front }
            let ids = source.ids + target.ids
            groups.append(ids)
            promote(ids)
        }
        save()
    }

    mutating func detach(_ id: String) {
        groups = groups.compactMap { group in
            let rest = group.filter { $0 != id }
            return rest.count > 1 ? rest : nil
        }
        promote([id])
        save()
    }

    mutating func separate(_ pile: Pile) {
        groups.removeAll { $0[0] == pile.front }
        promote(pile.ids)
        save()
    }

    private mutating func promote(_ ids: [String]) {
        let moved = Set(ids)
        newest = ids + newest.filter { !moved.contains($0) }
    }

    private func save() {
        if defaults.array(forKey: "manualStacksV1") as? [[String]] != groups {
            defaults.set(groups, forKey: "manualStacksV1")
        }
        if defaults.stringArray(forKey: "stackPriorityV1") != newest {
            defaults.set(newest, forKey: "stackPriorityV1")
        }
    }
}
