import Cocoa
import ImageCaptureCore

enum PrintScanTests {
    static let a4 = CGSize(width: 595, height: 842)

    static func item(_ w: Int, _ h: Int) -> PrintItem {
        PrintItem.image(Fixtures.solid(width: w, height: h, rgba: [255, 0, 0, 255]), name: "red.png")
    }

    static func run(_ t: TestRunner) {
        printTests(t)
        scanTests(t)
    }

    static func printTests(_ t: TestRunner) {
        t("Print view fits each image on its own page, centred") {
            try expectEqual(ImagePrintView.fit(CGSize(width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 100, height: 100)),
                            CGRect(x: 0, y: 25, width: 100, height: 50))
            let info = NSPrintInfo()
            info.paperSize = CGSize(width: 200, height: 100)
            info.leftMargin = 0; info.rightMargin = 0; info.topMargin = 0; info.bottomMargin = 0
            let view = ImagePrintView(items: [item(200, 100), item(10, 10)], printInfo: info)
            var range = NSRange()
            try expect(view.knowsPageRange(&range))
            try expectEqual(range, NSRange(location: 1, length: 2))
            try expect(view.isFlipped)
            try expectEqual(view.rectForPage(2), NSRect(x: 0, y: 100, width: 200, height: 100))
            let rect = view.rectForPage(1)
            let rep = view.bitmapImageRepForCachingDisplay(in: rect)!
            view.cacheDisplay(in: rect, to: rep)
            let center = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)!.usingColorSpace(.sRGB)!
            try expect(center.redComponent > 0.9 && center.greenComponent < 0.3, "\(center)")
            let broken = PrintItem(name: "broken", pixelSize: CGSize(width: 10, height: 10)) { _ in nil }
            ImagePrintView(items: [broken], printInfo: info).cacheDisplay(in: rect, to: rep)
        }
        t("Printing goes through the system print operation, one page per image") {
            let operation = ImagePrinter.operation((1...3).map { _ in item(40, 30) })
            try expectEqual(operation.jobTitle, "3 images")
            try expect(operation.showsPrintPanel)
            try expect(operation.printPanel.options.contains(.showsPreview))
            try expectEqual(operation.printInfo.orientation, .landscape, "wide image prints landscape")
            try expectEqual(ImagePrinter.operation([item(30, 40)]).printInfo.orientation, .portrait)
            let out = try tempDirectory().appendingPathComponent("print.pdf")
            operation.printInfo.jobDisposition = .save
            operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            try expect(operation.run())
            try expectEqual(MultipageWriter.pageCount(out), 3)
            ImagePrinter.run([], in: nil)
        }
        t("Viewer prints the selection or image; browser prints files") {
            let dir = try Fixtures.folder(count: 2)
            let viewer = makeViewer()
            viewer.open([dir.appendingPathComponent("img1.png")])
            waitUntil { viewer.imageDocument != nil }
            try expectEqual(viewer.printItems().first?.pixelSize, CGSize(width: 5, height: 3))
            viewer.canvas.selectionTool.set(CGRect(x: 0, y: 0, width: 2, height: 2))
            try expectEqual(viewer.printItems().first?.pixelSize, CGSize(width: 2, height: 2), "selection only")
            try expect(makeViewer().printItems().isEmpty)
            makeViewer().printImages(nil)
            let browser = makeBrowser(dir)
            browser.show(folder: dir, select: nil)
            let items = browser.printItems()
            try expectEqual(items.count, 2)
            try expect(items.first?.load(10) != nil, "files decode on demand")
            try expect(PrintItem.file(dir.appendingPathComponent("missing.png")) == nil)
        }
    }

    static func scanTests(_ t: TestRunner) {
        t("Multipage writer builds PDF and TIFF documents") {
            let dir = try Fixtures.folder(count: 3)
            let pages = (1...3).map { dir.appendingPathComponent("img\($0).png") }
            let pdf = dir.appendingPathComponent("out.pdf")
            try MultipageWriter.write(pages, to: pdf, format: .pdf)
            try expectEqual(MultipageWriter.pageCount(pdf), 3)
            let tiff = dir.appendingPathComponent("out.tif")
            try MultipageWriter.write(pages, to: tiff, format: .tiff)
            try expectEqual(MultipageWriter.pageCount(tiff), 3)
            try expect((try? MultipageWriter.write([], to: pdf, format: .pdf)) == nil)
            try expectEqual(MultipageWriter.pageSize(try ImageDecoder.info(for: pages[0])), CGSize(width: 5, height: 3))
            try expectEqual(MultipageWriter.Format.tiff.fileExtension, "tif")
            try expectEqual(MultipageWriter.Format.pdf.title, "Multipage PDF")
            try expect((try? MultipageWriter.write([dir.appendingPathComponent("x.png")], to: tiff, format: .tiff)) == nil)
        }
        t("Scan session collects, reorders and combines pages") {
            let dir = try Fixtures.folder(count: 3)
            let session = ScanSession(folder: try tempDirectory())
            var changes = 0
            session.onChange = { changes += 1 }
            (1...3).forEach { session.add(dir.appendingPathComponent("img\($0).png")) }
            session.move(from: 0, by: 1)
            try expectEqual(session.pages.first?.lastPathComponent, "img2.png")
            session.move(from: 0, by: -1)
            session.remove(at: 2)
            session.remove(at: 9)
            try expectEqual(session.pages.count, 2)
            let date = Date(timeIntervalSince1970: 0)
            try expect(session.documentURL(.pdf, now: date).lastPathComponent.hasPrefix("Scan 19"))
            let output = try session.combine(.pdf)
            try expectEqual(MultipageWriter.pageCount(output), 2)
            session.clear()
            try expect(session.pages.isEmpty && changes == 6)
            try expect(ScanSession.defaultFolder().path.hasSuffix("Pictures/Scans"))
        }
        t("Scan window lists scanners, collects scans and combines them") {
            let dir = try Fixtures.folder(count: 2)
            let window = ScanWindowController(session: ScanSession(folder: try tempDirectory()))
            var opened: [URL] = []
            window.onOpen = { opened += $0 }
            try expect(window.statusLabel.stringValue.contains("Looking for scanners"))
            try expect(!window.devicePopup.isEnabled)
            try expect(window.scannerView.isHidden && !window.placeholder.isHidden, "placeholder until a scanner appears")
            window.received(dir.appendingPathComponent("img1.png"), error: nil)
            window.scannerDeviceView(window.scannerView, didScanTo: dir.appendingPathComponent("img2.png"), error: nil)
            try expectEqual(window.numberOfRows(in: window.table), 2)
            try expectEqual(opened.count, 2, "each scan opens in the viewer")
            window.openScansInViewer = false
            window.received(nil, error: nil)
            window.received(nil, error: ImageError.noImage("scanner"))
            try expect(window.tableView(window.table, viewFor: nil, row: 0) is NSTableCellView)
            window.table.selectRowIndexes([0], byExtendingSelection: false)
            window.moveSelected(by: 1)
            try expectEqual(window.session.pages.first?.lastPathComponent, "img2.png")
            window.table.selectRowIndexes([0], byExtendingSelection: false)
            window.openSelected()
            window.doubleClicked()
            try expectEqual(opened.last?.lastPathComponent, "img2.png")
            let combined = window.combine(.tiff)
            try expectEqual(combined.map(MultipageWriter.pageCount), 2)
            window.table.selectRowIndexes([0], byExtendingSelection: false)
            window.removeSelected()
            try expectEqual(window.session.pages.count, 1)
            window.table.deselectAll(nil)
            window.moveSelected(by: 1)
            let folder = try tempDirectory()
            window.setFolder(folder)
            try expectEqual(window.scannerView.downloadsDirectory, folder)
            window.selectScanner(at: 0)
            window.session.clear()
            try expect(window.combine(.pdf) == nil)
            window.startBrowsing()
            window.showWindow(nil)
            window.deviceBrowser(window.browser, didRemove: ICDevice(), moreGoing: false)
            window.close()
            try expectEqual(ScanText.status(scannerCount: 2), "2 scanner(s) found.")
            window.window?.contentView?.layout()
        }
        t("App delegate opens the scanner window") {
            let delegate = AppDelegate()
            delegate.showScanner(nil)
            try expect(delegate.scanner.window?.isVisible == true)
            delegate.scanner.onOpen?([])
            delegate.scanner.close()
        }
    }
}
