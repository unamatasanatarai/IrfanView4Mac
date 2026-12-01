import AppKit

/// One row of a preference pane: a control bound to a preference key, a section heading, or a short note.
public struct PrefRow {
    public enum Kind {
        case control, section, note
    }

    let label: String
    let showsLabel: Bool
    let kind: Kind
    /// The preference this row edits (used by "Restore Defaults" and settings export).
    let keyName: String?
    /// That preference's default value, which also tells its type (Bool, Int, Double or String).
    let defaultValue: Any?
    let make: (PreferenceFormBuilder) -> NSView
    /// When set, the row is enabled only while this returns true (e.g. a colour that only applies when a switch is off).
    var enabledWhen: ((Preferences) -> Bool)?

    init(label: String, showsLabel: Bool, kind: Kind = .control, keyName: String? = nil, defaultValue: Any? = nil,
         make: @escaping (PreferenceFormBuilder) -> NSView) {
        self.label = label
        self.showsLabel = showsLabel
        self.kind = kind
        self.keyName = keyName
        self.defaultValue = defaultValue
        self.make = make
    }

    public static func toggle(_ title: String, _ key: PrefKey<Bool>) -> PrefRow {
        PrefRow(label: title, showsLabel: false, keyName: key.name, defaultValue: key.defaultValue) { $0.toggle(title, key) }
    }

    public static func choice(_ label: String, _ key: PrefKey<String>, _ options: [(value: String, title: String)]) -> PrefRow {
        PrefRow(label: label, showsLabel: true, keyName: key.name, defaultValue: key.defaultValue) { $0.popup(key, options) }
    }

    /// A number field followed by its unit ("seconds").
    public static func number(_ label: String, _ key: PrefKey<Double>, _ range: ClosedRange<Double>, unit: String) -> PrefRow {
        PrefRow(label: label, showsLabel: true, keyName: key.name, defaultValue: key.defaultValue) { $0.numberField(key, range, unit: unit) }
    }

    /// A slider with its current value shown beside it, formatted by `format`.
    public static func slider(_ label: String, _ key: PrefKey<Double>, _ range: ClosedRange<Double>, format: @escaping (Double) -> String) -> PrefRow {
        PrefRow(label: label, showsLabel: true, keyName: key.name, defaultValue: key.defaultValue) { $0.slider(key, range, format: format) }
    }

    /// A menu of whole-number choices.
    public static func integerChoice(_ label: String, _ key: PrefKey<Int>, _ options: [(value: Int, title: String)]) -> PrefRow {
        PrefRow(label: label, showsLabel: true, keyName: key.name, defaultValue: key.defaultValue) { $0.integerPopup(key, options) }
    }

    /// Enables the row only while the switch `key` is `on`.
    public func enabled(when key: PrefKey<Bool>, is on: Bool = true) -> PrefRow {
        var row = self
        row.enabledWhen = { $0.value(key) == on }
        return row
    }

    public static func color(_ label: String, _ key: PrefKey<String>) -> PrefRow {
        PrefRow(label: label, showsLabel: true, keyName: key.name, defaultValue: key.defaultValue) { $0.colorWell(key) }
    }

    public static func text(_ label: String, _ key: PrefKey<String>) -> PrefRow {
        PrefRow(label: label, showsLabel: true, keyName: key.name, defaultValue: key.defaultValue) { $0.textField(key) }
    }

    public static func action(_ title: String, _ run: @escaping () -> Void) -> PrefRow {
        PrefRow(label: "", showsLabel: false) { _ in Controls.button(title, run) }
    }

    /// A bold heading that starts a group of rows.
    public static func section(_ title: String) -> PrefRow {
        PrefRow(label: title, showsLabel: false, kind: .section) { _ in PreferenceFormBuilder.heading(title) }
    }

    /// Small secondary text explaining the row above.
    public static func note(_ text: String) -> PrefRow {
        PrefRow(label: "", showsLabel: false, kind: .note) { _ in PreferenceFormBuilder.noteLabel(text) }
    }
}

public struct PreferencePane {
    public let title: String
    public let symbol: String
    public let rows: [PrefRow]

    /// Preference keys edited in this pane.
    public var keyNames: [String] { rows.compactMap(\.keyName) }
}

public enum PreferencePanes {
    static let fitModes: [(value: String, title: String)] = [
        ("fitLarge", "Shrink large images to fit"), ("fitWindow", "Fit every image to the window"),
        ("actual", "Show at original size (100%)"), ("fitWidth", "Fit to window width"), ("fitHeight", "Fit to window height")
    ]
    static let sortOrders = FileSortOrder.allCases.map { (value: $0.rawValue, title: $0.displayName) }
    static let filters = ResampleFilter.allCases.map { (value: $0.rawValue, title: $0.displayName) }
    static let overlays: [(value: String, title: String)] = [("none", "Nothing"), ("filename", "File name and position"), ("details", "File name, size and camera info")]
    static let transitions: [(value: String, title: String)] = [("none", "None"), ("fade", "Fade"), ("slide", "Slide"), ("zoom", "Zoom")]
    static let appearances: [(value: String, title: String)] = [("system", "Follow System"), ("light", "Light"), ("dark", "Dark")]

    public static let all: [PreferencePane] = [
        PreferencePane(title: "General", symbol: "gearshape", rows: [
            .section("Appearance"),
            .choice("Theme:", PrefKeys.appearance, appearances),
            .note("“Follow System” switches with macOS between light and dark mode."),
            .section("Windows"),
            .toggle("Open files in the current window", PrefKeys.reuseWindow),
            .toggle("Reopen the last image at startup", PrefKeys.restoreLastFile),
            .section("Safety"),
            .toggle("Ask before moving files to the Trash", PrefKeys.confirmDelete),
            .toggle("Ask before Save replaces the original file", PrefKeys.confirmOverwrite),
            .section("Backup"),
            .action("Export All Settings…") { SettingsFiles.exportWithPanel() },
            .action("Import Settings…") { SettingsFiles.importWithPanel() },
            .note("One JSON file with every setting, your keyboard shortcuts and your batch presets.")
        ]),
        PreferencePane(title: "Viewing", symbol: "eye", rows: [
            .section("Image size"),
            .choice("When an image opens:", PrefKeys.zoomMode, fitModes),
            .toggle("Resize the window to fit each image", PrefKeys.fitWindowToImage),
            .choice("Scaling quality:", PrefKeys.interpolation, [("high", "Smooth"), ("none", "Sharp pixels")]),
            .section("Background"),
            .toggle("Match light / dark mode", PrefKeys.autoBackground),
            .color("Custom colour:", PrefKeys.backgroundColor).enabled(when: PrefKeys.autoBackground, is: false),
            .toggle("Checkerboard behind transparent areas", PrefKeys.checkerboard),
            .section("Mouse and window"),
            .toggle("Mouse wheel zooms instead of scrolling", PrefKeys.wheelZooms),
            .toggle("Show toolbar", PrefKeys.showToolbar),
            .toggle("Show toolbar button labels", PrefKeys.toolbarLabels).enabled(when: PrefKeys.showToolbar),
            .toggle("Show status bar", PrefKeys.showStatusBar)
        ]),
        PreferencePane(title: "Browsing", symbol: "square.grid.3x3", rows: [
            .section("Folder navigation"),
            .choice("Sort files by:", PrefKeys.sortOrder, sortOrders),
            .toggle("After the last image, start again at the first", PrefKeys.wrapAround),
            .toggle("Skip files that cannot be opened", PrefKeys.skipUnreadable),
            .toggle("Load the next and previous image in advance", PrefKeys.preloadNeighbors),
            .section("Thumbnails"),
            .slider("Thumbnail size:", PrefKeys.thumbnailSize, 64...400) { "\(Int($0)) px" },
            .toggle("Show file names under thumbnails", PrefKeys.showThumbnailLabels),
            .toggle("Open an image as soon as it is selected", PrefKeys.openOnSelect),
            .note("Otherwise double-click a thumbnail or press Return to open it.")
        ]),
        PreferencePane(title: "Full Screen", symbol: "arrow.up.left.and.arrow.down.right", rows: [
            .section("Full screen"),
            .color("Background:", PrefKeys.fullscreenBackground),
            .choice("Show text:", PrefKeys.fullscreenOverlay, overlays),
            .toggle("Hide the mouse pointer", PrefKeys.hideCursor),
            .section("Slideshow"),
            .number("Show each image for:", PrefKeys.slideshowInterval, 0.5...600, unit: "seconds"),
            .choice("Transition:", PrefKeys.slideshowTransition, transitions),
            .toggle("Repeat when the last image is reached", PrefKeys.slideshowLoop),
            .toggle("Show images in random order", PrefKeys.slideshowShuffle)
        ]),
        PreferencePane(title: "Saving", symbol: "square.and.arrow.down", rows: [
            .section("Saving images"),
            .slider("JPEG / HEIC quality:", PrefKeys.jpegQuality, 0.05...1) { "\(Int(($0 * 100).rounded())) %" },
            .toggle("Keep EXIF, IPTC and XMP information", PrefKeys.keepMetadata),
            .section("Resizing"),
            .choice("Resample filter:", PrefKeys.resampleFilter, filters),
            .note("Lanczos gives the sharpest results; Nearest Neighbor keeps hard pixel edges.")
        ]),
        PreferencePane(title: "Integration", symbol: "link", rows: [
            .section("Finder"),
            .action("Make Default Viewer for Images…") { FinderIntegration.confirmAndMakeDefaultViewer() },
            .note("JPEG, PNG, TIFF, HEIC, GIF, BMP and WebP files will open here when double-clicked."),
            .action("Refresh Finder Services") { NSUpdateDynamicServices() },
            .note("Adds “Open in…”, “Browse Thumbnails in…” and “Batch Convert with…” to Finder’s Services menu.")
        ]),
        PreferencePane(title: "Performance", symbol: "speedometer", rows: [
            .section("Thumbnails"),
            .toggle("Keep a disk cache of thumbnails", PrefKeys.diskThumbnailCache),
            .action("Clear Thumbnail Cache") { ThumbnailCache.shared.clear() },
            .section("Batch processing"),
            .integerChoice("Files converted at once:", PrefKeys.batchThreads, [(0, "Automatic")] + [1, 2, 4, 8, 16].map { ($0, "\($0)") })
        ])
    ]
}

/// Builds a form for a pane; every control writes straight to Preferences.
final class PreferenceFormBuilder: NSObject {
    let prefs: Preferences
    private var bindings: [ObjectIdentifier: (NSControl) -> Void] = [:]
    private var controls: [NSControl] = []
    /// Rows whose enabled state follows another preference: (label, row view, condition).
    private var dependents: [(NSTextField, NSView, (Preferences) -> Bool)] = []

    init(prefs: Preferences) {
        self.prefs = prefs
    }

    /// The pane as a form: right-aligned labels, controls on the right, headed sections, and Restore Defaults.
    func makeView(_ pane: PreferencePane, onReset: (() -> Void)? = nil) -> NSView {
        let labels = pane.rows.map(label(for:))
        let views = pane.rows.map { $0.make(self) }
        for (index, row) in pane.rows.enumerated() {
            row.enabledWhen.map { dependents.append((labels[index], views[index], $0)) }
        }
        updateDependents()
        let grid = NSGridView(views: zip(labels, views).map { [$0, $1] })
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = max(150, labels.map { $0.intrinsicContentSize.width }.max() ?? 0)
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        pane.rows.enumerated().forEach { PreferenceFormBuilder.style(grid.row(at: $0.offset), for: $0.element.kind, first: $0.offset == 0) }
        // Panes with nothing to reset (only actions) get no Restore Defaults button.
        let reset = pane.keyNames.isEmpty ? nil : Controls.button("Restore Defaults") { [prefs] in
            prefs.reset(names: pane.keyNames)
            onReset?()
        }
        return PreferenceFormBuilder.container(grid: grid, footer: reset)
    }

    /// Greys out rows whose setting does not apply right now, label included.
    func updateDependents() {
        for (label, view, condition) in dependents {
            let on = condition(prefs)
            label.textColor = on ? .labelColor : .disabledControlTextColor
            PreferenceFormBuilder.controls(in: view).forEach { $0.isEnabled = on }
        }
    }

    static func controls(in view: NSView) -> [NSControl] {
        (view as? NSControl).map { [$0] } ?? view.subviews.flatMap(controls(in:))
    }

    /// Sections span both columns with extra space above; notes get less space above.
    static func style(_ row: NSGridRow, for kind: PrefRow.Kind, first: Bool) {
        let padding: [PrefRow.Kind: CGFloat] = [.section: first ? 0 : 14, .note: -4, .control: 0]
        row.topPadding = padding[kind] ?? 0
    }

    /// Grid, separator and footer button with the same margin on every side; the pane grows to fit its content.
    static func container(grid: NSGridView, footer: NSView?) -> NSView {
        let view = NSView()
        let m: CGFloat = 28
        grid.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(grid)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: 560),
            grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: m),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -m)
        ])
        guard let footer = footer else {
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20).isActive = true
            return view
        }
        addFooter(footer, below: grid, in: view, margin: m)
        return view
    }

    /// A separator line and the footer button, right-aligned, under the grid.
    static func addFooter(_ footer: NSView, below grid: NSView, in view: NSView, margin m: CGFloat) {
        let separator = NSBox()
        separator.boxType = .separator
        for sub in [separator, footer] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(sub)
        }
        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 14),
            separator.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: m),
            separator.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -m),
            footer.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 14),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -m),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18)
        ])
    }

    static func heading(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: 13)
        return label
    }

    static func noteLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 360
        return label
    }

    func label(for row: PrefRow) -> NSTextField {
        NSTextField(labelWithString: row.showsLabel ? row.label : "")
    }

    func control(for row: PrefRow) -> NSControl {
        PreferenceFormBuilder.controls(in: row.make(self)).first ?? NSButton()
    }

    @discardableResult
    func bind(_ control: NSControl, _ write: @escaping (NSControl) -> Void) -> NSControl {
        control.target = self
        control.action = #selector(controlChanged(_:))
        bindings[ObjectIdentifier(control)] = write
        controls.append(control)
        return control
    }

    @objc func controlChanged(_ sender: NSControl) {
        bindings[ObjectIdentifier(sender)]?(sender)
        updateDependents()
    }

    func toggle(_ title: String, _ key: PrefKey<Bool>) -> NSControl {
        let box = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        box.state = prefs.value(key) ? .on : .off
        return bind(box) { [prefs] in prefs.set(($0 as? NSButton)?.state == .on, for: key) }
    }

    func popup(_ key: PrefKey<String>, _ options: [(value: String, title: String)]) -> NSControl {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: options.map(\.title))
        popup.selectItem(at: options.firstIndex { $0.value == prefs.value(key) } ?? 0)
        return bind(popup) { [prefs] in prefs.set(options[max(0, ($0 as? NSPopUpButton)?.indexOfSelectedItem ?? 0)].value, for: key) }
    }

    func numberField(_ key: PrefKey<Double>, _ range: ClosedRange<Double>, unit: String) -> NSView {
        let field = TextInput.field(Self.format(prefs.value(key)))
        field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        bind(field) { [prefs] in
            let value = min(range.upperBound, max(range.lowerBound, $0.doubleValue))
            prefs.set(value, for: key)
            $0.stringValue = Self.format(value)
        }
        return Controls.row([field, NSTextField(labelWithString: unit)])
    }

    func slider(_ key: PrefKey<Double>, _ range: ClosedRange<Double>, format: @escaping (Double) -> String) -> NSView {
        let value = NSTextField(labelWithString: format(prefs.value(key)))
        value.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        value.textColor = .secondaryLabelColor
        let slider = NSSlider(value: prefs.value(key), minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        slider.isContinuous = true
        slider.widthAnchor.constraint(equalToConstant: 200).isActive = true
        // The value label follows the drag; the setting is saved on release, so thumbnails are not rebuilt at every step.
        bind(slider) { [prefs] in
            value.stringValue = format($0.doubleValue)
            guard NSApp.currentEvent?.type != .leftMouseDragged else { return }
            prefs.set($0.doubleValue, for: key)
        }
        return Controls.row([slider, value])
    }

    /// Whole-number menu; a stored value not in the list is added so it is never shown as something else.
    func integerPopup(_ key: PrefKey<Int>, _ options: [(value: Int, title: String)]) -> NSControl {
        let current = prefs.value(key)
        let all = options.contains { $0.value == current } ? options : options + [(current, "\(current)")]
        let popup = NSPopUpButton()
        popup.addItems(withTitles: all.map(\.title))
        popup.selectItem(at: all.firstIndex { $0.value == current } ?? 0)
        return bind(popup) { [prefs] in prefs.set(all[max(0, ($0 as? NSPopUpButton)?.indexOfSelectedItem ?? 0)].value, for: key) }
    }

    func colorWell(_ key: PrefKey<String>) -> NSControl {
        let well = NSColorWell()
        well.color = prefs.color(key)
        well.widthAnchor.constraint(equalToConstant: 44).isActive = true
        return bind(well) { [prefs] in prefs.set((($0 as? NSColorWell)?.color ?? .black).hexString, for: key) }
    }

    func textField(_ key: PrefKey<String>) -> NSControl {
        let field = TextInput.field(prefs.value(key))
        field.widthAnchor.constraint(equalToConstant: 240).isActive = true
        return bind(field) { [prefs] in prefs.set($0.stringValue, for: key) }
    }

    static func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }
}

/// Tabs that resize the window to the selected pane, keeping the window's top edge in place.
final class SettingsTabViewController: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        fitWindow(to: tabViewItem?.viewController, animate: true)
    }

    func fitWindow(to child: NSViewController?, animate: Bool) {
        guard let window = view.window ?? child?.view.window, let size = child?.preferredContentSize, size != .zero else { return }
        let frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        let top = window.frame.maxY
        window.setFrame(NSRect(x: window.frame.minX, y: top - frame.height, width: frame.width, height: frame.height), display: true, animate: animate)
    }
}

/// Options > Properties: a tabbed window with one tab per pane, plus the keyboard shortcut editor.
public final class PreferencesWindowController: NSWindowController {
    let builder: PreferenceFormBuilder
    var paneControllers: [(PreferencePane, NSViewController)] = []

    public init(prefs: Preferences = .shared) {
        builder = PreferenceFormBuilder(prefs: prefs)
        let tabs = SettingsTabViewController()
        tabs.tabStyle = .toolbar
        let window = NSWindow(contentViewController: tabs)
        window.title = "Settings"
        window.styleMask = [.titled, .closable]
        super.init(window: window)
        PreferencePanes.all.forEach { addTab($0, to: tabs) }
        addShortcutsTab(to: tabs)
        tabs.fitWindow(to: tabs.tabViewItems.first?.viewController, animate: false)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsImported), name: SettingsArchive.didImport, object: nil)
    }

    /// Shows the imported values in every pane.
    @objc func settingsImported() {
        paneControllers.forEach { install($0.0, in: $0.1) }
    }

    required init?(coder: NSCoder) { nil }

    func addTab(_ pane: PreferencePane, to tabs: NSTabViewController) {
        let vc = NSViewController()
        install(pane, in: vc)
        paneControllers.append((pane, vc))
        vc.title = pane.title
        let item = NSTabViewItem(viewController: vc)
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
        tabs.addTabViewItem(item)
    }

    /// Builds (or rebuilds after Restore Defaults) a pane and sizes the window to it.
    func install(_ pane: PreferencePane, in vc: NSViewController) {
        vc.view = builder.makeView(pane) { [weak self, weak vc] in vc.map { self?.install(pane, in: $0) } }
        vc.preferredContentSize = vc.view.fittingSize
    }

    func addShortcutsTab(to tabs: NSTabViewController) {
        let vc = ShortcutEditorViewController()
        vc.preferredContentSize = NSSize(width: 680, height: 520)
        vc.title = "Shortcuts"
        let item = NSTabViewItem(viewController: vc)
        item.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Shortcuts")
        tabs.addTabViewItem(item)
    }

    public func select(tab title: String) {
        guard let tabs = contentViewController as? NSTabViewController,
              let index = tabs.tabViewItems.firstIndex(where: { $0.label == title }) else { return }
        tabs.selectedTabViewItemIndex = index
    }
}
