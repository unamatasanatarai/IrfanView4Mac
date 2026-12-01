import Cocoa
import os

public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let logger = Logger(subsystem: AppConfig.bundleIdentifier, category: "Application")

    public let windows = WindowRegistry()
    private var launchOptions = LaunchOptions()
    private var openedAtLaunch = false
    lazy var preferencesController = PreferencesWindowController()
    lazy var shortcutEditorController = ShortcutEditorWindowController()
    lazy var browser: ThumbnailBrowserWindowController = makeBrowser()
    let quitGuard = QuitGuard()
    var escapeMonitor: Any?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        Theme.apply()
        installMainMenu()
        installServices()
        escapeMonitor = escapeMonitor ?? EscapeKey.install()
        NotificationCenter.default.addObserver(self, selector: #selector(shortcutsChanged), name: ShortcutStore.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged), name: Preferences.didChange, object: nil)
        launchOptions = LaunchOptions.parse(CommandLine.arguments)
        openInitialWindow()
        scheduleLaunchActions()
        Self.logger.info("\(AppConfig.appName, privacy: .public) started.")
    }

    func openInitialWindow() {
        guard !openedAtLaunch else { return }
        let urls = launchOptions.urls.isEmpty ? AppDelegate.restoredFiles(Preferences.shared) : launchOptions.urls
        urls.isEmpty ? windows.newViewer().showWindow(nil) : open(urls)
    }

    /// The last opened image, when "reopen at startup" is on and the file still exists.
    static func restoredFiles(_ prefs: Preferences) -> [URL] {
        let path = prefs.value(PrefKeys.lastOpenedPath)
        let wanted = prefs.value(PrefKeys.restoreLastFile) && FileManager.default.fileExists(atPath: path)
        return wanted ? [URL(fileURLWithPath: path)] : []
    }

    public func application(_ sender: NSApplication, open urls: [URL]) {
        openedAtLaunch = true
        open(urls)
    }

    public func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let viewer = windows.viewerForOpening(reuse: Preferences.shared.value(PrefKeys.reuseWindow))
        viewer.showWindow(nil)
        viewer.window?.makeKeyAndOrderFront(nil)
        viewer.open(urls)
    }

    @objc func preferencesChanged() {
        Theme.apply()
    }

    @objc func shortcutsChanged() {
        installMainMenu()
    }

    func installMainMenu() {
        let menu = MenuBuilder.buildMainMenu(recentMenuDelegate: self)
        NSApp.mainMenu = menu
        NSApp.windowsMenu = menu.item(withTitle: MenuGroup.window.title)?.submenu
        NSApp.helpMenu = menu.item(withTitle: MenuGroup.help.title)?.submenu
        installServicesMenu(in: menu)
    }

    // MARK: Developer launch actions (screenshots)

    func scheduleLaunchActions() {
        let options = launchOptions
        guard !options.actions.isEmpty || options.snapshotPath != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + options.delay) { [weak self] in
            self?.runLaunchActions(options)
        }
    }

    func runLaunchActions(_ options: LaunchOptions) {
        options.actions.forEach(perform)
        guard let path = options.snapshotPath else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + options.delay) {
            self.saveSnapshot(path, windowTitle: options.snapshotWindow)
            NSApp.terminate(nil)
        }
    }

    /// Sends an action to whoever handles it, falling back to the front viewer when no window is key (app not active).
    func perform(_ action: String) {
        let selector = Selector(action)
        let start = windows.frontmostViewer()?.window?.firstResponder
        let target = AppDelegate.responder(for: selector, from: start) ?? NSApp.target(forAction: selector)
        NSApp.sendAction(selector, to: target, from: nil)
    }

    /// First object in the responder chain starting at `start` that implements `selector`.
    static func responder(for selector: Selector, from start: NSResponder?) -> NSResponder? {
        sequence(first: start, next: { $0?.nextResponder }).lazy.compactMap { $0 }.first { $0.responds(to: selector) }
    }

    @discardableResult
    func saveSnapshot(_ path: String, windowTitle: String? = nil) -> Bool {
        do {
            try WindowSnapshot.captureWindow(AppDelegate.snapshotWindow(titled: windowTitle), to: URL(fileURLWithPath: path))
            return true
        } catch {
            Self.logger.error("Snapshot failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    static func snapshotWindow(titled title: String?) -> NSWindow? {
        let visible = NSApp.windows.filter { $0.isVisible }
        let titled = title.flatMap { t in visible.first { $0.title.contains(t) } }
        return titled ?? NSApp.keyWindow ?? visible.min { $0.orderedIndex < $1.orderedIndex }
    }

    // MARK: App-level actions (end of the responder chain)

    @objc func openDocument(_ sender: Any?) {
        OpenPanels.chooseImages { [weak self] urls in self?.open(urls) }
    }

    @objc func openFolder(_ sender: Any?) {
        OpenPanels.chooseFolder { [weak self] url in self?.open([url]) }
    }

    @objc func newViewerWindow(_ sender: Any?) {
        windows.newViewer().showWindow(nil)
    }

    func makeBrowser() -> ThumbnailBrowserWindowController {
        let browser = ThumbnailBrowserWindowController(roots: launchOptions.browserRoots)
        browser.onOpen = { [weak self] urls in self?.open(urls) }
        browser.onBatch = { [weak self] urls in self?.showBatch(with: urls) }
        return browser
    }

    /// File > Thumbnails: the browser on the current viewer's folder (or the last browsed / home folder).
    @objc func showThumbnails(_ sender: Any?) {
        let current = windows.frontmostViewer()?.navigator.current
        let folder = current?.deletingLastPathComponent() ?? Preferences.shared.folderURL(PrefKeys.browserLastFolder)
        browser.show(folder: folder ?? FileManager.default.homeDirectoryForCurrentUser, select: current)
    }

    lazy var batch = BatchWindowController()
    lazy var scanner: ScanWindowController = {
        let scan = ScanWindowController()
        scan.onOpen = { [weak self] urls in self?.open(urls) }
        return scan
    }()

    /// File > Acquire / Scan.
    @objc func showScanner(_ sender: Any?) {
        scanner.showWindow(nil)
    }
    lazy var duplicates: DuplicateFinderWindowController = {
        let finder = DuplicateFinderWindowController()
        finder.onOpen = { [weak self] urls in self?.open(urls) }
        return finder
    }()

    /// File > Find Duplicates, starting in the current viewer's folder.
    @objc func showDuplicateFinder(_ sender: Any?) {
        let folder = windows.frontmostViewer()?.navigator.current?.deletingLastPathComponent() ?? Preferences.shared.folderURL(PrefKeys.browserLastFolder)
        folder.map(duplicates.setFolder)
        duplicates.showWindow(nil)
    }

    /// Runs the duplicate search immediately (used by scripted screenshots).
    @objc func findDuplicatesNow(_ sender: Any?) {
        duplicates.find()
    }

    /// Opens the batch dialog with files added to its input list.
    func showBatch(with urls: [URL]) {
        batch.add(urls)
        batch.showWindow(nil)
    }

    /// File > Batch Conversion/Rename: starts with the current viewer's file, if any.
    @objc func showBatchConversion(_ sender: Any?) {
        showBatch(with: windows.frontmostViewer()?.navigator.current.map { [$0] } ?? [])
    }

    @objc func showPreferences(_ sender: Any?) {
        preferencesController.showWindow(nil)
    }

    @objc func showShortcutEditor(_ sender: Any?) {
        shortcutEditorController.showWindow(nil)
    }

    @objc func showSupportedFormats(_ sender: Any?) {
        SupportedFormatsPanel.show()
    }

    @objc func showAboutPanel(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: Self.aboutCreditsAttributedString()])
    }

    static func aboutCreditsAttributedString(urlString: String = AppConfig.repositoryURL) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        let credits = NSMutableAttributedString(string: urlString, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .paragraphStyle: paragraphStyle
        ])
        if let url = URL(string: urlString) {
            credits.addAttribute(.link, value: url, range: NSRange(location: 0, length: credits.length))
        }
        return credits
    }

    // MARK: Open Recent

    public func menuNeedsUpdate(_ menu: NSMenu) {
        RecentFilesMenu.populate(menu, urls: NSDocumentController.shared.recentDocumentURLs, target: self)
    }

    @objc func openRecentItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        open([url])
    }

    @objc func clearRecentDocuments(_ sender: Any?) {
        NSDocumentController.shared.clearRecentDocuments(sender)
    }

    // MARK: Viewer commands without a key window

    /// Menu commands of the viewer, e.g. Rotate or Negative.
    static let viewerActions: Set<Selector> = Set(CommandCatalog.all.map(\.action))

    /// When no window is key (say, just after a panel closed) the responder chain ends here; viewer commands
    /// then go to the front viewer instead of being disabled.
    func viewerHandling(_ selector: Selector?) -> ViewerWindowController? {
        guard let selector = selector, AppDelegate.viewerActions.contains(selector),
              let viewer = windows.frontmostViewer(), viewer.responds(to: selector) else { return nil }
        return viewer
    }

    public override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || viewerHandling(aSelector) != nil
    }

    public override func forwardingTarget(for aSelector: Selector!) -> Any? {
        viewerHandling(aSelector) ?? super.forwardingTarget(for: aSelector)
    }

    @objc public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard !super.responds(to: item.action), let viewer = viewerHandling(item.action) else { return true }
        return viewer.validateMenuItem(item)
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { windows.newViewer().showWindow(nil) }
        return true
    }

    /// The quit shortcut must be pressed twice; Quit from the menu or the Dock is immediate.
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        quitGuard.allowsQuit(for: sender.currentEvent) ? .terminateNow : .terminateCancel
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

public enum RecentFilesMenu {
    /// Lists recent files; `keepItems` appends to an existing menu without the Clear item (Dock menu).
    public static func populate(_ menu: NSMenu, urls: [URL], target: AnyObject, keepItems: Bool = false) {
        if !keepItems { menu.removeAllItems() }
        for url in urls {
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(AppDelegate.openRecentItem(_:)), keyEquivalent: "")
            item.representedObject = url
            item.target = target
            item.toolTip = url.path
            menu.addItem(item)
        }
        guard !keepItems else { return }
        if !urls.isEmpty { menu.addItem(.separator()) }
        let clear = NSMenuItem(title: "Clear Menu", action: #selector(AppDelegate.clearRecentDocuments(_:)), keyEquivalent: "")
        clear.target = target
        menu.addItem(clear)
    }
}

public enum OpenPanels {
    static func chosenURL(_ response: NSApplication.ModalResponse, _ url: URL?) -> URL? {
        response == .OK ? url : nil
    }

    public static func chooseImages(_ completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.begin { response in
            guard response == .OK else { return }
            // After the panel has gone, so the viewer that shows the files becomes the key window.
            DispatchQueue.main.async { completion(panel.urls) }
        }
    }

    public static func chooseFolder(prompt: String = "Open", _ completion: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.begin { response in
            guard let url = chosenURL(response, panel.url) else { return }
            DispatchQueue.main.async { completion(url) }
        }
    }
}

/// Keeps every open viewer window alive and picks the one that should receive opened files.
public final class WindowRegistry {
    public private(set) var viewers: [ViewerWindowController] = []

    public func newViewer() -> ViewerWindowController {
        let viewer = ViewerWindowController()
        viewer.onClose = { [weak self, weak viewer] in self?.viewers.removeAll { $0 === viewer } }
        viewers.append(viewer)
        return viewer
    }

    public func viewerForOpening(reuse: Bool) -> ViewerWindowController {
        guard reuse, let existing = frontmostViewer() else { return newViewer() }
        return existing
    }

    func frontmostViewer() -> ViewerWindowController? {
        let main = NSApp.mainWindow?.windowController as? ViewerWindowController
        return main ?? viewers.last
    }
}
