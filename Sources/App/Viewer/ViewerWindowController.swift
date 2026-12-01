import AppKit

/// One viewer window: canvas, toolbar and status bar, plus the folder file list and the current imageDocument.
public final class ViewerWindowController: NSWindowController, NSWindowDelegate, ImageCanvasDelegate, NSMenuItemValidation, NSToolbarItemValidation {
    /// Posted (object: the viewer) whenever the shown image or its pixels change.
    public static let imageDidChange = Notification.Name("ViewerImageDidChange")

    public let canvas = ImageCanvasView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    public let statusBar = StatusBarView(frame: .zero)
    let toolbarController = ViewerToolbar()
    let prefs: Preferences
    let loader: ImageLoader
    public internal(set) var navigator = ImageNavigator()
    public internal(set) var imageDocument: ImageDocument?
    public internal(set) var errorMessage: String?
    var loadToken = 0
    /// The dialog currently shown as a sheet (kept alive while open).
    var activeDialog: AnyObject?
    lazy var fileActions: FileActions = makeFileActions()
    /// Undo history for file actions (trash, rename, move); Edit > Undo uses it when the image has no edits to undo.
    let fileUndo = UndoManager()
    public var onClose: (() -> Void)?
    lazy var fullscreen = FullscreenController(viewer: self)

    public init(prefs: Preferences = .shared, loader: ImageLoader = .shared) {
        self.prefs = prefs
        self.loader = loader
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        configureWindow(window)
        applyPreferences()
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged), name: Preferences.didChange, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    func configureWindow(_ window: NSWindow) {
        window.delegate = self
        window.minSize = NSSize(width: 360, height: 240)
        window.collectionBehavior = [.fullScreenPrimary]
        window.toolbar = toolbarController.makeToolbar()
        window.toolbarStyle = .expanded
        // Separate windows like IrfanView; never merge viewers into a tab bar (which repeats the title).
        window.tabbingMode = .disallowed
        window.contentView = makeContentView()
        window.setContentSize(NSSize(width: 1000, height: 700))
        window.center()
        window.setFrameAutosaveName("ViewerWindow")
        window.initialFirstResponder = canvas
        canvas.delegate = self
        toolbarController.onPositionEntered = { [weak self] index in self?.navigate(.index(index)) }
        updateChrome()
    }

    func makeContentView() -> NSView {
        ViewerContentView(canvas: canvas, statusBar: statusBar)
    }

    @objc func preferencesChanged() {
        applyPreferences()
    }

    func applyPreferences() {
        canvas.backgroundColor = prefs.canvasBackground
        canvas.showsCheckerboard = prefs.value(PrefKeys.checkerboard)
        canvas.wheelZooms = prefs.value(PrefKeys.wheelZooms)
        canvas.defaultMode = prefs.choice(PrefKeys.zoomMode, as: ZoomModel.FitMode.self, fallback: .fitLarge)
        canvas.interpolation = prefs.value(PrefKeys.interpolation) == "none" ? .none : .high
        statusBar.isHidden = !prefs.value(PrefKeys.showStatusBar)
        window?.contentView?.needsLayout = true
        window?.toolbar?.isVisible = prefs.value(PrefKeys.showToolbar)
        window?.toolbar?.displayMode = prefs.value(PrefKeys.toolbarLabels) ? .iconAndLabel : .iconOnly
    }

    public func windowWillClose(_ notification: Notification) {
        fullscreen.exit()
        onClose?()
    }

    // MARK: Opening

    /// Opens files or a folder. One file: browse its folder. Several files: browse just those. A folder: its images.
    public func open(_ urls: [URL]) {
        guard let first = urls.first else { return }
        let files = urls.filter { !FolderScanner.isDirectory($0) }
        navigator = urls.count > 1 ? ImageNavigator(files: files, current: files.first) : navigator(for: first)
        showCurrent()
    }

    /// A folder: its images from the start. A file: its folder, positioned on it (or just the file if it is not listed).
    func navigator(for url: URL) -> ImageNavigator {
        let files = scan(FolderScanner.folder(for: url))
        if FolderScanner.isDirectory(url) { return ImageNavigator(files: files, current: files.first) }
        let nav = ImageNavigator(files: files, current: url)
        return nav.index == nil ? ImageNavigator(files: [url], current: url) : nav
    }

    func scan(_ folder: URL) -> [URL] {
        let order = prefs.choice(PrefKeys.sortOrder, as: FileSortOrder.self, fallback: .name)
        return FolderScanner.images(in: folder, sort: order)
    }

    func showCurrent(direction: Int = 0, attemptsLeft: Int? = nil) {
        guard let url = navigator.current else { return showEmpty() }
        loadToken += 1
        let token = loadToken
        loader.load(url) { [weak self] result in
            guard let self = self, token == self.loadToken else { return }
            self.handleLoad(result, url: url, direction: direction, attemptsLeft: attemptsLeft ?? self.navigator.count - 1)
        }
    }

    func handleLoad(_ result: Result<DecodedImage, Error>, url: URL, direction: Int, attemptsLeft: Int) {
        switch result {
        case .success(let decoded): display(decoded)
        case .failure(let error): handleFailure(error, direction: direction, attemptsLeft: attemptsLeft)
        }
    }

    func handleFailure(_ error: Error, direction: Int, attemptsLeft: Int) {
        let skip = direction != 0 && attemptsLeft > 0 && prefs.value(PrefKeys.skipUnreadable)
        guard skip, navigator.move(.offset(direction), wrap: prefs.value(PrefKeys.wrapAround)) != nil else {
            return showError(error.localizedDescription)
        }
        showCurrent(direction: direction, attemptsLeft: attemptsLeft - 1)
    }

    func display(_ decoded: DecodedImage) {
        errorMessage = nil
        let doc = ImageDocument(decoded: decoded)
        doc.onChange = { [weak self] in self?.documentChanged() }
        imageDocument = doc
        canvas.setImage(decoded.cgImage)
        window?.representedURL = decoded.info.url
        NSDocumentController.shared.noteNewRecentDocumentURL(decoded.info.url)
        prefs.set(decoded.info.url.path, for: PrefKeys.lastOpenedPath)
        updateChrome()
        notifyImageChanged()
        preloadNeighbors()
        if prefs.value(PrefKeys.fitWindowToImage) { fitWindowToImage(nil) }
    }

    func documentChanged() {
        canvas.setImage(imageDocument?.image, resetZoom: false)
        updateChrome()
        notifyImageChanged()
    }

    func preloadNeighbors() {
        guard prefs.value(PrefKeys.preloadNeighbors) else { return }
        loader.preload(navigator.neighbors(radius: 1, wrap: prefs.value(PrefKeys.wrapAround)))
    }

    func showError(_ message: String) {
        errorMessage = message
        imageDocument = nil
        canvas.setImage(nil)
        updateChrome()
        notifyImageChanged()
    }

    func showEmpty() {
        imageDocument = nil
        errorMessage = nil
        canvas.setImage(nil)
        window?.representedURL = nil
        updateChrome()
    }

    // MARK: Status and title

    func updateChrome() {
        let zoomPercent = imageDocument == nil ? nil : canvas.zoom.percent
        let fields = statusFields(zoomPercent: zoomPercent)
        statusBar.setFields(errorMessage.map { [$0] + fields } ?? fields)
        window?.title = StatusFormatter.title(fileName: navigator.current?.lastPathComponent, zoomPercent: zoomPercent,
                                              modified: imageDocument?.isModified ?? false)
        toolbarController.positionField.stringValue = navigator.positionText
        fullscreen.updateOverlay()
    }

    func notifyImageChanged() {
        NotificationCenter.default.post(name: ViewerWindowController.imageDidChange, object: self)
    }

    func statusFields(zoomPercent: Int?) -> [String] {
        let size = imageDocument.map { (width: $0.pixelWidth, height: $0.pixelHeight) }
        let fields = StatusFormatter.fields(info: imageDocument?.info, position: navigator.positionText, zoomPercent: zoomPercent, current: size)
        let tagged = navigator.current.map(TagStore.shared.isTagged) ?? false
        return tagged ? fields + ["Tagged"] : fields
    }

    // MARK: Navigation

    public func navigate(_ step: NavigationStep) {
        guard confirmDiscardChanges() else { return }
        let direction = ViewerWindowController.direction(of: step)
        guard navigator.move(step, wrap: prefs.value(PrefKeys.wrapAround)) != nil else { return NSSound.beep() }
        showCurrent(direction: direction)
    }

    static func direction(of step: NavigationStep) -> Int {
        switch step {
        case .next, .first, .random: return 1
        case .previous, .last: return -1
        case .offset(let n): return n.signum()
        case .index: return 0
        }
    }

    /// Asks before throwing away unsaved edits. Returns true when it is fine to continue.
    func confirmDiscardChanges() -> Bool {
        guard let doc = imageDocument, doc.isModified else { return true }
        return Dialogs.confirm("Discard changes to \(doc.url?.lastPathComponent ?? "this image")?",
                               info: "Your edits have not been saved.", ok: "Discard")
    }

    // MARK: ImageCanvasDelegate

    public func canvasZoomDidChange(_ canvas: ImageCanvasView) {
        updateChrome()
    }

    public func canvas(_ canvas: ImageCanvasView, navigate next: Bool) {
        navigate(next ? .next : .previous)
    }

    public func canvas(_ canvas: ImageCanvasView, didReceiveDroppedURLs urls: [URL]) {
        open(urls)
    }

    public func canvasSelectionDidChange(_ canvas: ImageCanvasView) {
        updateChrome()
    }

    // MARK: Validation

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        ViewerValidation.state(for: item.action, viewer: self).apply(to: item)
    }

    public func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        ViewerValidation.state(for: item.action, viewer: self).enabled
    }
}

/// Canvas above a fixed-height status bar, laid out by frame (no constraints that could resize the window).
final class ViewerContentView: NSView {
    let canvas: NSView
    let statusBar: NSView

    init(canvas: NSView, statusBar: NSView) {
        self.canvas = canvas
        self.statusBar = statusBar
        super.init(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        statusBar.translatesAutoresizingMaskIntoConstraints = true
        addSubview(canvas)
        addSubview(statusBar)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let barHeight = statusBar.isHidden ? 0 : StatusBarView.height
        statusBar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        canvas.frame = NSRect(x: 0, y: barHeight, width: bounds.width, height: bounds.height - barHeight)
    }
}

/// Enabled/checked state for viewer commands.
struct CommandState {
    var enabled: Bool
    var checked: Bool = false

    func apply(to item: NSMenuItem) -> Bool {
        item.state = checked ? .on : .off
        return enabled
    }
}

enum ViewerValidation {
    static let needsImage: Set<String> = [
        "saveDocument:", "saveDocumentAs:", "copy:", "showImageInfo:", "showMetadata:", "editMetadata:", "rotateLeft:",
        "rotateRight:", "rotate180:", "flipHorizontal:", "flipVertical:", "showRotateDialog:", "showResizeDialog:",
        "showCanvasDialog:", "zoomIn:", "zoomOut:", "zoomToFit:", "zoomToActualSize:", "zoomTo200:", "zoomToFitWidth:",
        "zoomToFitHeight:", "zoomToPreset:", "fitWindowToImage:", "selectAll:", "showCropDialog:", "convertToGrayscale:",
        "invertColors:", "sharpenImage:", "printImages:"
    ]
    static let needsFile: Set<String> = [
        "renameFile:", "moveFileTo:", "copyFileTo:", "moveToTrash:", "revealInFinder:", "copyFilePath:", "reloadImage:", "toggleTag:"
    ]
    static let needsList: Set<String> = ["nextImage:", "previousImage:", "firstImage:", "lastImage:", "randomImage:", "goToImage:", "startSlideshow:"]

    static func state(for action: Selector?, viewer: ViewerWindowController) -> CommandState {
        let name = action.map(NSStringFromSelector) ?? ""
        if needsImage.contains(name) { return CommandState(enabled: viewer.imageDocument != nil) }
        if needsFile.contains(name) { return CommandState(enabled: viewer.navigator.current != nil) }
        if needsList.contains(name) { return CommandState(enabled: !viewer.navigator.isEmpty) }
        return special(name, viewer: viewer)
    }

    static let specialStates: [String: (ViewerWindowController) -> CommandState] = [
        "cropToSelection:": { CommandState(enabled: $0.canvas.selectionTool.selection != nil) },
        "deselectAll:": { CommandState(enabled: $0.canvas.selectionTool.selection != nil) },
        "toggleLockZoom:": { CommandState(enabled: true, checked: $0.canvas.lockZoom) },
        "toggleAlwaysOnTop:": { CommandState(enabled: true, checked: $0.window?.level == .floating) },
        "toggleStatusBar:": { CommandState(enabled: true, checked: !$0.statusBar.isHidden) },
        "toggleFullScreenView:": { CommandState(enabled: true, checked: $0.fullscreen.isActive) },
        "newFolder:": { _ in CommandState(enabled: false) },
        "showFileSearch:": { _ in CommandState(enabled: false) }
    ]

    static func special(_ name: String, viewer: ViewerWindowController) -> CommandState {
        specialStates[name]?(viewer) ?? CommandState(enabled: true)
    }
}

public enum Dialogs {
    /// Hook so tests can answer confirmations without showing UI.
    public static var confirmOverride: ((String) -> Bool)?

    public static func confirm(_ message: String, info: String, ok: String) -> Bool {
        if let override = confirmOverride { return override(message) }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Hook so tests can observe errors without UI.
    public static var errorOverride: ((Error) -> Void)?

    public static func showError(_ error: Error, in window: NSWindow?) {
        if let override = errorOverride { return override(error) }
        presentAlert(NSAlert(error: error), in: window)
    }

    static func presentAlert(_ alert: NSAlert, in window: NSWindow?) {
        guard let window = window else { return runModal(alert) }
        alert.presentAsSheet(on: window)
    }

    static func runModal(_ alert: NSAlert) {
        alert.runModal()
    }

    /// Runs `work`, showing any error. Returns whether it succeeded.
    @discardableResult
    public static func attempt(in window: NSWindow?, _ work: () throws -> Void) -> Bool {
        do {
            try work()
            return true
        } catch {
            showError(error, in: window)
            return false
        }
    }
}

extension NSAlert {
    func presentAsSheet(on window: NSWindow) {
        beginSheetModal(for: window)
    }
}

public extension Optional {
    /// Unwraps or throws, for chaining optional URLs from panels into throwing code.
    func orThrow() throws -> Wrapped {
        guard let value = self else { throw CocoaError(.userCancelled) }
        return value
    }
}
