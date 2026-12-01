import Cocoa

enum DuplicateTests {
    /// Folder with: a.png and a-copy.png (identical bytes), b.png (resized copy of a: similar), c.png (different).
    static func folder() throws -> URL {
        let dir = try tempDirectory()
        let photo = Fixtures.gradient(width: 64, height: 48)
        try Fixtures.write(photo, to: dir.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: dir.appendingPathComponent("a.png"), to: dir.appendingPathComponent("a-copy.png"))
        try Fixtures.write(ImageOps.resize(photo, width: 32, height: 24, filter: .lanczos)!, to: dir.appendingPathComponent("b.png"))
        try Fixtures.write(ImageOps.rotate180(photo)!, to: dir.appendingPathComponent("c.png"))
        return dir
    }

    static func entries(_ dir: URL) -> [FileEntry] {
        FolderScanner.entries(in: dir, recursive: false, filter: ImageDecoder.isReadableExtension)
    }

    static func run(_ t: TestRunner) {
        t("Exact duplicates are grouped by content hash") {
            let dir = try folder()
            let groups = DuplicateFinder.exact(entries(dir))
            try expectEqual(groups.count, 1)
            try expectEqual(groups[0].files.map(\.url.lastPathComponent), ["a-copy.png", "a.png"])
            try expectEqual(groups[0].kind, .exact)
            try expect(DuplicateFinder.sha256(dir.appendingPathComponent("missing")) == nil)
            try expect(DuplicateFinder.exact(entries(dir), cancelled: { true }).isEmpty)
        }
        t("Similar images are grouped by perceptual hash distance") {
            let dir = try folder()
            let a = DuplicateFinder.dHash(dir.appendingPathComponent("a.png"))!
            let b = DuplicateFinder.dHash(dir.appendingPathComponent("b.png"))!
            let c = DuplicateFinder.dHash(dir.appendingPathComponent("c.png"))!
            try expect(DuplicateFinder.distance(a, b) <= 4, "resized copy is close")
            try expect(DuplicateFinder.distance(a, c) > 10, "rotated picture is far")
            var progressed = 0
            let groups = DuplicateFinder.similar(entries(dir), threshold: 6, progress: { progressed = $0 })
            try expectEqual(groups.count, 1)
            try expectEqual(groups[0].files.map(\.url.lastPathComponent), ["a-copy.png", "a.png", "b.png"])
            try expectEqual(progressed, 4)
            try expect(DuplicateFinder.dHash(dir.appendingPathComponent("none.png")) == nil)
            try expectEqual(DuplicateFinder.cluster([0, 1, 0xFF, 3], threshold: 1).map { $0 }, [[0, 1, 3]])
        }
        t("Results mark all but the best file and drop removed files") {
            let dir = try folder()
            var results = DuplicateResults(groups: DuplicateFinder.similar(entries(dir), threshold: 6))
            try expectEqual(results.rows.count, 4)
            results.markAllButBest()
            try expectEqual(results.marked.count, 2)
            try expect(!results.isMarked(dir.appendingPathComponent("b.png")) || !results.isMarked(dir.appendingPathComponent("a.png")))
            try expect(results.isMarked(dir.appendingPathComponent("b.png")), "the smaller image is marked")
            results.toggle(dir.appendingPathComponent("b.png"))
            try expect(!results.isMarked(dir.appendingPathComponent("b.png")))
            results.toggle(dir.appendingPathComponent("b.png"))
            try expect(results.summary.contains("2 marked"))
            try FileManager.default.removeItem(at: dir.appendingPathComponent("b.png"))
            try FileManager.default.removeItem(at: dir.appendingPathComponent("a-copy.png"))
            results.removeMissing()
            try expect(results.groups.isEmpty && results.marked.isEmpty)
            results.clearMarks()
        }
        t("Duplicate window finds, marks, trashes with undo and opens") {
            let dir = try folder()
            let finder = DuplicateFinderWindowController(prefs: Preferences(defaults: testDefaults()))
            var opened: [URL] = []
            finder.onOpen = { opened = $0 }
            finder.find()
            finder.setFolder(dir)
            var done = false
            finder.find { done = true }
            waitUntil { done }
            try expectEqual(finder.numberOfRows(in: finder.table), 3)
            try expect(finder.tableView(finder.table, isGroupRow: 0) && !finder.tableView(finder.table, isGroupRow: 1))
            try expect(finder.groupTitle(0).contains("identical"))
            try expect(finder.tableView(finder.table, viewFor: nil, row: 0) is NSTableCellView)
            try expect(!finder.tableView(finder.table, shouldSelectRow: 0) && finder.tableView(finder.table, shouldSelectRow: 1))
            try expect(finder.tableView(finder.table, heightOfRow: 0) > finder.tableView(finder.table, heightOfRow: 1))
            try expect(!finder.toleranceSlider.isEnabled && !finder.trashButton.isEnabled && !finder.openButton.isEnabled)
            let markColumn = finder.table.tableColumns[0]
            let box = finder.tableView(finder.table, viewFor: markColumn, row: 1) as! NSButton
            finder.toggleMark(box)
            try expectEqual(finder.results.marked.count, 1)
            try expect(finder.trashButton.isEnabled && finder.statusLabel.stringValue.contains("to free"))
            try expect(finder.cellText(finder.results.groups[0].files[0], column: "info").contains("64 x 48"))
            try expect(finder.tableView(finder.table, viewFor: finder.table.tableColumns[3], row: 1) is NSTableCellView)
            try expectEqual(finder.cellText(finder.results.groups[0].files[0], column: "folder"), "(search folder)")
            try expectEqual(finder.relativeFolder(dir.appendingPathComponent("sub/x.png")), "sub")
            try expectEqual(finder.relativeFolder(URL(fileURLWithPath: "/elsewhere/x.png")), "/elsewhere")
            finder.clearMarks()
            finder.markAllButBest()
            finder.trashMarked()
            try expectEqual(finder.results.groups.count, 0, "the group is resolved once a copy is gone")
            finder.fileActions.undoManager.undo()
            try expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("a-copy.png").path))
            finder.show(DuplicateResults(groups: DuplicateFinder.exact(entries(dir))))
            finder.table.selectRowIndexes([1], byExtendingSelection: false)
            finder.tableViewSelectionDidChange(Notification(name: .init("x")))
            try expect(finder.preview.image != nil && finder.previewPlaceholder.isHidden && finder.openButton.isEnabled)
            try expect(finder.previewCaption.stringValue.contains(".png") && finder.caption(at: 0).isEmpty)
            finder.toggleSelectedMarks()
            try expectEqual(finder.results.marked.count, 1)
            finder.table.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                         characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!)
            try expectEqual(finder.results.marked.count, 0)
            finder.openSelected()
            try expectEqual(opened.count, 1)
            finder.doubleClicked()
            try expect(finder.row(at: 0) == nil && finder.row(at: 99) == nil)
            finder.setMode(.similar)
            try expect(finder.toleranceSlider.isEnabled)
            done = false
            finder.find { done = true }
            try expectEqual(finder.findButton.title, "Stop")
            finder.findOrStop()
            waitUntil { done }
            try expectEqual(finder.findButton.title, "Find")
            try expect(!finder.isSearching)
            try expectEqual(DuplicateFinderWindowController.search([], mode: .similar, threshold: 3) { false }.count, 0)
        }
        t("App delegate opens the duplicate finder on the current folder") {
            let dir = try Fixtures.folder(count: 1)
            let delegate = AppDelegate()
            delegate.open([dir.appendingPathComponent("img1.png")])
            waitUntil { delegate.windows.viewers.first?.imageDocument != nil }
            delegate.showDuplicateFinder(nil)
            try expectEqual(delegate.duplicates.folder?.canonical, dir.canonical)
            delegate.duplicates.onOpen?([])
            delegate.findDuplicatesNow(nil)
            waitUntil { !delegate.duplicates.isSearching }
            delegate.duplicates.close()
            delegate.windows.viewers.forEach { $0.close() }
        }
    }
}
