import AppKit
import ImageCaptureCore
import Quartz

/// File > Acquire / Scan: pick a scanner, scan with the system scanner panel (preview, resolution, colour mode,
/// paper size, format), collect the pages, open them, or combine them into a multipage PDF/TIFF.
public final class ScanWindowController: NSWindowController, ICDeviceBrowserDelegate, IKScannerDeviceViewDelegate,
    NSTableViewDataSource, NSTableViewDelegate {
    public let session: ScanSession
    public private(set) var scanners: [ICScannerDevice] = []
    public var openScansInViewer = true
    public var onOpen: (([URL]) -> Void)?
    let browser = ICDeviceBrowser()
    let scannerView = IKScannerDeviceView(frame: NSRect(x: 0, y: 0, width: 520, height: 520))
    let devicePopup = NSPopUpButton()
    let statusLabel = NSTextField(wrappingLabelWithString: "")
    let folderLabel = NSTextField(labelWithString: "")
    let table = NSTableView()
    let placeholder = NSTextField(wrappingLabelWithString: "No scanner available.\n\nConnect a scanner, or add a network scanner in System Preferences > Printers & Scanners. It will appear here automatically.")

    public init(session: ScanSession = ScanSession(folder: ScanSession.defaultFolder())) {
        self.session = session
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 640), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Acquire / Scan"
        window.minSize = NSSize(width: 900, height: 560)
        super.init(window: window)
        window.contentView = makeContent()
        window.setContentSize(NSSize(width: 1000, height: 640))
        window.center()
        session.onChange = { [weak self] in self?.table.reloadData() }
        configureScannerView()
        updateDevices()
    }

    required init?(coder: NSCoder) { nil }

    // MARK: Layout

    func makeContent() -> NSView {
        ActionTarget.attach(to: devicePopup) { [weak self] in self?.selectScanner(at: ($0 as? NSPopUpButton)?.indexOfSelectedItem ?? 0) }
        folderLabel.lineBreakMode = .byTruncatingHead
        folderLabel.stringValue = session.folder.path
        configureTable()
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        let side = NSStackView(views: [
            BatchColumn.heading("Scanner"), devicePopup, statusLabel,
            BatchColumn.heading("Save scans to"), folderLabel, Controls.button("Choose Folder…") { [weak self] in self?.chooseFolder() },
            Controls.checkbox("Open each scan in the viewer", on: true) { [weak self] in self?.openScansInViewer = $0 },
            BatchColumn.heading("Scanned pages"), scroll,
            Controls.row([Controls.button("Open") { [weak self] in self?.openSelected() }, Controls.button("Remove") { [weak self] in self?.removeSelected() },
                          Controls.button("↑") { [weak self] in self?.moveSelected(by: -1) }, Controls.button("↓") { [weak self] in self?.moveSelected(by: 1) },
                          Controls.button("Clear") { [weak self] in self?.session.clear() }]),
            Controls.row([Controls.button("Save as Multipage PDF…") { [weak self] in self?.combine(.pdf) },
                          Controls.button("Save as Multipage TIFF…") { [weak self] in self?.combine(.tiff) }])
        ])
        side.orientation = .vertical
        side.alignment = .leading
        scroll.widthAnchor.constraint(equalToConstant: 380).isActive = true
        return ScanRootView(scanner: scannerView, side: side, placeholder: placeholder)
    }

    func configureTable() {
        let column = NSTableColumn(identifier: .init("page"))
        column.width = 360
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
    }

    func configureScannerView() {
        scannerView.delegate = self
        scannerView.mode = .advanced
        scannerView.transferMode = .fileBased
        scannerView.hasDisplayModeSimple = true
        scannerView.hasDisplayModeAdvanced = true
        scannerView.displaysDownloadsDirectoryControl = false
        scannerView.displaysPostProcessApplicationControl = false
        scannerView.downloadsDirectory = session.folder
        scannerView.documentName = "Scan"
    }

    // MARK: Devices

    /// Starts looking for local, network (Bonjour) and shared scanners.
    public func startBrowsing() {
        browser.delegate = self
        let mask = ICDeviceTypeMask.scanner.rawValue | ICDeviceLocationTypeMask.local.rawValue
            | ICDeviceLocationTypeMask.bonjour.rawValue | ICDeviceLocationTypeMask.shared.rawValue
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: mask) ?? .scanner
        browser.start()
    }

    public override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        if !browser.isBrowsing { startBrowsing() }
    }

    public func windowWillClose(_ notification: Notification) {
        browser.stop()
    }

    public func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        (device as? ICScannerDevice).map { add($0) }
    }

    public func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        scanners.removeAll { $0 === device }
        updateDevices()
    }

    func add(_ scanner: ICScannerDevice) {
        scanners.append(scanner)
        updateDevices()
        if scanners.count == 1 { selectScanner(at: 0) }
    }

    func updateDevices() {
        devicePopup.removeAllItems()
        devicePopup.addItems(withTitles: scanners.map { $0.name ?? "Scanner" })
        devicePopup.isEnabled = !scanners.isEmpty
        statusLabel.stringValue = ScanText.status(scannerCount: scanners.count)
        scannerView.isHidden = scanners.isEmpty
        placeholder.isHidden = !scanners.isEmpty
    }

    func selectScanner(at index: Int) {
        guard scanners.indices.contains(index) else { return }
        scannerView.scannerDevice = scanners[index]
    }

    // MARK: Scanning

    public func scannerDeviceView(_ scannerDeviceView: IKScannerDeviceView!, didScanTo url: URL!, error: Error!) {
        received(url, error: error)
    }

    /// A finished scan: collect it and (optionally) open it; errors are shown.
    func received(_ url: URL?, error: Error?) {
        if let error = error { return Dialogs.showError(error, in: window) }
        guard let url = url else { return }
        session.add(url)
        if openScansInViewer { onOpen?([url]) }
    }

    func chooseFolder() {
        OpenPanels.chooseFolder(prompt: "Choose") { [weak self] url in self?.setFolder(url) }
    }

    public func setFolder(_ url: URL) {
        session.folder = url
        scannerView.downloadsDirectory = url
        folderLabel.stringValue = url.path
    }

    // MARK: Pages

    public func numberOfRows(in tableView: NSTableView) -> Int { session.pages.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        NSTextField(labelWithString: "\(row + 1). \(session.pages[row].lastPathComponent)")
    }

    var selectedRow: Int? {
        table.selectedRow >= 0 ? table.selectedRow : nil
    }

    @objc func doubleClicked() { openSelected() }

    func openSelected() {
        selectedRow.map { onOpen?([session.pages[$0]]) }
    }

    func removeSelected() {
        selectedRow.map(session.remove)
    }

    func moveSelected(by delta: Int) {
        guard let row = selectedRow else { return }
        session.move(from: row, by: delta)
        table.selectRowIndexes([row + delta], byExtendingSelection: false)
    }

    /// Writes all scanned pages into one document, then opens it.
    @discardableResult
    func combine(_ format: MultipageWriter.Format) -> URL? {
        guard !session.pages.isEmpty else { return nil }
        var output: URL?
        Dialogs.attempt(in: window) { output = try session.combine(format) }
        output.map { FileOperations.reveal([$0]) }
        return output
    }
}

enum ScanText {
    static func status(scannerCount: Int) -> String {
        scannerCount == 0
            ? "Looking for scanners… If none appears, connect one or add it in System Preferences > Printers & Scanners."
            : "\(scannerCount) scanner(s) found."
    }
}

/// System scanner panel on the left, session controls on the right (frame layout).
final class ScanRootView: NSView {
    let scanner: NSView
    let side: NSView
    let placeholder: NSTextField

    init(scanner: NSView, side: NSView, placeholder: NSTextField) {
        self.scanner = scanner
        self.side = side
        self.placeholder = placeholder
        super.init(frame: NSRect(x: 0, y: 0, width: 1000, height: 640))
        side.translatesAutoresizingMaskIntoConstraints = true
        side.frame = NSRect(x: 580, y: 20, width: 400, height: 600)
        placeholder.alignment = .center
        placeholder.textColor = .secondaryLabelColor
        [scanner, placeholder, side].forEach(addSubview)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let sideWidth: CGFloat = 400
        scanner.frame = NSRect(x: 0, y: 0, width: max(0, bounds.width - sideWidth - 20), height: bounds.height)
        placeholder.frame = scanner.frame.insetBy(dx: 60, dy: max(0, scanner.frame.height / 2 - 60))
        side.frame = NSRect(x: bounds.width - sideWidth - 10, y: 16, width: sideWidth, height: bounds.height - 32)
    }
}
