import Foundation

/// A pile is one clip. Only a deliberate drop can give it multiple members.
struct Pile {
    let ids: [String]  // front to back
    var front: String { ids[0] }
}

struct Stacks {
    private let defaults: UserDefaults
    private var groups: [[String]]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        groups = defaults.array(forKey: "manualStacksV1") as? [[String]] ?? []
    }

    mutating func sync(_ notes: [Note]) {
        var unseen = Set(notes.map(\.id))
        groups = groups.compactMap { group in
            let remaining = group.filter { unseen.remove($0) != nil }
            return remaining.count > 1 ? remaining : nil
        }
        save()
    }

    func piles(in order: [String]) -> [Pile] {
        let byFront = Dictionary(uniqueKeysWithValues: groups.map { ($0[0], $0) })
        let hidden = Set(groups.flatMap { $0.dropFirst() })
        return order.compactMap { id in
            hidden.contains(id) ? nil : Pile(ids: byFront[id] ?? [id])
        }
    }

    mutating func merge(_ source: Pile, onto target: Pile) {
        groups.removeAll { $0[0] == source.front || $0[0] == target.front }
        groups.append(source.ids + target.ids)
        save()
    }

    mutating func detach(_ id: String) {
        groups = groups.compactMap { group in
            let rest = group.filter { $0 != id }
            return rest.count > 1 ? rest : nil
        }
        save()
    }

    mutating func separate(_ pile: Pile) {
        groups.removeAll { $0[0] == pile.front }
        save()
    }

    private func save() {
        if defaults.array(forKey: "manualStacksV1") as? [[String]] != groups {
            defaults.set(groups, forKey: "manualStacksV1")
        }
    }
}
