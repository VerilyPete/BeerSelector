import CoreGraphics

/// Whether the Beerfinder's QUEUED drawer is open, and the account it was last reconciled for.
struct QueuedDrawerState: Equatable {
    private(set) var open = false
    /// Outer nil until the first reconcile; a visitor or logged-out session is `.some(nil)`.
    private var identity: String??
    mutating func toggle() { open.toggle() }
    /// Closes the drawer when the queue is empty or the account changed. Returns true when the account changed.
    mutating func reconcile(totalQueued: Int, identity current: String?) -> Bool {
        let changed = identity.map { $0 != current } ?? false
        identity = .some(current)
        if changed || totalQueued == 0 { open = false }
        return changed
    }
}
/// Sizes and labels for the Beerfinder's QUEUED drawer.
enum QueuedDrawer {
    static func handleTitle(count: Int) -> String { "QUEUED · \(count)" }
    static func spokenLabel(count: Int) -> String { "Queued beers, \(count)" }
    static func spokenValue(open: Bool) -> String { open ? "Expanded" : "Collapsed" }
    /// Three beers in one column (a day's credited check-ins); two rows in a wider layout.
    static func rowsShown(columns: Int) -> Int { columns <= 1 ? 3 : 2 }
    /// The open drawer's height: its first rows at one shared height, and never more than 60% of the space it shares with the list (the cue strip under the cards is extra: counting it would leave a standard iPhone two cards). Short of space, it shows whole rows.
    static func bodyHeight(rowHeight: CGFloat, count: Int, columns: Int, spacing: CGFloat, available: CGFloat) -> CGFloat {
        guard rowHeight > 0, count > 0 else { return 0 }
        let columns = max(columns,1)
        let rows = min((count + columns - 1) / columns,rowsShown(columns:columns))
        let full = CGFloat(rows) * rowHeight + CGFloat(rows - 1) * spacing
        let limit = max(available,0) * 0.6
        guard full > limit else { return full }
        // Under the limit, whole rows only, so no card is cut in half; if not even one fits, the limit itself.
        let fitting = Int((limit + spacing) / (rowHeight + spacing))
        return fitting >= 1 ? CGFloat(fitting) * rowHeight + CGFloat(fitting - 1) * spacing : limit
    }
    /// Whether cards continue below the drawer's bottom edge.
    static func showsMore(gridBottom: CGFloat, viewportHeight: CGFloat) -> Bool { gridBottom > viewportHeight + 1 }
    /// The opened card, or nil once its beer has left its section.
    static func expansion<Key: Hashable>(_ key: Key?, stillIn keys: Set<Key>) -> Key? { key.flatMap { keys.contains($0) ? $0 : nil } }
}
