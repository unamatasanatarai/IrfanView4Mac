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
    let table = DuplicateTableView()
    let preview = NSImageView()
    let previewPlaceholder = NSTextField(labelWithString: "Select a file to preview it")
    let previewCaption = NSTextField(labelWithString: "")
    let folderLabel = NSTextField(labelWithString: "No folder chosen")
    let statusLabel = NSTextField(labelWithString: "")
    lazy var findButton = Controls.button("Find") { [weak self] in self?.findOrStop() }
    lazy var toleranceLabel = NSTextField(labelWithString: "Tolerance:")
    lazy var toleranceSlider = Controls.slider(min: 0, max: 16, value: 6) { [weak self] in self?.threshold = Int($0) }
    lazy var markButton = Controls.button("Mark All but Best") { [weak self] in self?.markAllButBest() }
    lazy var clearButton = Controls.button("Clear Marks") { [weak self] in self?.clearMarks() }
    lazy var trashButton = Controls.button("Move Marked to Trash") { [weak self] in self?.trashMarked() }
    lazy var revealButton = Controls.button("Reveal in Finder") { [weak self] in self?.revealSelected() }
    lazy var openButton = Controls.button("Open") { [weak self] in self?.openSelected() }
    var infoCache: [URL: String] = [:]
    lazy var fileActions: FileActions = {
        let actions = FileActions(prefs: prefs, window: window)
        actions.onChange = { [weak self] in self?.filesChanged() }
        return actions
    }()
    public var onOpen: (([URL]) -> Void)?

    public init(prefs: Preferences = .shared) {
        self.prefs = prefs
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 660), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Find Duplicates"
        window.minSize = NSSize(width: 720, height: 460)
        super.init(window: window)
        window.contentView = makeContent()
        window.setContentSize(NSSize(width: 1000, height: 660))
        window.center()
        updateControls()
    }

    required init?(coder: NSCoder) { nil }

    func makeContent() -> NSView {
        configureTable()
        let scroll = TableKit.scroll(table)
        folderLabel.lineBreakMode = .byTruncatingHead
        folderLabel.textColor = .secondaryLabelColor
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        folderLabel.setContentHuggingPriority(.init(1), for: .horizontal)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.setContentHuggingPriority(.init(1), for: .horizontal)
        let split = DuplicateSplitView(list: scroll, preview: makePreviewPane())
        toleranceSlider.toolTip = "How different two images may be and still count as similar (0 = nearly identical)"
        // Where to look, then how to compare (with the result next to Find), then what to do with the marked files.
        let source = Controls.row([
            Controls.button("Choose Folder…") { [weak self] in self?.chooseFolder() }, folderLabel,
            Controls.checkbox("Include subfolders", on: true) { [weak self] in self?.recursive = $0 }
        ])
        let compare = Controls.row([
            Controls.popup(["Exact duplicates", "Visually similar"]) { [weak self] in self?.setMode(Mode(rawValue: $0) ?? .exact) },
            toleranceLabel, toleranceSlider, statusLabel, findButton
        ])
        statusLabel.alignment = .right
        let actions = Controls.row([markButton, clearButton, BatchColumn.spacer(), revealButton, openButton, trashButton])
        return DuplicateRootView(rows: [source, compare], center: split, bottom: actions)
    }

    /// The selected image, with its name and size underneath.
    func makePreviewPane() -> NSView {
        preview.imageScaling = .scaleProportionallyDown
        previewPlaceholder.textColor = .tertiaryLabelColor
        previewPlaceholder.alignment = .center
        previewCaption.textColor = .secondaryLabelColor
        previewCaption.alignment = .center
        previewCaption.lineBreakMode = .byTruncatingMiddle
        previewCaption.maximumNumberOfLines = 2
        previewCaption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let pane = NSView()
        [preview, previewPlaceholder, previewCaption].forEach { view in
            view.translatesAutoresizingMaskIntoConstraints = false
            pane.addSubview(view)
        }
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 12),
            preview.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -12),
            preview.topAnchor.constraint(equalTo: pane.topAnchor, constant: 12),
            previewCaption.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 8),
            previewCaption.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 12),
            previewCaption.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -12),
            previewCaption.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -10),
            previewPlaceholder.centerXAnchor.constraint(equalTo: pane.centerXAnchor),
            previewPlaceholder.centerYAnchor.constraint(equalTo: pane.centerYAnchor)
        ])
        return pane
    }

    func configureTable() {
        let specs: [(String, String, CGFloat, CGFloat)] = [("mark", "Remove", 56, 56), ("name", "File", 240, 120), ("info", "Dimensions · Size", 170, 130), ("folder", "Folder", 260, 120)]
        for (id, title, width, minWidth) in specs {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            column.minWidth = minWidth
            column.resizingMask = id == "mark" ? [] : [.autoresizingMask, .userResizingMask]
            table.addTableColumn(column)
        }
        TableKit.style(table)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.onSpace = { [weak self] in self?.toggleSelectedMarks() }
    }

    // MARK: Searching

    func chooseFolder() {
        OpenPanels.chooseFolder(prompt: "Search") { [weak self] url in self?.setFolder(url) }
    }

    public func setFolder(_ url: URL) {
        folder = url
        folderLabel.stringValue = url.path
        folderLabel.toolTip = url.path
        updateControls()
    }

    func setMode(_ newMode: Mode) {
        mode = newMode
        updateControls()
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
        updateControls()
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
        infoCache = [:]
        reload()
        tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification))
    }

    func reload() {
        rows = results.rows
        table.reloadData()
        updateControls()
    }

    /// Enables only the controls that make sense right now and keeps the status line current.
    func updateControls() {
        let hasGroups = !results.groups.isEmpty, hasSelection = !selectedURLs.isEmpty
        findButton.title = isSearching ? "Stop" : "Find"
        findButton.isEnabled = folder != nil
        toleranceSlider.isEnabled = mode == .similar
        toleranceLabel.textColor = mode == .similar ? .labelColor : .disabledControlTextColor
        markButton.isEnabled = hasGroups
        clearButton.isEnabled = !results.marked.isEmpty
        trashButton.isEnabled = !results.marked.isEmpty
        revealButton.isEnabled = hasSelection
        openButton.isEnabled = hasSelection
        statusLabel.stringValue = isSearching ? "Searching…" : statusText
    }

    var statusText: String {
        let bytes = results.groups.flatMap(\.files).filter { results.isMarked($0.url) }.reduce(Int64(0)) { $0 + $1.size }
        return results.marked.isEmpty ? results.summary : "\(results.summary) (\(StatusFormatter.bytes(bytes)) to free)"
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
        updateControls()
    }

    /// Space toggles the Remove mark of every selected file.
    func toggleSelectedMarks() {
        selectedURLs.forEach { results.toggle($0) }
        table.reloadData(forRowIndexes: table.selectedRowIndexes, columnIndexes: [0])
        updateControls()
    }

    // MARK: Table

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .group = rows[row] { return true }
        return false
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        !self.tableView(tableView, isGroupRow: row)
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        self.tableView(tableView, isGroupRow: row) ? 28 : tableView.rowHeight
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard case .file(let entry, _) = rows[row] else { return groupHeader(row) }
        let column = tableColumn?.identifier.rawValue
        return column == "mark" ? markBox(entry, row: row) : textCell(cellText(entry, column: column), column: column, tooltip: entry.url.path)
    }

    func groupHeader(_ row: Int) -> NSView {
        let cell = textCell(groupTitle(row), column: nil, tooltip: nil)
        cell.textField?.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        cell.textField?.textColor = .secondaryLabelColor
        return cell
    }

    func groupTitle(_ row: Int) -> String {
        guard case .group(let index, let group) = rows[row] else { return "" }
        return "Group \(index + 1) — \(group.files.count) files (\(group.kind == .exact ? "identical" : "similar"))"
    }

    func markBox(_ entry: FileEntry, row: Int) -> NSButton {
        let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleMark(_:)))
        box.imagePosition = .imageOnly
        box.state = results.isMarked(entry.url) ? .on : .off
        box.tag = row
        box.setAccessibilityLabel("Remove \(entry.url.lastPathComponent)")
        return box
    }

    /// Long folders keep their tail, long names keep both ends.
    func textCell(_ text: String, column: String?, tooltip: String?) -> NSTableCellView {
        TableKit.label(text, truncation: column == "folder" ? .byTruncatingHead : .byTruncatingMiddle, tooltip: tooltip)
    }

    func cellText(_ entry: FileEntry, column: String?) -> String {
        switch column {
        case "info": return info(entry)
        case "folder": return relativeFolder(entry.url)
        default: return entry.url.lastPathComponent
        }
    }

    /// Folder relative to the searched folder, so same-named copies are easy to tell apart.
    func relativeFolder(_ url: URL) -> String {
        let parent = url.deletingLastPathComponent().standardizedFileURL.path
        guard let root = folder?.standardizedFileURL.path, parent.hasPrefix(root) else { return parent }
        let rest = parent.dropFirst(root.count).drop { $0 == "/" }
        return rest.isEmpty ? "(search folder)" : String(rest)
    }

    func caption(at index: Int) -> String {
        guard index >= 0, index < rows.count, case .file(let entry, _) = rows[index] else { return "" }
        return "\(entry.url.lastPathComponent)\n\(info(entry))"
    }

    func info(_ entry: FileEntry) -> String {
        if let cached = infoCache[entry.url] { return cached }
        let info = try? ImageDecoder.info(for: entry.url)
        let text = "\(info?.pixelWidth ?? 0) x \(info?.pixelHeight ?? 0)  ·  \(StatusFormatter.bytes(entry.size))"
        infoCache[entry.url] = text
        return text
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        let index = table.selectedRow
        preview.image = row(at: index).flatMap { NSImage(contentsOf: $0) }
        previewPlaceholder.isHidden = preview.image != nil
        previewCaption.stringValue = caption(at: index)
        updateControls()
    }
}

/// Table that toggles marks with the Space bar.
final class DuplicateTableView: NSTableView {
    var onSpace: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        event.charactersIgnoringModifiers == " " ? onSpace?() : super.keyDown(with: event)
    }
}

/// Results list on the left, a narrower preview on the right; the list takes extra width when the window grows.
final class DuplicateSplitView: NSSplitView, NSSplitViewDelegate {
    var didSetInitialPosition = false

    init(list: NSView, preview: NSView) {
        super.init(frame: NSRect(x: 0, y: 0, width: 1100, height: 600))
        isVertical = true
        dividerStyle = .thin
        delegate = self
        addArrangedSubview(list)
        addArrangedSubview(preview)
        setHoldingPriority(.defaultLow, forSubviewAt: 0)
        setHoldingPriority(.defaultHigh, forSubviewAt: 1)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard !didSetInitialPosition, bounds.width > 0 else { return }
        didSetInitialPosition = true
        setPosition(bounds.width - min(300, bounds.width * 0.3), ofDividerAt: 0)
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        min(400, splitView.bounds.width - 160)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        splitView.bounds.width - 160
    }
}

/// Header rows, a separator, results with preview, and the action row; every row has the same side margins.
final class DuplicateRootView: NSView {
    init(rows: [NSView], center: NSView, bottom: NSView) {
        super.init(frame: NSRect(x: 0, y: 0, width: 1000, height: 660))
        let header = NSStackView(views: rows)
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 10
        let separator = NSBox()
        separator.boxType = .separator
        [header, separator, center, bottom].forEach { view in
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        rows.forEach { $0.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            separator.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            center.topAnchor.constraint(equalTo: separator.bottomAnchor),
            center.leadingAnchor.constraint(equalTo: leadingAnchor),
            center.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottom.topAnchor.constraint(equalTo: center.bottomAnchor, constant: 12),
            bottom.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            bottom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        ])
    }

    required init?(coder: NSCoder) { nil }
}
