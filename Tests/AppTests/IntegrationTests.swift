import Cocoa

enum IntegrationTests {
    static func run(_ t: TestRunner) {
        t("Service pasteboards deliver files to viewer, browser and batch") {
            let dir = try Fixtures.folder(count: 2)
            let board = NSPasteboard(name: .init("iv-service-\(UUID().uuidString)"))
            board.clearContents()
            board.writeObjects([dir.appendingPathComponent("img1.png") as NSURL])
            try expectEqual(FinderIntegration.fileURLs(board).count, 1)
            let delegate = AppDelegate()
            delegate.openFilesService(board, userData: nil, error: AutoreleasingUnsafeMutablePointer(UnsafeMutablePointer<NSString?>.allocate(capacity: 1)))
            waitUntil { delegate.windows.viewers.first?.imageDocument != nil }
            try expectEqual(delegate.windows.viewers.first?.navigator.count, 2)
            board.clearContents()
            board.writeObjects([dir as NSURL])
            let err = AutoreleasingUnsafeMutablePointer<NSString?>(UnsafeMutablePointer<NSString?>.allocate(capacity: 1))
            delegate.browseFolderService(board, userData: nil, error: err)
            try expectEqual(delegate.browser.items.count, 2)
            delegate.batchFilesService(board, userData: nil, error: err)
            try expectEqual(delegate.batch.controller.inputs.count, 2)
            board.clearContents()
            delegate.browseFolderService(board, userData: nil, error: err)
            delegate.browser.close()
            delegate.batch.close()
            delegate.windows.viewers.forEach { $0.close() }
        }
        t("Dock menu offers windows and recent files") {
            let target = NSObject()
            let plain = FinderIntegration.dockMenu(recent: [], target: target)
            try expectEqual(plain.items.map(\.title), ["New Window", "Thumbnails", "Batch Conversion/Rename…"])
            let recent = (1...12).map { URL(fileURLWithPath: "/x/\($0).jpg") }
            let menu = FinderIntegration.dockMenu(recent: recent, target: target)
            try expectEqual(menu.items.count, 3 + 1 + 10, "at most ten recent files, no Clear item")
            try expect(AppDelegate().applicationDockMenu(NSApp) != nil)
        }
        t("Default viewer registration covers the common image types") {
            var registered: [String] = []
            let failed = FinderIntegration.makeDefaultViewer(bundleID: "com.example") { type, id in
                registered.append(type)
                return type == "public.png" ? -1 : noErr
            }
            try expectEqual(registered, FinderIntegration.defaultViewerTypes)
            try expectEqual(failed, ["public.png"])
            Dialogs.confirmOverride = { _ in false }
            FinderIntegration.confirmAndMakeDefaultViewer()
            AppDelegate().makeDefaultViewer(nil)
            Dialogs.confirmOverride = { _ in true }
        }
        t("Services submenu is installed in the application menu") {
            let delegate = AppDelegate()
            delegate.installMainMenu()
            delegate.installServices()
            let appMenu = NSApp.mainMenu?.items.first?.submenu
            try expect(appMenu?.items.contains { $0.title == "Services" } == true)
            try expect(NSApp.servicesMenu != nil)
            delegate.installServicesMenu(in: NSMenu())
            delegate.showIntegrationPreferences(nil)
            try expectEqual(delegate.preferencesController.window?.title, "Integration")
            delegate.preferencesController.close()
        }
        t("Built app declares document types and services") {
            let plist = try String(contentsOfFile: "scripts/info_plist_integration.xml")
            for key in ["CFBundleDocumentTypes", "public.image", "public.folder", "openFilesService", "browseFolderService", "batchFilesService"] {
                try expect(plist.contains(key), key)
            }
        }
    }
}
