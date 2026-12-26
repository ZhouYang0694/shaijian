import Foundation

/// Point coordinates are transient. Only normalized clip positions are stored.
struct RopeTrack {
    let width: CGFloat
    let start: CGFloat
    let end: CGFloat
    let gap: CGFloat

    init(width: CGFloat, count: Int, paged: Bool) {
        self.width = max(0, width)
        let half = Layout.cardWidth / 2
        let left: CGFloat = (paged && width >= 540) ? 132 : 72
        let right: CGFloat = width >= 540 ? 112 : 66
        start = min(self.width / 2, half + left)
        end = max(self.width / 2, self.width - half - right)
        gap = min(Layout.cardWidth + 14, (end - start) / CGFloat(max(1, count - 1)))
    }

    func clamp(_ x: CGFloat) -> CGFloat { min(end, max(start, x)) }

    /// Preserve existing clips first. A new memo goes to the closest empty space.
    /// On a smaller screen, shift only the clips necessary to avoid overlap.
    func layout(ids: [String], saved: [String: Double]) -> [String: CGFloat] {
        var xs = [String: CGFloat]()
        let fixed = ids.filter { saved[$0]?.isFinite == true }.sorted { saved[$0]! < saved[$1]! }
        var next = start
        for (i,id) in fixed.enumerated() {
            let target = clamp(CGFloat(saved[id]!) * width)
            xs[id] = min(end - CGFloat(fixed.count - i - 1) * gap, max(next, target))
            next = xs[id]! + gap
        }
        for (index,id) in ids.enumerated() where xs[id] == nil {
            let target = clamp(Layout.x(index: index, count: ids.count, width: width))
            let candidates = [target, start, end] + xs.values.flatMap { [$0 - gap, $0 + gap] }
            let free = candidates.filter { p in
                p >= start && p <= end && xs.values.allSatisfy { abs(p - $0) >= gap - 0.001 }
            }.min { a,b in
                let da = abs(a - target), db = abs(b - target)
                return da == db ? a > b : da < db
            }
            if let free { xs[id] = free }
            else { xs = placing(id, at: target, among: xs) }
        }
        return xs
    }

    /// Evaluate every insertion gap (just one visible page), keeping the grabbed
    /// clip as close as possible to the pointer, then minimizing neighbour movement.
    /// Recompute from the positions at mouse-down so backing up undoes each push.
    func placing(_ id: String, at x: CGFloat, among initial: [String: CGFloat]) -> [String: CGFloat] {
        let others = initial.filter { $0.key != id }.sorted { $0.value < $1.value }
        var best = initial
        var distance = CGFloat.infinity
        var cost = CGFloat.infinity
        for split in 0...others.count {
            let lower = start + CGFloat(split) * gap
            let upper = end - CGFloat(others.count - split) * gap
            let anchor = min(upper, max(lower, x))
            let error = abs(anchor - x)
            guard error <= distance + 0.001 else { continue }
            var candidate = [id: anchor]
            var displacement: CGFloat = 0
            var edge = anchor
            for clip in others.prefix(split).reversed() {
                edge = min(clip.value, edge - gap)
                candidate[clip.key] = edge
                displacement += (edge - clip.value) * (edge - clip.value)
            }
            edge = anchor
            for clip in others.dropFirst(split) {
                edge = max(clip.value, edge + gap)
                candidate[clip.key] = edge
                displacement += (edge - clip.value) * (edge - clip.value)
            }
            if error < distance - 0.001 || displacement < cost {
                distance = error
                cost = displacement
                best = candidate
            }
        }
        return best
    }
}
