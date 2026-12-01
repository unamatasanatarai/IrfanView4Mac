import AppKit

/// Searchable list of commands with their shortcuts, and conflict-aware reassignment. No UI dependencies.
public final class ShortcutEditorModel {
    public enum AssignResult: Equatable {
        case assigned
        case conflict([String])
    }

    public let store: ShortcutStore
    public let catalog: [CommandDescriptor]
    public var query = ""

    public init(store: ShortcutStore = .shared, catalog: [CommandDescriptor] = CommandCatalog.all) {
        self.store = store
        self.catalog = catalog
    }

    public var rows: [CommandDescriptor] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return catalog }
        return catalog.filter { matches($0, q) }
    }

    func matches(_ command: CommandDescriptor, _ q: String) -> Bool {
        let haystack = [command.title, command.group.title, shortcutText(command)].joined(separator: " ").lowercased()
        return haystack.contains(q)
    }

    public func shortcutText(_ command: CommandDescriptor) -> String {
        store.shortcut(for: command)?.displayString ?? ""
    }

    /// Assigns unless another command already uses the shortcut; `force` takes it away from the others.
    @discardableResult
    public func assign(_ shortcut: KeyShortcut?, to command: CommandDescriptor, force: Bool = false) -> AssignResult {
        let others = shortcut.map { store.commands(using: $0, in: catalog, except: command.id) } ?? []
        guard others.isEmpty || force else { return .conflict(others.map(\.id)) }
        others.forEach { store.set(nil, for: $0) }
        store.set(shortcut, for: command)
        return .assigned
    }

    /// Other commands bound to the same shortcut as `command`. Normally none: assigning takes the shortcut away
    /// from its old owner, but an imported file or a reset to a default can still produce a clash.
    public func conflicts(for command: CommandDescriptor) -> [CommandDescriptor] {
        store.shortcut(for: command).map { store.commands(using: $0, in: catalog, except: command.id) } ?? []
    }
}

/// Table of commands; double-click a row (or press Record) and type the new shortcut.
public final class ShortcutEditorViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    public let model: ShortcutEditorModel
    let table = NSTableView()
    let search = TextInput.style(NSSearchField())
    var recordingRow: Int?
    var recordingCommand: CommandDescriptor?
    var monitor: Any?

    public init(model: ShortcutEditorModel = ShortcutEditorModel()) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    public override func loadView() {
        search.placeholderString = "Search commands or shortcuts"
        search.delegate = self
        configureTable()
        let scroll = TableKit.scroll(table)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 380).isActive = true
        let buttons = NSStackView(views: [
            button("Record", #selector(record(_:))), button("Clear", #selector(clearShortcut(_:))),
            button("Reset", #selector(resetShortcut(_:))), button("Reset All", #selector(resetAll(_:))),
            NSView(), button("Import…", #selector(importShortcuts(_:))), button("Export…", #selector(exportShortcuts(_:)))
        ])
        let stack = NSStackView(views: [search, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        [search, scroll, buttons].forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true }
        stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 600).isActive = true
        view = stack
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(shortcutsChanged), name: ShortcutStore.didChange, object: nil)
    }

    /// Imported or reset elsewhere (e.g. Settings › Import): show the new shortcuts.
    @objc func shortcutsChanged() {
        refresh()
    }

    func button(_ title: String, _ action: Selector) -> NSButton {
        NSButton(title: title, target: self, action: action)
    }

    func configureTable() {
        for (id, title, width) in [("group", "Menu", 140.0), ("command", "Command", 280.0), ("shortcut", "Shortcut", 120.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = CGFloat(width)
            table.addTableColumn(column)
        }
        TableKit.style(table)
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.target = self
        table.doubleAction = #selector(record(_:))
    }

    func refresh() {
        table.reloadData()
    }

    public func controlTextDidChange(_ obj: Notification) {
        model.query = search.stringValue
        refresh()
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { model.rows.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let column = tableColumn?.identifier.rawValue ?? ""
        let text = cellText(column: column, row: row)
        guard column == "shortcut", let warning = conflictIcon(for: model.rows[row]) else { return TableKit.label(text) }
        return TableKit.cell(NSStackView(views: [NSTextField(labelWithString: text), warning]))
    }

    /// A warning sign next to a shortcut that another command also uses; the tooltip names the other command.
    func conflictIcon(for command: CommandDescriptor) -> NSImageView? {
        let others = model.conflicts(for: command)
        guard !others.isEmpty else { return nil }
        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Conflict")!)
        icon.contentTintColor = .systemYellow
        icon.toolTip = "Also used by “\(others.map(\.title).joined(separator: "”, “"))”. Record a new shortcut for one of them."
        return icon
    }

    func cellText(column: String, row: Int) -> String {
        let command = model.rows[row]
        if column == "group" { return command.group.title }
        if column == "command" { return command.title + (model.store.isCustomized(command.id) ? "  •" : "") }
        return recordingRow == row ? "Type a shortcut… (Esc cancels)" : model.shortcutText(command)
    }

    var selectedCommand: CommandDescriptor? {
        let row = table.selectedRow
        return row >= 0 && row < model.rows.count ? model.rows[row] : nil
    }

    @objc func record(_ sender: Any?) {
        guard table.selectedRow >= 0 else { return }
        recordingRow = table.selectedRow
        recordingCommand = selectedCommand
        table.reloadData()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.recorded(event)
            return nil
        }
    }

    func recorded(_ event: NSEvent) {
        let command = recordingCommand
        stopRecording()
        guard event.keyCode != 53, let command = command, let shortcut = KeyShortcut.from(event: event) else { return refresh() }
        apply(shortcut, to: command)
    }

    func stopRecording() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        recordingRow = nil
        recordingCommand = nil
    }

    func apply(_ shortcut: KeyShortcut, to command: CommandDescriptor) {
        if case .conflict(let ids) = model.assign(shortcut, to: command), confirmReassign(shortcut, ids) {
            model.assign(shortcut, to: command, force: true)
        }
        refresh()
    }

    func confirmReassign(_ shortcut: KeyShortcut, _ ids: [String]) -> Bool {
        let names = ids.compactMap { CommandCatalog.descriptor(id: $0)?.title }.joined(separator: ", ")
        return Dialogs.confirm("\(shortcut.displayString) is already used by “\(names)”.",
                               info: "Assign it to this command instead? The other command will have no shortcut.", ok: "Reassign")
    }

    @objc func clearShortcut(_ sender: Any?) {
        _ = selectedCommand.map { model.assign(nil, to: $0) }
        refresh()
    }

    @objc func resetShortcut(_ sender: Any?) {
        selectedCommand.map { model.store.reset(id: $0.id) }
        refresh()
    }

    @objc func resetAll(_ sender: Any?) {
        guard Dialogs.confirm("Reset all keyboard shortcuts?", info: "Every command gets its default shortcut back.", ok: "Reset All") else { return }
        model.store.resetAll()
        refresh()
    }

    @objc func exportShortcuts(_ sender: Any?) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Shortcuts.json"
        guard panel.runModal() == .OK else { return }
        exportShortcuts(to: panel.url)
    }

    @objc func importShortcuts(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK else { return }
        importShortcuts(from: panel.url)
    }

    @discardableResult
    func exportShortcuts(to url: URL?) -> Bool {
        Dialogs.attempt(in: view.window) { try model.store.exportData().write(to: url.orThrow()) }
    }

    @discardableResult
    func importShortcuts(from url: URL?) -> Bool {
        defer { refresh() }
        return Dialogs.attempt(in: view.window) { try model.store.importData(Data(contentsOf: url.orThrow())) }
    }
}

public final class ShortcutEditorWindowController: NSWindowController {
    public init() {
        let window = NSWindow(contentViewController: ShortcutEditorViewController())
        window.title = "Keyboard Shortcuts"
        super.init(window: window)
    }

    required init?(coder: NSCoder) { nil }
}

/// Help > Supported Formats: what this Mac can read and write.
public enum SupportedFormatsPanel {
    public static func text() -> String {
        let read = ImageDecoder.readableTypes.map(ImageFormatNames.name(for:))
        let readList = Array(Set(read)).sorted().joined(separator: ", ")
        let writeList = OutputFormat.available.map(\.displayName).joined(separator: ", ")
        return "Open: \(readList)\n\nSave: \(writeList)"
    }

    public static func show() {
        let alert = NSAlert()
        alert.messageText = "Supported Formats"
        alert.informativeText = text()
        alert.runModal()
    }
}
