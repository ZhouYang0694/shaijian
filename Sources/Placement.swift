import Foundation

/// Positions are normalized to the full rope. Only the visible portion scrolls.
struct RopeTrack {
    // A 28 pt clip target plus room to grab the exposed edge of the paper.
    static let minimumGap: CGFloat = 40
    let width: CGFloat
    let start: CGFloat
    let end: CGFloat
    let overflow: CGFloat
    let step: CGFloat
    let cardWidth: CGFloat

    init(width panel: CGFloat, count: Int, cardWidth: CGFloat) {
        self.cardWidth = cardWidth
        let half = cardWidth / 2
        start = min(panel / 2, half + 72)
        let last = max(panel / 2, panel - half - (panel >= 540 ? 112 : 66))
        let intervals = CGFloat(max(0, count - 1))
        overflow = max(0, intervals * Self.minimumGap - (last - start))
        width = panel + overflow
        end = last + overflow
        step = min(cardWidth + 24, (end - start) / max(1, intervals))
    }

    func clamp(_ x: CGFloat) -> CGFloat { min(end, max(start, x)) }

    /// First consume whitespace, then let paper overlap. Explicitly placed
    /// neighbors may already be closer together and keep their chosen spacing.
    func layout(ids: [String], saved: [String: Double]) -> [String: CGFloat] {
        let span = CGFloat(max(0, ids.count - 1)) * step
        let first = max(start, min(width / 2 - span / 2, end - span))
        let regular = ids.enumerated().map { (id: $0.element, x: first + CGFloat($0.offset) * step) }
        var fixed: [(id: String, x: CGFloat)] = []
        var fresh: [(id: String, x: CGFloat)] = []
        for item in regular {
            if let fraction = saved[item.id], fraction.isFinite {
                fixed.append((item.id, clamp(CGFloat(fraction) * width)))
            } else { fresh.append(item) }
        }
        if fixed.isEmpty { return Dictionary(uniqueKeysWithValues: regular) }
        fixed.sort { $0.x < $1.x }
        // Look for a free space before moving any pins when adding one note.
        if fresh.count == 1, let item = fresh.first {
            for spacing in [step, min(step, cardWidth)] {
                var nearest: CGFloat?
                for index in 0...fixed.count {
                    let lo = index == 0 ? start : fixed[index - 1].x + spacing
                    let hi = index == fixed.count ? end : fixed[index].x - spacing
                    guard lo <= hi else { continue }
                    let x = min(hi, max(lo, item.x))
                    if nearest == nil || abs(x - item.x) < abs(nearest! - item.x) { nearest = x }
                }
                if let nearest {
                    fixed.append((item.id, nearest))
                    fresh.removeAll()
                    break
                }
            }
        }
        // Keep deliberate overlaps. For every new neighbor reserve its fair
        // share of the rope. Sweep both ways so a crowded edge can use vacant
        // space at the opposite end before compressing the paper.
        let pins = (fixed + fresh).sorted { $0.x < $1.x }
        let gaps = zip(pins, pins.dropFirst()).map { left, right -> CGFloat in
            if fresh.isEmpty || (saved[left.id] != nil && saved[right.id] != nil) {
                return max(Self.minimumGap, min(step, right.x - left.x))
            }
            return step
        }
        var xs: [String: CGFloat] = [:]
        var lower = start
        for (i, pin) in pins.enumerated() {
            let x = max(lower, pin.x)
            xs[pin.id] = x
            if i < gaps.count { lower = x + gaps[i] }
        }
        var upper = end
        for i in pins.indices.reversed() {
            let id = pins[i].id
            let x = min(upper, xs[id]!)
            xs[id] = x
            if i > 0 { upper = x - gaps[i - 1] }
        }
        return xs
    }

    /// During dragging only the held card moves. On release, find a slot
    /// close to the pointer and keep other clips fixed wherever possible.
    func placing(_ id: String, at x: CGFloat, among initial: [String: CGFloat]) -> [String: CGFloat] {
        let others = initial.filter { $0.key != id }.sorted { $0.value < $1.value }
        let gap = Self.minimumGap
        var split = 0
        var anchor = start
        var best = CGFloat.infinity
        for i in 0...others.count {
            let lower = start + CGFloat(i) * gap
            let upper = end - CGFloat(others.count - i) * gap
            let target = min(upper, max(lower, x))
            let left = i > 0 ? others[i - 1].value + gap : start
            let right = i < others.count ? others[i].value - gap : end
            let cost = abs(target - x) + max(0, left - target) + max(0, target - right)
            if cost < best {
                best = cost
                split = i
                anchor = left <= right ? min(right, max(left, target)) : target
            }
        }
        var xs = [id: anchor]
        var edge = anchor
        for pin in others.prefix(split).reversed() {
            edge = min(pin.value, edge - gap)
            xs[pin.key] = edge
        }
        edge = anchor
        for pin in others.dropFirst(split) {
            edge = max(pin.value, edge + gap)
            xs[pin.key] = edge
        }
        return xs
    }
}
