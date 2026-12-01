import AppKit

/// Rows of the metadata table: section headers followed by their entries, filtered by scope and search text.
public struct MetadataTableModel {
    public enum Scope: Int {
        case all, information, metadata
    }

    public enum Row: Equatable {
        case header(MetadataSection)
        case entry(MetadataEntry)
    }

    public var entries: [MetadataEntry] = []
    public var scope: Scope = .all
    public var query = ""

    public init(entries: [MetadataEntry] = [], scope: Scope = .all, query: String = "") {
        self.entries = entries
        self.scope = scope
        self.query = query
    }

    func inScope(_ entry: MetadataEntry) -> Bool {
        let isGeneral = entry.section == .general
        return scope == .all || (scope == .information) == isGeneral
    }

    func matches(_ entry: MetadataEntry) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || entry.line.localizedCaseInsensitiveContains(q)
    }

    public var rows: [Row] {
        let visible = entries.filter { inScope($0) && matches($0) }
        var result: [Row] = []
        for section in MetadataSection.allCases {
            let items = visible.filter { $0.section == section }
            if !items.isEmpty { result += [.header(section)] + items.map(Row.entry) }
        }
        return result
    }

    /// Text copied to the clipboard: "Key: Value" lines, with section titles as headings.
    public static func text(_ rows: [Row]) -> String {
        rows.map { row in
            switch row {
            case .header(let section): return "[\(section.rawValue)]"
            case .entry(let entry): return entry.line
            }
        }.joined(separator: "\n")
    }
}

/// Image Information / EXIF window. Modeless: it follows whichever viewer shows an image.
public final class MetadataPanelController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    public static let shared = MetadataPanelController()

    public private(set) var model = MetadataTableModel()
    var rows: [MetadataTableModel.Row] = []
    let table = NSTableView()
    let search = NSSearchField()
    let scopeControl = NSSegmentedControl(labels: ["All", "Information", "EXIF / IPTC / XMP"], trackingMode: .selectOne, target: nil, action: nil)
    public private(set) var currentURL: URL?

    public init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.titled, .closable, .resizable, .utilityWindow],
                            backing: .buffered, defer: true)
        panel.title = "Image Information"
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        super.init(window: panel)
        panel.contentView = makeContent()
        panel.setFrameAutosaveName("MetadataPanel")
        NotificationCenter.default.addObserver(self, selector: #selector(imageChanged(_:)), name: ViewerWindowController.imageDidChange, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    func makeContent() -> NSView {
        scopeControl.target = self
        scopeControl.action = #selector(scopeChanged(_:))
        scopeControl.selectedSegment = 0
        search.placeholderString = "Filter"
        search.delegate = self
        configureTable()
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        let buttons = NSStackView(views: [NSButton(title: "Copy", target: self, action: #selector(copy(_:))),
                                          NSButton(title: "Copy All", target: self, action: #selector(copyAll(_:)))])
        let stack = NSStackView(views: [scopeControl, search, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        [search, scroll].forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true }
        return stack
    }

    func configureTable() {
        for (id, title, width) in [("key", "Tag", 180.0), ("value", "Value", 300.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = CGFloat(width)
            table.addTableColumn(column)
        }
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
    }

    // MARK: Showing

    public func show(info: ImageInfo?, scope: MetadataTableModel.Scope) {
        model.scope = scope
        scopeControl.selectedSegment = scope.rawValue
        update(info: info)
        showWindow(nil)
    }

    public func update(info: ImageInfo?) {
        currentURL = info?.url
        model.entries = info.map { MetadataReader.entries(for: $0, xmp: MetadataReader.xmp(at: $0.url)) } ?? []
        window?.title = info.map { "Image Information – \($0.url.lastPathComponent)" } ?? "Image Information"
        reload()
    }

    @objc func imageChanged(_ note: Notification) {
        guard window?.isVisible == true, let viewer = note.object as? ViewerWindowController else { return }
        update(info: viewer.imageDocument?.info)
    }

    @objc func scopeChanged(_ sender: NSSegmentedControl) {
        model.scope = MetadataTableModel.Scope(rawValue: sender.selectedSegment) ?? .all
        reload()
    }

    public func controlTextDidChange(_ obj: Notification) {
        model.query = search.stringValue
        reload()
    }

    func reload() {
        rows = model.rows
        table.reloadData()
    }

    // MARK: Copy

    @objc func copy(_ sender: Any?) {
        let selected = table.selectedRowIndexes.map { rows[$0] }
        Clipboard.setString(MetadataTableModel.text(selected.isEmpty ? rows : selected))
    }

    @objc func copyAll(_ sender: Any?) {
        Clipboard.setString(MetadataTableModel.text(rows))
    }

    // MARK: Table

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: cellText(row: row, column: tableColumn?.identifier.rawValue))
        label.isSelectable = true
        label.lineBreakMode = .byTruncatingMiddle
        return label
    }

    func cellText(row: Int, column: String?) -> String {
        switch rows[row] {
        case .header(let section): return section.rawValue
        case .entry(let entry): return column == "value" ? entry.value : entry.key
        }
    }
}

public enum Clipboard {
    public static func setString(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
