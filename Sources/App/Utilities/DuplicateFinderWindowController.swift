import AppKit

/// File > Find Duplicates: search a folder, review groups side by side, mark files and move them to the Trash.
public final class DuplicateFinderWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    public enum Mode: Int {
        case exact, similar
    }

    let prefs: Preferences
    public internal(set) var folder: URL?
    public internal(set) var recursive = true
    public internal(set) var mode: Mode = .exact
    public internal(set) var threshold = 6
    public private(set) var results = DuplicateResults(groups: [])
    public private(set) var isSearching = false
    var cancelFlag = false
    var rows: [DuplicateResults.Row] = []
    let table = NSTableView()
    let preview = NSImageView()
    let folderLabel = NSTextField(labelWithString: "No folder chosen")
    let statusLabel = NSTextField(labelWithString: "")
    lazy var fileActions: FileActions = {
        let actions = FileActions(prefs: prefs, window: window)
        actions.onChange = { [weak self] in self?.filesChanged() }
        return actions
    }()
    public var onOpen: (([URL]) -> Void)?

    public init(prefs: Preferences = .shared) {
        self.prefs = prefs
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 640), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Find Duplicates"
        window.minSize = NSSize(width: 900, height: 500)
        super.init(window: window)
        window.contentView = makeContent()
        window.setContentSize(NSSize(width: 1000, height: 640))
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func makeContent() -> NSView {
        configureTable()
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        preview.imageScaling = .scaleProportionallyUpOrDown
        folderLabel.lineBreakMode = .byTruncatingHead
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let split = NSSplitView()
        split.isVertical = true
        split.addArrangedSubview(scroll)
        split.addArrangedSubview(preview)
        let top = Controls.row([
            Controls.button("Choose Folder…") { [weak self] in self?.chooseFolder() }, folderLabel,
            Controls.checkbox("Include subfolders", on: true) { [weak self] in self?.recursive = $0 },
            Controls.popup(["Exact duplicates", "Visually similar"]) { [weak self] in self?.mode = Mode(rawValue: $0) ?? .exact },
            NSTextField(labelWithString: "Tolerance:"), Controls.slider(min: 0, max: 16, value: 6) { [weak self] in self?.threshold = Int($0) },
            Controls.button("Find") { [weak self] in self?.findOrStop() }
        ])
        let bottom = Controls.row([
            Controls.button("Mark All but Best") { [weak self] in self?.markAllButBest() },
            Controls.button("Clear Marks") { [weak self] in self?.clearMarks() },
            Controls.button("Move Marked to Trash") { [weak self] in self?.trashMarked() },
            Controls.button("Reveal in Finder") { [weak self] in self?.revealSelected() },
            Controls.button("Open") { [weak self] in self?.openSelected() }, statusLabel
        ])
        return DuplicateRootView(top: top, center: split, bottom: bottom)
    }

    func configureTable() {
        for (id, title, width) in [("mark", "Remove", 60.0), ("name", "File", 260.0), ("info", "Size", 200.0), ("folder", "Folder", 220.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = CGFloat(width)
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.target = self
        table.doubleAction = #selector(doubleClicked)
    }

    // MARK: Searching

    func chooseFolder() {
        OpenPanels.chooseFolder(prompt: "Search") { [weak self] url in self?.setFolder(url) }
    }

    public func setFolder(_ url: URL) {
        folder = url
        folderLabel.stringValue = url.path
    }

    func findOrStop() {
        isSearching ? (cancelFlag = true) : find()
    }

    /// Runs the search off the main thread; `completion` runs on the main thread afterwards.
    public func find(completion: (() -> Void)? = nil) {
        guard let folder = folder else { return }
        isSearching = true
        cancelFlag = false
        statusLabel.stringValue = "Searching…"
        let (mode, threshold, recursive) = (self.mode, self.threshold, self.recursive)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let entries = FolderScanner.entries(in: folder, recursive: recursive, filter: ImageDecoder.isReadableExtension)
            let groups = DuplicateFinderWindowController.search(entries, mode: mode, threshold: threshold) { self?.cancelFlag ?? true }
            DispatchQueue.main.async {
                self?.show(DuplicateResults(groups: groups))
                completion?()
            }
        }
    }

    static func search(_ entries: [FileEntry], mode: Mode, threshold: Int, cancelled: @escaping () -> Bool) -> [DuplicateGroup] {
        mode == .exact ? DuplicateFinder.exact(entries, cancelled: cancelled) : DuplicateFinder.similar(entries, threshold: threshold, cancelled: cancelled)
    }

    public func show(_ newResults: DuplicateResults) {
        isSearching = false
        results = newResults
        reload()
    }

    func reload() {
        rows = results.rows
        table.reloadData()
        statusLabel.stringValue = results.summary
    }

    // MARK: Marking and actions

    func markAllButBest() {
        results.markAllButBest()
        reload()
    }

    func clearMarks() {
        results.clearMarks()
        reload()
    }

    /// Moves marked files to the Trash (with confirmation and Undo); never deletes automatically.
    func trashMarked() {
        let urls = rows.compactMap { row -> URL? in
            guard case .file(let entry, _) = row, results.isMarked(entry.url) else { return nil }
            return entry.url
        }
        fileActions.trash(urls)
    }

    func filesChanged() {
        results.removeMissing()
        reload()
    }

    var selectedURLs: [URL] {
        table.selectedRowIndexes.compactMap { row(at: $0) }
    }

    func row(at index: Int) -> URL? {
        guard index >= 0, index < rows.count, case .file(let entry, _) = rows[index] else { return nil }
        return entry.url
    }

    func revealSelected() { FileOperations.reveal(selectedURLs) }
    func openSelected() { selectedURLs.isEmpty ? () : onOpen?(selectedURLs) }
    @objc func doubleClicked() { openSelected() }

    @objc func toggleMark(_ sender: NSButton) {
        row(at: sender.tag).map { results.toggle($0) }
        reload()
    }

    // MARK: Table

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .group = rows[row] { return true }
        return false
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard case .file(let entry, _) = rows[row] else { return NSTextField(labelWithString: groupTitle(row)) }
        return tableColumn?.identifier.rawValue == "mark" ? markBox(entry, row: row) : NSTextField(labelWithString: cellText(entry, column: tableColumn?.identifier.rawValue))
    }

    func groupTitle(_ row: Int) -> String {
        guard case .group(let index, let group) = rows[row] else { return "" }
        return "Group \(index + 1) — \(group.files.count) files (\(group.kind == .exact ? "identical" : "similar"))"
    }

    func markBox(_ entry: FileEntry, row: Int) -> NSButton {
        let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleMark(_:)))
        box.state = results.isMarked(entry.url) ? .on : .off
        box.tag = row
        return box
    }

    func cellText(_ entry: FileEntry, column: String?) -> String {
        guard column == "info" else { return column == "folder" ? entry.url.deletingLastPathComponent().path : entry.url.lastPathComponent }
        let info = try? ImageDecoder.info(for: entry.url)
        return "\(info?.pixelWidth ?? 0) x \(info?.pixelHeight ?? 0)  ·  \(StatusFormatter.bytes(entry.size))"
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        preview.image = row(at: table.selectedRow).flatMap { NSImage(contentsOf: $0) }
    }
}

/// Top controls, results with preview, bottom actions (frame layout).
final class DuplicateRootView: NSView {
    let top: NSView
    let center: NSView
    let bottom: NSView

    init(top: NSView, center: NSView, bottom: NSView) {
        self.top = top
        self.center = center
        self.bottom = bottom
        super.init(frame: NSRect(x: 0, y: 0, width: 1000, height: 640))
        [top, center, bottom].forEach { view in
            view.translatesAutoresizingMaskIntoConstraints = true
            view.frame = NSRect(x: 0, y: 0, width: 1000, height: 40)
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        top.frame = NSRect(x: 12, y: h - 44, width: max(0, w - 24), height: 36)
        bottom.frame = NSRect(x: 12, y: 8, width: max(0, w - 24), height: 32)
        center.frame = NSRect(x: 0, y: 48, width: w, height: max(0, h - 96))
    }
}
