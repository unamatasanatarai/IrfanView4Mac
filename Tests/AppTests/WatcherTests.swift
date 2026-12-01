import Cocoa

enum WatcherTests {
    static func run(_ t: TestRunner) {
        t("Folder watcher reports changes inside the folder, coalesced") {
            let dir = try Fixtures.folder(count: 1)
            var changes = 0
            let watcher = FolderWatcher(folder: dir, delay: 0.1) { changes += 1 }
            try expect(watcher.isRunning)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            try Fixtures.write(Fixtures.gradient(), to: dir.appendingPathComponent("new1.png"))
            try Fixtures.write(Fixtures.gradient(), to: dir.appendingPathComponent("new2.png"))
            waitUntil { changes > 0 }
            try expect(changes >= 1, "disk changes are reported")
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            changes = 0
            watcher.received([dir.appendingPathComponent("a.png")])
            watcher.received([dir.appendingPathComponent("b.png")])
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            try expectEqual(changes, 1, "a burst of changes refreshes once")
            watcher.received([dir.appendingPathComponent(".hidden-temp")])
            watcher.received([dir.appendingPathComponent("sub/deep.png")])
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            try expectEqual(changes, 1, "hidden files and subfolders are ignored")
            try expect(FolderWatcher.isDirectChild(dir.appendingPathComponent("a.jpg"), of: dir))
            watcher.stop()
            try expect(!watcher.isRunning)
        }
        t("Browser refreshes thumbnails when a shown file is rewritten on disk") {
            let dir = try Fixtures.folder(count: 2)
            let browser = makeBrowser(dir)
            browser.show(folder: dir, select: nil)
            try expect(browser.watcher?.isRunning == true)
            let url = dir.appendingPathComponent("img1.png")
            let before = browser.items.first { $0.url.lastPathComponent == "img1.png" }?.size
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            try Fixtures.write(Fixtures.gradient(width: 200, height: 100), to: url)
            waitUntil(5) { browser.items.first { $0.url.lastPathComponent == "img1.png" }?.size != before }
            try expect(browser.items.first { $0.url.lastPathComponent == "img1.png" }?.size != before, "the rewritten file was re-read")
            try Data().write(to: dir.appendingPathComponent("gone.png"))
            try FileManager.default.removeItem(at: dir.appendingPathComponent("img2.png"))
            waitUntil(5) { !browser.items.contains { $0.url.lastPathComponent == "img2.png" } }
            try expect(!browser.items.contains { $0.url.lastPathComponent == "img2.png" }, "deleted files disappear")
        }
        t("Browser refreshes on focus, forces thumbnails, and stops watching") {
            let dir = try Fixtures.folder(count: 1)
            let browser = makeBrowser(dir)
            browser.show(folder: dir, select: nil)
            let url = dir.appendingPathComponent("img1.png")
            var thumb: CGImage?
            browser.cache.thumbnail(for: url, maxPixel: browser.thumbnailPixels) { thumb = $0 }
            waitUntil { thumb != nil }
            try expect(browser.cache.cached(url, maxPixel: browser.thumbnailPixels) != nil)
            browser.forceRefresh()
            try expect(browser.cache.cached(url, maxPixel: browser.thumbnailPixels) == nil, "force refresh drops cached thumbnails")
            try Fixtures.write(Fixtures.gradient(), to: dir.appendingPathComponent("img9.png"))
            browser.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
            try expectEqual(browser.items.count, 2)
            browser.topBar.refresh.sendAction(browser.topBar.refresh.action, to: browser.topBar.refresh.target)
            browser.reloadImage(nil)
            browser.showSearchResults([], title: "R")
            try expect(browser.watcher == nil, "search results are not watched")
            browser.show(folder: dir, select: nil)
            browser.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            try expect(browser.watcher == nil)
        }
    }
}
