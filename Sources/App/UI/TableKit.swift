import AppKit

/// One look for every list in the app: rows span the full width under the column headers,
/// and each cell's content sits centred vertically in its row.
public enum TableKit {
    public static func style(_ table: NSTableView, rowHeight: CGFloat = 24) {
        // Plain: rows span the full width with no extra gap above group rows.
        table.style = .plain
        table.rowHeight = rowHeight
        table.intercellSpacing = NSSize(width: 8, height: 0)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    }

    /// The table in a scroll view whose columns always fit the visible width (nothing is pushed out of view).
    public static func scroll(_ table: NSTableView, frame: NSRect = .zero) -> NSScrollView {
        let scroll = NSScrollView(frame: frame)
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let clip = scroll.contentView
        clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: clip, queue: .main) { [weak table, weak clip] _ in
            guard let table = table, let clip = clip else { return }
            fitColumns(table, to: clip.bounds.width)
        }
        return scroll
    }

    /// Shares `width` among the resizable columns in their current proportions (never below a column's minimum).
    static func fitColumns(_ table: NSTableView, to width: CGFloat) {
        let flexible = table.tableColumns.filter { !$0.resizingMask.isEmpty }
        let fixed = table.tableColumns.filter { $0.resizingMask.isEmpty }.reduce(0) { $0 + $1.width }
        let spacing = table.intercellSpacing.width * CGFloat(table.tableColumns.count)
        let current = flexible.reduce(0) { $0 + $1.width }
        let available = width - fixed - spacing
        guard current > 0, available > 0 else { return }
        flexible.forEach { $0.width = max($0.minWidth, $0.width * available / current) }
    }

    /// A single-line label cell.
    public static func label(_ text: String, truncation: NSLineBreakMode = .byTruncatingTail, tooltip: String? = nil) -> NSTableCellView {
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = truncation
        field.toolTip = tooltip
        let cell = cell(field)
        cell.textField = field
        return cell
    }

    /// Wraps any view (a label, a label with an icon…) so it fills the cell's width, centred vertically.
    public static func cell(_ content: NSView) -> NSTableCellView {
        let cell = NSTableCellView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            content.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
            content.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}
