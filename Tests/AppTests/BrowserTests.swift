import Cocoa

func makeBrowser(_ dir: URL) -> ThumbnailBrowserWindowController {
    let prefs = Preferences(defaults: testDefaults())
    let roots = [FolderNode(title: "Test", url: nil, children: [FolderNode(title: dir.lastPathComponent, url: dir)])]
    return ThumbnailBrowserWindowController(prefs: prefs, tags: TagStore(defaults: testDefaults()),
                                            cache: ThumbnailCache(directory: try? tempDirectory()), roots: roots)
}

enum BrowserTests {
    static func run(_ t: TestRunner) {
        fileTests(t)
        modelTests(t)
        browserTests(t)
        viewerFileTests(t)
    }

    static func fileTests(_ t: TestRunner) {
        t("File operations never overwrite and can be undone") {
            let dir = try Fixtures.folder(count: 2)
            let a = dir.appendingPathComponent("img1.png")
            try expectEqual(FileOperations.uniqueURL(for: "img1.png", in: dir).lastPathComponent, "img1 (2).png")
            try expectEqual(FileOperations.uniqueURL(for: "new.png", in: dir).lastPathComponent, "new.png")
            try expectEqual(FileOperations.numbered("folder", 3, ""), "folder (3)")
            let rename = try FileOperations.rename(a, to: "renamed.png")
            try expect(FileManager.default.fileExists(atPath: rename.to.path))
            try FileOperations.undo([rename])
            try expect(FileManager.default.fileExists(atPath: a.path))
            try expect((try? FileOperations.rename(a, to: "img2.png")) == nil, "existing name refused")
            try expect((try? FileOperations.rename(a, to: "a/b")) == nil)
            try expect((try? FileOperations.rename(a, to: " ")) == nil)
            _ = try FileOperations.rename(a, to: "IMG1.png")
            let sub = try FileOperations.newFolder(in: dir)
            try expectEqual(try FileOperations.newFolder(in: dir).lastPathComponent, "untitled folder (2)")
            let copies = try FileOperations.copy([dir.appendingPathComponent("img2.png")], to: sub)
            try expectEqual(try FileOperations.copy([copies[0]], to: sub).first?.lastPathComponent, "img2 (2).png")
            let moves = try FileOperations.move([dir.appendingPathComponent("img2.png")], to: sub)
            try expectEqual(moves.first?.to.lastPathComponent, "img2 (3).png")
            let trashed = try FileOperations.trash([moves[0].to])
            try expect(!FileManager.default.fileExists(atPath: moves[0].to.path))
            try FileOperations.undo(trashed)
            try expect(FileManager.default.fileExists(atPath: moves[0].to.path))
            FileOperations.copyPaths([a])
            try expectEqual(NSPasteboard.general.string(forType: .string), a.path)
            try expect(FileOperationError.alreadyExists("x").errorDescription!.contains("x"))
            try expect(FileOperationError.invalidName("x").errorDescription!.contains("x"))
        }
        t("File actions confirm, undo and redo through the undo manager") {
            let dir = try Fixtures.folder(count: 3)
            let prefs = Preferences(defaults: testDefaults())
            let actions = FileActions(prefs: prefs, window: nil)
            var changes = 0
            actions.onChange = { changes += 1 }
            let a = dir.appendingPathComponent("img1.png")
            Dialogs.confirmOverride = { _ in false }
            try expect(actions.trash([a]).isEmpty, "declined")
            Dialogs.confirmOverride = { _ in true }
            try expectEqual(actions.trash([a]).count, 1)
            try expect(!FileManager.default.fileExists(atPath: a.path))
            actions.undoManager.undo()
            try expect(FileManager.default.fileExists(atPath: a.path), "undo restores from the Trash")
            actions.undoManager.redo()
            try expect(!FileManager.default.fileExists(atPath: a.path), "redo trashes again")
            actions.undoManager.undo()
            prefs.set(false, for: PrefKeys.confirmDelete)
            try expect(actions.confirmTrash([a, a]))
            let move = actions.rename(a, to: "x.png")
            try expectEqual(move?.to.lastPathComponent, "x.png")
            try expect(actions.rename(move!.to, to: "img2.png") == nil, "conflict reported, not overwritten")
            TextPrompt.override = { _ in "y.png" }
            try expectEqual(actions.promptRename(move!.to)?.to.lastPathComponent, "y.png")
            TextPrompt.override = { _ in nil }
            try expect(actions.promptRename(dir.appendingPathComponent("y.png")) == nil)
            TextPrompt.override = nil
            let sub = try FileOperations.newFolder(in: dir)
            try expectEqual(actions.copy([dir.appendingPathComponent("img2.png")], to: sub).count, 1)
            try expectEqual(actions.move([dir.appendingPathComponent("img3.png")], to: sub).count, 1)
            actions.undoManager.undo()
            try expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("img3.png").path))
            try expect(actions.trash([]).isEmpty)
            try expect(changes >= 8)
        }
        t("Tag store toggles and persists") {
            let defaults = testDefaults()
            let tags = TagStore(defaults: defaults)
            let a = URL(fileURLWithPath: "/a.jpg"), b = URL(fileURLWithPath: "/b.jpg")
            tags.toggle([a])
            try expect(tags.isTagged(a) && !tags.isTagged(b))
            tags.toggle([a, b])
            try expect(tags.isTagged(b), "mixed selection tags all")
            try expect(TagStore(defaults: defaults).isTagged(b))
            tags.toggle([a, b])
            try expect(!tags.isTagged(a) && !tags.isTagged(b))
            tags.toggle([a])
            tags.clear()
            try expect(tags.paths.isEmpty)
        }
    }

    static func modelTests(_ t: TestRunner) {
        t("Search criteria match name, extension, size, date and dimensions") {
            let dir = try Fixtures.folder(count: 3)
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try Fixtures.write(Fixtures.gradient(width: 40, height: 30), to: dir.appendingPathComponent("sub/big.jpg"), format: .jpeg)
            var c = FileSearchCriteria()
            try expectEqual(c.run(in: dir).count, 4)
            c.recursive = false
            try expectEqual(c.run(in: dir).count, 3)
            c.recursive = true
            c.extensions = FileSearchCriteria.parseExtensions(".JPG, png;tif")
            try expectEqual(c.extensions, ["jpg", "png", "tif"])
            c.extensions = ["jpg"]
            try expectEqual(c.run(in: dir).map(\.url.lastPathComponent), ["big.jpg"])
            c.extensions = []
            c.minWidth = 20
            try expectEqual(c.run(in: dir).count, 1)
            c.minWidth = nil
            c.nameContains = "IMG2"
            try expectEqual(c.run(in: dir).count, 1)
            c.nameContains = ""
            c.minBytes = 1
            c.maxBytes = 10
            try expect(c.run(in: dir).isEmpty)
            c.minBytes = nil
            c.maxBytes = nil
            c.modifiedAfter = Date().addingTimeInterval(3600)
            try expect(c.run(in: dir).isEmpty)
            var dims = FileSearchCriteria()
            dims.minHeight = 1
            try expect(!dims.matchesDimensions(dir.appendingPathComponent("missing.png")))
        }
        t("Browser model filters, sorts, tags and summarises") {
            let dir = try Fixtures.folder(count: 3)
            var model = BrowserModel()
            model.load(folder: dir)
            let tags = TagStore(defaults: testDefaults())
            try expectEqual(model.items(tags: tags).count, 3)
            model.filter = "*2.png"
            try expectEqual(model.items(tags: tags).map(\.url.lastPathComponent), ["img2.png"])
            model.filter = "IMG"
            try expectEqual(model.items(tags: tags).count, 3)
            model.filter = ""
            model.sort = .nameDescending
            try expectEqual(model.items(tags: tags).first?.url.lastPathComponent, "img3.png")
            tags.toggle([dir.appendingPathComponent("img1.png")])
            model.taggedOnly = true
            try expectEqual(model.items(tags: tags).count, 1)
            model.showResults([], title: "R")
            try expect(model.folder == nil && model.title == "R")
            let items = [FileEntry(url: URL(fileURLWithPath: "/a"), size: 1024), FileEntry(url: URL(fileURLWithPath: "/b"), size: 1024)]
            try expectEqual(BrowserModel.summary(items: items, selected: []), "2 images")
            try expectEqual(BrowserModel.summary(items: [items[0]], selected: items), "1 image  ·  2 selected (2.00 KB)")
            try expect(BrowserModel.matches("a.JPG", "*.jpg"))
            try expect(!BrowserModel.matches("a.png", "*.jpg"))
        }
        t("Folder tree lists subfolders lazily and reveals a path") {
            let dir = try tempDirectory()
            for path in ["b/inner", "a", "c.app", ".hidden"] {
                try FileManager.default.createDirectory(at: dir.appendingPathComponent(path), withIntermediateDirectories: true)
            }
            let node = FolderNode(title: "root", url: dir)
            try expectEqual(node.children.map(\.title), ["a", "b"], "hidden folders and packages are skipped")
            node.reload()
            try expectEqual(node.children.count, 2)
            let roots = FolderNode.roots()
            try expectEqual(roots.map(\.title), ["Favorites", "Locations"])
            try expect(roots[0].isHeader && !roots[0].children.isEmpty)
            let tree = FolderTreeController(roots: [FolderNode(title: "T", url: nil, children: [node])])
            var selected: URL?
            tree.onSelect = { selected = $0 }
            try expectEqual(tree.outlineView(tree.outline, numberOfChildrenOfItem: nil), 1)
            try expect(tree.outlineView(tree.outline, isGroupItem: tree.roots[0]))
            try expect(!tree.outlineView(tree.outline, shouldSelectItem: tree.roots[0]))
            try expect(tree.outlineView(tree.outline, isItemExpandable: node))
            try expect(tree.outlineView(tree.outline, child: 0, ofItem: node) is FolderNode)
            try expect(tree.outlineView(tree.outline, viewFor: nil, item: node) is NSTableCellView)
            try expect(tree.outlineView(tree.outline, viewFor: nil, item: tree.roots[0]) is NSTextField)
            tree.reveal(dir.appendingPathComponent("b/inner"))
            try expect(selected == nil, "revealing does not report a user selection")
            try expectEqual((tree.outline.item(atRow: tree.outline.selectedRow) as? FolderNode)?.title, "inner")
            tree.outlineViewSelectionDidChange(Notification(name: .init("x")))
            try expectEqual(selected?.lastPathComponent, "inner")
            tree.reveal(URL(fileURLWithPath: "/definitely/not/here"))
            try expect(FolderTreeController.isPrefix(dir, of: dir.appendingPathComponent("a").pathComponents))
        }
        t("Thumbnail cache generates, stores on disk and invalidates on change") {
            let dir = try Fixtures.folder(count: 1)
            let url = dir.appendingPathComponent("img1.png")
            try Fixtures.write(Fixtures.gradient(width: 400, height: 200), to: url)
            let cache = ThumbnailCache(directory: try tempDirectory())
            var result: CGImage?
            cache.thumbnail(for: url, maxPixel: 100) { result = $0 }
            waitUntil { result != nil }
            try expectEqual(result?.width, 100)
            try expect(cache.cached(url, maxPixel: 100) != nil)
            let key = ThumbnailCache.key(for: url, maxPixel: 100)
            try expect(cache.readDisk(key) != nil, "written to disk")
            cache.memory.removeAll()
            try expect(cache.load(url, key: key, maxPixel: 100) != nil)
            var hit: CGImage?
            cache.thumbnail(for: url, maxPixel: 100) { hit = $0 }
            try expect(hit != nil, "memory hits are synchronous")
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: url.path)
            try expect(ThumbnailCache.key(for: url, maxPixel: 100) != key, "a changed file gets a new key")
            cache.thumbnail(for: url, maxPixel: 50) { _ in }
            cache.cancel(url, maxPixel: 50)
            cache.finish("k", nil, operation: nil) { _ in }
            try expect(ThumbnailCache.generate(dir.appendingPathComponent("missing.png"), maxPixel: 10) == nil)
            try expect(ThumbnailCache.defaultDirectory()?.path.contains("Thumbnails") == true)
            cache.clear()
            try expect(cache.readDisk(key) == nil)
        }
    }

    static func browserTests(_ t: TestRunner) {
        t("Browser shows a folder, filters, sorts, resizes and tags") {
            let dir = try Fixtures.folder(count: 3)
            let browser = makeBrowser(dir)
            browser.show(folder: dir, select: dir.appendingPathComponent("img2.png"))
            try expectEqual(browser.items.count, 3)
            try expectEqual(browser.selectedURLs.map(\.lastPathComponent), ["img2.png"])
            try expect(browser.statusLabel.stringValue.contains("1 selected"))
            try expect(browser.window!.title.contains(dir.path))
            browser.topBar.filter.stringValue = "img3"
            browser.controlTextDidChange(Notification(name: .init("x")))
            try expectEqual(browser.items.count, 1)
            browser.topBar.filter.stringValue = ""
            browser.controlTextDidChange(Notification(name: .init("x")))
            browser.sortChanged(1)
            try expectEqual(browser.items.first?.url.lastPathComponent, "img3.png")
            try expectEqual(browser.selectedURLs.map(\.lastPathComponent), ["img2.png"], "selection kept across sort")
            browser.sizeChanged(100)
            try expectEqual((browser.grid.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize.width, 108)
            browser.toggleTag(nil)
            try expect(browser.tags.isTagged(dir.appendingPathComponent("img2.png")))
            browser.taggedOnlyChanged(true)
            try expectEqual(browser.items.count, 1)
            browser.taggedOnlyChanged(false)
            browser.topBar.layout()
            browser.window?.contentView?.layout()
            try expect(browser.windowWillReturnUndoManager(browser.window!) === browser.undo)
        }
        t("Browser grid items load thumbnails and report selection") {
            let dir = try Fixtures.folder(count: 2)
            let browser = makeBrowser(dir)
            browser.show(folder: dir, select: nil)
            let item = browser.collectionView(browser.grid, itemForRepresentedObjectAt: IndexPath(item: 0, section: 0)) as! ThumbnailItem
            waitUntil { item.thumbnail.image != nil }
            try expect(item.thumbnail.image != nil)
            try expectEqual(item.label.stringValue, "img1.png")
            item.isSelected = true
            item.viewDidLayout()
            item.setThumbnail(nil, for: dir)
            browser.collectionView(browser.grid, didEndDisplaying: item, forRepresentedObjectAt: IndexPath(item: 0, section: 0))
            try expectEqual(browser.collectionView(browser.grid, numberOfItemsInSection: 0), 2)
            browser.grid.selectionIndexPaths = [IndexPath(item: 1, section: 0)]
            browser.collectionView(browser.grid, didSelectItemsAt: [])
            MetadataPanelController.shared.showWindow(nil)
            browser.collectionView(browser.grid, didDeselectItemsAt: [])
            MetadataPanelController.shared.close()
            try expectEqual(browser.selectedEntries.count, 1)
        }
        t("Browser file actions: open, rename, trash with undo, copy and paste, new folder") {
            let dir = try Fixtures.folder(count: 3)
            let browser = makeBrowser(dir)
            var opened: [URL] = []
            var batched: [URL] = []
            browser.onOpen = { opened = $0 }
            browser.onBatch = { batched = $0 }
            browser.show(folder: dir, select: dir.appendingPathComponent("img1.png"))
            browser.openSelectedImages(nil)
            try expectEqual(opened.map(\.lastPathComponent), ["img1.png"])
            browser.grid.onOpen?()
            browser.showBatchConversion(nil)
            try expectEqual(batched.count, 1)
            TextPrompt.override = { _ in "first.png" }
            browser.renameFile(nil)
            TextPrompt.override = nil
            try expectEqual(browser.selectedURLs.map(\.lastPathComponent), ["first.png"])
            browser.moveToTrash(nil)
            try expectEqual(browser.items.count, 2)
            browser.undo.undo()
            try expectEqual(browser.items.count, 3, "undo restores the file")
            browser.grid.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
            browser.copy(nil)
            browser.paste(nil)
            try expectEqual(browser.items.count, 4)
            browser.newFolder(nil)
            try expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("untitled folder").path))
            browser.copyFilePath(nil)
            browser.reloadImage(nil)
            browser.showImageInfo(nil)
            browser.showMetadata(nil)
            MetadataPanelController.shared.close()
            browser.grid.selectionIndexPaths = []
            browser.startSlideshow(nil)
            try expectEqual(opened.count, 4, "slideshow over everything when nothing is selected")
            browser.showBatchConversion(nil)
            try expectEqual(batched.count, 4)
            NSPasteboard.general.clearContents()
            browser.paste(nil)
        }
        t("Browser search shows results; context menu and validation") {
            let dir = try Fixtures.folder(count: 3)
            let browser = makeBrowser(dir)
            browser.show(folder: dir, select: nil)
            var criteria = FileSearchCriteria()
            criteria.nameContains = "img3"
            var done = false
            browser.runSearch(criteria, in: dir) { done = true }
            waitUntil { done }
            try expectEqual(browser.items.count, 1)
            try expect(browser.model.title.contains("Search results"))
            browser.refresh()
            browser.showFileSearch(nil)
            let dialog = browser.activeDialog as? FileSearchDialog
            dialog?.setDays(2)
            try expect(dialog?.criteria.modifiedAfter != nil)
            dialog?.setDays(0)
            dialog?.form.cancel(nil)
            let menu = browser.contextMenu()
            try expect(menu.items.contains { $0.title == "Move to Trash" } && menu.items.contains { $0.isSeparatorItem })
            try expect(!BrowserValidation.enabled("moveToTrash:", hasSelection: false, hasFolder: true, hasItems: true))
            try expect(!BrowserValidation.enabled("newFolder:", hasSelection: true, hasFolder: false, hasItems: true))
            try expect(!BrowserValidation.enabled("startSlideshow:", hasSelection: true, hasFolder: true, hasItems: false))
            try expect(BrowserValidation.enabled("showPreferences:", hasSelection: false, hasFolder: false, hasItems: false))
            let item = NSMenuItem(title: "", action: Selector(("moveToTrash:")), keyEquivalent: "")
            try expect(!browser.validateMenuItem(item))
            let text = FileSearchDialog.text { _ in }
            text.stringValue = "x"
            text.sendAction(text.action, to: text.target)
        }
        t("Select to open previews a single selection when enabled") {
            let dir = try Fixtures.folder(count: 3)
            let browser = makeBrowser(dir)
            var opened: [[URL]] = []
            browser.onOpen = { opened.append($0) }
            browser.show(folder: dir, select: nil)
            browser.grid.selectionIndexPaths = [IndexPath(item: 1, section: 0)]
            browser.collectionView(browser.grid, didSelectItemsAt: [])
            try expect(opened.isEmpty, "off by default: double-click opens")
            browser.prefs.set(true, for: PrefKeys.openOnSelect)
            browser.collectionView(browser.grid, didSelectItemsAt: [])
            try expectEqual(opened.last?.map(\.lastPathComponent), ["img2.png"])
            try expect(browser.window?.firstResponder === browser.grid, "focus stays in the grid")
            browser.grid.selectionIndexPaths = [IndexPath(item: 0, section: 0), IndexPath(item: 2, section: 0)]
            browser.collectionView(browser.grid, didSelectItemsAt: [])
            try expectEqual(opened.count, 1, "multi-selection does not open")
            browser.window?.orderOut(nil)
        }
        t("Grid opens on double-click and Return; right-click selects") {
            let dir = try Fixtures.folder(count: 2)
            let browser = makeBrowser(dir)
            browser.show(folder: dir, select: nil)
            var opens = 0
            browser.grid.onOpen = { opens += 1 }
            let window = browser.window!
            let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
            browser.grid.keyDown(with: key)
            try expectEqual(opens, 1)
            let other = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                         characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
            browser.grid.keyDown(with: other)
            browser.grid.layoutSubtreeIfNeeded()
            let frame = browser.grid.frameForItem(at: 0)
            let location = browser.grid.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
            let right = NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            try expect(browser.grid.menu(for: right) != nil)
            let double = NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                            context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
            browser.grid.mouseDown(with: double)
            try expectEqual(opens, 2)
            window.orderOut(nil)
        }
    }

    static func viewerFileTests(_ t: TestRunner) {
        t("Viewer trashes, renames and tags the current file") {
            let dir = try Fixtures.folder(count: 3)
            let viewer = makeViewer()
            viewer.open([dir.appendingPathComponent("img2.png")])
            waitUntil { viewer.imageDocument != nil }
            viewer.moveToTrash(nil)
            waitUntil { viewer.imageDocument?.info.url.lastPathComponent == "img3.png" }
            try expectEqual(viewer.navigator.positionText, "2/2", "shows the next file")
            let undo = viewer.windowWillReturnUndoManager(viewer.window!)
            try expect(undo === viewer.fileUndo && undo?.canUndo == true, "Edit > Undo reaches the trash")
            undo?.undo()
            waitUntil { viewer.imageDocument?.info.url.lastPathComponent == "img2.png" }
            try expectEqual(viewer.navigator.positionText, "2/3", "the restored file is back and shown")
            undo?.redo()
            waitUntil { viewer.imageDocument?.info.url.lastPathComponent == "img3.png" }
            TextPrompt.override = { _ in "zzz.png" }
            viewer.renameFile(nil)
            TextPrompt.override = nil
            waitUntil { viewer.imageDocument?.info.url.lastPathComponent == "zzz.png" }
            viewer.toggleTag(nil)
            try expect(viewer.statusBar.fields.last == "Tagged")
            viewer.toggleTag(nil)
            viewer.copyFilePath(nil)
            try expectEqual(NSPasteboard.general.string(forType: .string).map { URL(fileURLWithPath: $0).canonical }, dir.appendingPathComponent("zzz.png").canonical)
            viewer.moveToTrash(nil)
            viewer.moveToTrash(nil)
            waitUntil { viewer.navigator.isEmpty }
            try expect(viewer.imageDocument == nil)
            viewer.moveToTrash(nil)
            viewer.refreshFolder(selecting: nil)
        }
        t("App delegate opens the browser on the viewer's folder") {
            let dir = try Fixtures.folder(count: 2)
            let delegate = AppDelegate()
            delegate.open([dir.appendingPathComponent("img2.png")])
            waitUntil { delegate.windows.viewers.first?.imageDocument != nil }
            delegate.showThumbnails(nil)
            try expectEqual(delegate.browser.selectedURLs.map(\.lastPathComponent), ["img2.png"])
            delegate.browser.onOpen?([dir.appendingPathComponent("img1.png")])
            delegate.browser.onBatch?([])
            delegate.browser.close()
            delegate.windows.viewers.forEach { $0.close() }
        }
    }
}
