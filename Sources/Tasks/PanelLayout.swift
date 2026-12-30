import CoreGraphics

/// Works out the height of each open section, and what a dragged divider does.
struct PanelLayout {
    static let order: [PanelSection] = [.explorer, .changes, .history]
    static func minimum(_ s: PanelSection) -> CGFloat { s == .changes ? 84 : 50 }

    /// `chosen` holds heights set by dragging; sections without one use `automatic`.
    /// Explorer takes the remaining space, or the next open section if Explorer is closed.
    static func heights(open: [PanelSection], chosen: [PanelSection: CGFloat], automatic: [PanelSection: CGFloat], available: CGFloat) -> [PanelSection: CGFloat] {
        guard let filler = [PanelSection.explorer, .history, .changes].first(where: open.contains) else { return [:] }
        var h: [PanelSection: CGFloat] = [:]
        for s in open where s != filler { h[s] = max(chosen[s] ?? automatic[s] ?? 0, minimum(s)) }
        var missing = minimum(filler) - (available - h.values.reduce(0, +))
        // In a short window, take space from the tallest sections first.
        for (s, height) in h.sorted(by: { $0.value > $1.value }) where missing > 0 {
            let give = min(missing, height - minimum(s)); h[s] = height - give; missing -= give
        }
        h[filler] = max(available - h.values.reduce(0, +), 0)
        return h
    }

    /// The open sections on each side of the divider above `section`, or nil if there is nothing to resize.
    static func neighbors(of section: PanelSection, open: [PanelSection]) -> (above: PanelSection, below: PanelSection)? {
        let i = order.firstIndex(of: section)!
        guard let above = order[..<i].last(where: open.contains), let below = order[i...].first(where: open.contains) else { return nil }
        return (above, below)
    }

    static func drag(_ start: [PanelSection: CGFloat], above: PanelSection, below: PanelSection, by distance: CGFloat) -> [PanelSection: CGFloat] {
        guard let a = start[above], let b = start[below] else { return start }
        let lowest = min(minimum(above) - a, 0), highest = max(b - minimum(below), 0)
        let d = min(max(distance, lowest), highest)
        var h = start; h[above] = a + d; h[below] = b - d
        return h
    }
}
