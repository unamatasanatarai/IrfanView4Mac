import AppKit
import CoreServices

/// Finder integration: Services menu entries, the Dock menu and "default viewer" registration.
public enum FinderIntegration {
    /// File URLs on a Services or drag pasteboard.
    public static func fileURLs(_ pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// Image types offered by "Make default viewer".
    public static let defaultViewerTypes = ["public.jpeg", "public.png", "public.tiff", "public.heic", "com.compuserve.gif",
                                            "com.microsoft.bmp", "org.webmproject.webp"]

    /// Makes this app the default viewer for the common image types. Returns the types that failed.
    @discardableResult
    public static func makeDefaultViewer(bundleID: String = AppConfig.bundleIdentifier,
                                         register: (String, String) -> OSStatus = setHandler) -> [String] {
        defaultViewerTypes.filter { register($0, bundleID) != noErr }
    }

    public static func setHandler(_ type: String, _ bundleID: String) -> OSStatus {
        LSSetDefaultRoleHandlerForContentType(type as CFString, .viewer, bundleID as CFString)
    }

    /// Asks, then registers as the default viewer.
    public static func confirmAndMakeDefaultViewer() {
        guard Dialogs.confirm("Open images with \(AppConfig.appName) by default?",
                              info: "JPEG, PNG, TIFF, HEIC, GIF, BMP and WebP files will open here when double-clicked in Finder.",
                              ok: "Make Default") else { return }
        let failed = makeDefaultViewer()
        if !failed.isEmpty { Dialogs.showError(MetadataReport(lines: ["Could not register for: " + failed.joined(separator: ", ")]), in: nil) }
    }

    /// Dock menu: new window, thumbnails, batch, and recent files.
    public static func dockMenu(recent: [URL], target: AnyObject) -> NSMenu {
        let menu = NSMenu()
        for (title, action) in [("New Window", "newViewerWindow:"), ("Thumbnails", "showThumbnails:"), ("Batch Conversion/Rename…", "showBatchConversion:")] {
            let item = NSMenuItem(title: title, action: Selector(action), keyEquivalent: "")
            item.target = target
            menu.addItem(item)
        }
        guard !recent.isEmpty else { return menu }
        menu.addItem(.separator())
        RecentFilesMenu.populate(menu, urls: Array(recent.prefix(10)), target: target, keepItems: true)
        return menu
    }
}

extension AppDelegate {
    func installServices() {
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }

    /// Services > Open in IrfanView for Mac.
    @objc func openFilesService(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        open(FinderIntegration.fileURLs(pasteboard))
    }

    /// Services > Browse Thumbnails in IrfanView for Mac.
    @objc func browseFolderService(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let folder = FinderIntegration.fileURLs(pasteboard).first else { return }
        browser.show(folder: FolderScanner.folder(for: folder), select: nil)
    }

    /// Services > Batch Convert with IrfanView for Mac.
    @objc func batchFilesService(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        showBatch(with: FinderIntegration.fileURLs(pasteboard))
    }

    public func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        FinderIntegration.dockMenu(recent: NSDocumentController.shared.recentDocumentURLs, target: self)
    }

    /// Preferences opened on the Integration tab.
    @objc func showIntegrationPreferences(_ sender: Any?) {
        preferencesController.showWindow(nil)
        preferencesController.select(tab: "Integration")
    }

    @objc func makeDefaultViewer(_ sender: Any?) {
        FinderIntegration.confirmAndMakeDefaultViewer()
    }

    /// Adds the standard Services submenu to the application menu.
    func installServicesMenu(in menu: NSMenu) {
        guard let appMenu = menu.items.first?.submenu else { return }
        let services = NSMenu(title: "Services")
        let item = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        item.submenu = services
        let index = appMenu.indexOfItem(withTitle: "Hide \(AppConfig.appName)")
        appMenu.insertItem(item, at: max(0, index))
        appMenu.insertItem(.separator(), at: max(0, index) + 1)
        NSApp.servicesMenu = services
    }
}
