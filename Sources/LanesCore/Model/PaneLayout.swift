import CoreGraphics

/// Where each open conversation sits when several share the window: rows of panes with a gap
/// around and between them, each row and column a share of the whole that the person can change.
public struct PaneLayout: Equatable, Sendable {
    /// The shares, by what they divide: "rows of 2", "2 columns of 3"… so that every arrangement
    /// remembers its own.
    public typealias Shares = [String: [Double]]

    /// The bar between two rows, or between two panes of a row.
    public struct Divider: Equatable, Sendable, Identifiable {
        public var id: String { "\(key)-\(index)-\(row)" }
        /// The shares it changes, and which two: `index` and the one after it.
        public let key: String
        public let index: Int
        /// The row it's in; -1 for one between rows.
        public let row: Int
        /// True: between columns, dragged sideways.
        public let isVertical: Bool
        public let frame: CGRect
        /// How many it divides, and the room they share.
        let count: Int
        let total: CGFloat
    }

    public let rows: [Int]
    public let frames: [CGRect]
    public let dividers: [Divider]

    /// The least a pane shrinks to by dragging, and the width it takes to put one more in a row.
    public static let minWidth: CGFloat = 300
    public static let minHeight: CGFloat = 170

    /// `top` is the gap above the first row, when it isn't the same as the others.
    public init(count: Int, size: CGSize, gap: CGFloat = 8, top: CGFloat? = nil, shares: Shares = [:]) {
        let top = top ?? gap
        let rows = Self.rows(count: count, width: size.width, gap: gap)
        let down = max(0, size.height - top - CGFloat(rows.count) * gap)
        var frames: [CGRect] = [], dividers: [Divider] = []
        var y = top
        let rowKey = "rows of \(count) in \(rows.count)"
        let heights = Self.sizes(shares[rowKey], count: rows.count, total: down)
        for (row, columns) in rows.enumerated() {
            let key = "\(columns) columns of \(count)"
            let across = max(0, size.width - CGFloat(columns + 1) * gap)
            var x = gap
            for (column, width) in Self.sizes(shares[key], count: columns, total: across).enumerated() {
                frames.append(CGRect(x: x, y: y, width: width, height: heights[row]))
                x += width + gap
                if column < columns - 1 {
                    dividers.append(Divider(key: key, index: column, row: row, isVertical: true, frame: CGRect(x: x - gap, y: y, width: gap, height: heights[row]),
                                            count: columns, total: across))
                }
            }
            y += heights[row] + gap
            if row < rows.count - 1 {
                dividers.append(Divider(key: rowKey, index: row, row: -1, isVertical: false, frame: CGRect(x: gap, y: y - gap, width: size.width - 2 * gap, height: gap),
                                        count: rows.count, total: down))
            }
        }
        self.rows = rows
        self.frames = frames
        self.dividers = dividers
    }

    /// How many panes go in each row, from the first: side by side while there's room.
    public static func rows(count: Int, width: CGFloat, gap: CGFloat = 8) -> [Int] {
        guard count > 0 else { return [] }
        let wanted = count <= 3 ? count : count == 4 ? 2 : count <= 6 ? 3 : 4
        let fits = max(1, Int((width - gap) / (minWidth + gap)))
        let columns = min(wanted, fits)
        return stride(from: 0, to: count, by: columns).map { min(columns, count - $0) }
    }

    /// The shares after dragging a divider by `distance`. Only the two panes beside it change, and
    /// neither gets smaller than the least (or half the pair, when there isn't room for that).
    public func moving(_ divider: Divider, by distance: CGFloat, from shares: Shares) -> Shares {
        guard divider.total > 0 else { return shares }
        var sizes = Self.sizes(shares[divider.key], count: divider.count, total: divider.total)
        let pair = sizes[divider.index] + sizes[divider.index + 1]
        let least = min(divider.isVertical ? Self.minWidth * 0.8 : Self.minHeight, pair / 2)
        let first = min(pair - least, max(least, sizes[divider.index] + distance))
        sizes[divider.index] = first
        sizes[divider.index + 1] = pair - first
        var out = shares
        out[divider.key] = sizes.map { Double($0 / divider.total) }
        return out
    }

    /// Whole points that add up to the total, by share; even when the shares are missing or don't fit.
    private static func sizes(_ shares: [Double]?, count: Int, total: CGFloat) -> [CGFloat] {
        var parts = shares ?? []
        if parts.count != count || parts.contains(where: { !$0.isFinite || $0 <= 0 }) { parts = Array(repeating: 1, count: count) }
        let sum = parts.reduce(0, +)
        var out: [CGFloat] = [], used: CGFloat = 0, soFar = 0.0
        for part in parts {
            soFar += part
            let end = (total * CGFloat(soFar / sum)).rounded()
            out.append(end - used)
            used = end
        }
        return out
    }
}
