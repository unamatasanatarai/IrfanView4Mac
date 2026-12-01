import AppKit

/// File > Batch Conversion/Rename, laid out like IrfanView's dialog: settings on the left, input files on the right.
public final class BatchWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    public let controller: BatchController
    let prefs: Preferences
    let presets: PresetStore
    let table = NSTableView()
    let modeButtons: [NSButton]
    let formatPopup = NSPopUpButton()
    let stepsLabel = NSTextField(labelWithString: "")
    let patternField = TextInput.field()
    let outputField = TextInput.field()
    let presetPopup = NSPopUpButton()
    let progress = NSProgressIndicator()
    let progressLabel = NSTextField(labelWithString: "")
    let startButton = NSButton(title: "Start Batch", target: nil, action: nil)
    let pauseButton = NSButton(title: "Pause", target: nil, action: nil)
    var recursive = false
    var activeDialog: AnyObject?
    public internal(set) var lastReport = ""

    public init(prefs: Preferences = .shared, presets: PresetStore = .shared) {
        self.prefs = prefs
        self.presets = presets
        controller = BatchController()
        modeButtons = BatchMode.allCases.map { NSButton(radioButtonWithTitle: $0.title, target: nil, action: nil) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1140, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Batch Conversion / Rename"
        super.init(window: window)
        window.delegate = self
        window.minSize = NSSize(width: 1080, height: 620)
        window.contentView = makeContent()
        window.setContentSize(NSSize(width: 1140, height: 680))
        window.center()
        controller.onChange = { [weak self] in self?.planChanged() }
        syncControls()
    }

    required init?(coder: NSCoder) { nil }

    // MARK: Layout

    func makeContent() -> NSView {
        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(BatchColumn(views: settingsViews(), width: 480))
        split.addArrangedSubview(BatchColumn(views: inputViews(), width: 660))
        let root = BatchRootView(split: split, bottom: Controls.row(bottomViews()))
        return root
    }

    func settingsViews() -> [NSView] {
        modeButtons.enumerated().forEach { index, button in ActionTarget.attach(to: button) { [weak self] _ in self?.setMode(index) } }
        formatPopup.addItems(withTitles: OutputFormat.available.map(\.displayName))
        ActionTarget.attach(to: formatPopup) { [weak self] in self?.setFormat(($0 as? NSPopUpButton)?.indexOfSelectedItem ?? 0) }
        bindField(patternField) { [weak self] text in self?.controller.update { $0.pattern = text } }
        bindField(outputField) { [weak self] text in self?.controller.update { $0.outputFolder = text.isEmpty ? nil : text } }
        let help = NSTextField(wrappingLabelWithString: RenamePattern.help)
        help.font = .systemFont(ofSize: 10)
        help.textColor = .secondaryLabelColor
        return [
            BatchColumn.heading("Work as:")] + modeButtons + [
            BatchColumn.heading("Batch conversion settings"),
            Controls.row([NSTextField(labelWithString: "Output format:"), formatPopup, Controls.button("Options…") { [weak self] in self?.showFormatOptions() }]),
            Controls.row([Controls.checkbox("Use advanced options", on: false) { [weak self] on in self?.controller.update { $0.useSteps = on } },
                          Controls.button("Advanced…") { [weak self] in self?.showStepsEditor() }]),
            stepsLabel,
            BatchColumn.heading("Batch rename settings"),
            BatchColumn.fieldRow([NSTextField(labelWithString: "Name pattern:"), patternField, Controls.button("Options…") { [weak self] in self?.showRenameOptions() }]),
            help,
            BatchColumn.heading("Output directory for result files"),
            BatchColumn.fieldRow([outputField, Controls.button("Browse…") { [weak self] in self?.chooseOutput() }]),
            Controls.row([Controls.button("Use source folder") { [weak self] in self?.setOutput(nil) },
                          Controls.checkbox("Create subfolders like the source", on: false) { [weak self] on in self?.controller.update { $0.preserveStructure = on } }]),
            Controls.row([NSTextField(labelWithString: "If a file exists:"),
                          Controls.popup(ConflictPolicy.allCases.map(\.title)) { [weak self] i in self?.controller.update { $0.conflict = ConflictPolicy.allCases[i] } }])
        ]
    }

    func inputViews() -> [NSView] {
        configureTable()
        let scroll = TableKit.scroll(table)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 380).isActive = true
        return [
            BatchColumn.heading("Input files"), scroll,
            BatchColumn.fill(Controls.row([Controls.button("Add Files…") { [weak self] in self?.chooseInputs() },
                                           Controls.checkbox("Include subfolders", on: false) { [weak self] in self?.recursive = $0 }, BatchColumn.spacer(),
                                           Controls.button("Sort") { [weak self] in self?.controller.sortByName() },
                                           Controls.button("Remove") { [weak self] in self?.removeSelected() },
                                           Controls.button("Remove All") { [weak self] in self?.controller.removeAll() }]))
        ]
    }

    func bottomViews() -> [NSView] {
        progress.isIndeterminate = false
        progress.widthAnchor.constraint(equalToConstant: 220).isActive = true
        ActionTarget.attach(to: startButton) { [weak self] _ in self?.startOrStop() }
        ActionTarget.attach(to: pauseButton) { [weak self] _ in self?.togglePause() }
        startButton.keyEquivalent = "\r"
        reloadPresets()
        ActionTarget.attach(to: presetPopup) { [weak self] in self?.loadPreset(($0 as? NSPopUpButton)?.titleOfSelectedItem ?? "") }
        return [NSTextField(labelWithString: "Preset:"), presetPopup, Controls.button("Save Preset…") { [weak self] in self?.savePreset() },
                NSView(), progressLabel, progress, pauseButton, startButton]
    }

    func configureTable() {
        for (id, title, width) in [("name", "File", 230.0), ("new", "New name / result", 260.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = CGFloat(width)
            table.addTableColumn(column)
        }
        table.allowsMultipleSelection = true
        TableKit.style(table)
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([.fileURL])
    }

    func bindField(_ field: NSTextField, _ onChange: @escaping (String) -> Void) {
        field.cell?.sendsActionOnEndEditing = true
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        ActionTarget.attach(to: field) { onChange($0.stringValue) }
    }

    // MARK: State

    func syncControls() {
        let s = controller.settings
        modeButtons.enumerated().forEach { $1.state = $0 == s.mode.rawValue ? .on : .off }
        formatPopup.selectItem(at: OutputFormat.available.firstIndex(of: s.format) ?? 0)
        patternField.stringValue = s.pattern
        outputField.stringValue = s.outputFolder ?? ""
        outputField.placeholderString = "Same folder as each source file"
        planChanged()
    }

    func planChanged() {
        table.reloadData()
        let s = controller.settings
        stepsLabel.stringValue = s.steps.isEmpty ? "No advanced options." : s.steps.map(\.title).joined(separator: " → ")
        progressLabel.stringValue = "\(controller.inputs.count) file(s)"
        startButton.isEnabled = !controller.inputs.isEmpty || controller.isRunning
    }

    func setMode(_ index: Int) {
        controller.update { $0.mode = BatchMode.allCases[index] }
        syncControls()
    }

    func setFormat(_ index: Int) {
        controller.update { $0.format = OutputFormat.available[index] }
    }

    func setOutput(_ path: String?) {
        controller.update { $0.outputFolder = path }
        syncControls()
    }

    /// Adds files (e.g. the browser selection) to the input list.
    public func add(_ urls: [URL]) {
        controller.add(urls, recursive: recursive)
    }

    func removeSelected() {
        controller.remove(at: table.selectedRowIndexes)
    }

    // MARK: Table

    public func numberOfRows(in tableView: NSTableView) -> Int { controller.inputs.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        TableKit.label(cellText(row: row, column: tableColumn?.identifier.rawValue), truncation: .byTruncatingMiddle, tooltip: controller.inputs[row].path)
    }

    func cellText(row: Int, column: String?) -> String {
        guard column == "new" else { return controller.inputs[row].lastPathComponent }
        guard row < controller.plan.count else { return "" }
        let item = controller.plan[row]
        return item.destination.lastPathComponent + (item.note.map { "  (\($0))" } ?? "")
    }

    public func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        .copy
    }

    public func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        add(urls)
        return !urls.isEmpty
    }
}

/// A column of controls stacked from the top.
final class BatchColumn: NSView {
    let stack: NSStackView

    init(views: [NSView], width: CGFloat = 500) {
        stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 560))
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor), stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor)
        ])
        views.filter { $0 is NSScrollView || $0.identifier == BatchColumn.fillID }.forEach {
            $0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
    }

    required init?(coder: NSCoder) { nil }

    static let fillID = NSUserInterfaceItemIdentifier("batch.fill")
    static let buttonWidth: CGFloat = 100

    /// A row that spans the column's full width, so rows line up on both edges.
    static func fill(_ row: NSView) -> NSView {
        row.identifier = fillID
        return row
    }

    /// Label, a text field that takes the free width, and a trailing button of the shared width.
    static func fieldRow(_ views: [NSView]) -> NSView {
        views.compactMap { $0 as? NSTextField }.filter(\.isEditable).forEach { $0.setContentHuggingPriority(.defaultLow, for: .horizontal) }
        (views.last as? NSButton)?.widthAnchor.constraint(equalToConstant: buttonWidth).isActive = true
        return fill(Controls.row(views))
    }

    static func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        return view
    }

    static func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .boldSystemFont(ofSize: 12)
        return label
    }
}

/// Split view above a bottom button bar, laid out by frame.
final class BatchRootView: NSView {
    let split: NSView
    let bottom: NSView

    init(split: NSView, bottom: NSView) {
        self.split = split
        self.bottom = bottom
        super.init(frame: NSRect(x: 0, y: 0, width: 1140, height: 680))
        bottom.translatesAutoresizingMaskIntoConstraints = true
        bottom.frame = NSRect(x: 16, y: 10, width: 1108, height: 32)
        addSubview(split)
        addSubview(bottom)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        bottom.frame = NSRect(x: 16, y: 10, width: max(0, bounds.width - 32), height: 32)
        split.frame = NSRect(x: 0, y: 50, width: bounds.width, height: max(0, bounds.height - 50))
    }
}
