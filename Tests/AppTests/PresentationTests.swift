import Cocoa
import ImageIO

enum PresentationTests {
    static func sampleJPEG() throws -> URL {
        let dir = try tempDirectory()
        let props: [String: Any] = [
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifFNumber as String: 5.6, kCGImagePropertyExifExposureTime as String: 0.004,
                kCGImagePropertyExifISOSpeedRatings as String: [200], kCGImagePropertyExifFocalLength as String: 35,
                kCGImagePropertyExifDateTimeOriginal as String: "2025:01:02 03:04:05", kCGImagePropertyExifFlash as String: 1,
                kCGImagePropertyExifLensModel as String: "Test Lens", kCGImagePropertyExifUserComment as String: "note"
            ],
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFModel as String: "Camera One", kCGImagePropertyTIFFMake as String: "Acme",
                                                      kCGImagePropertyTIFFArtist as String: "Me"],
            kCGImagePropertyGPSDictionary as String: [kCGImagePropertyGPSLatitude as String: 52.5, kCGImagePropertyGPSLatitudeRef as String: "S",
                                                     kCGImagePropertyGPSLongitude as String: 21.0, kCGImagePropertyGPSLongitudeRef as String: "W",
                                                     kCGImagePropertyGPSAltitude as String: 100],
            kCGImagePropertyIPTCDictionary as String: [kCGImagePropertyIPTCKeywords as String: ["a", "b"]]
        ]
        return try Fixtures.write(Fixtures.gradient(width: 30, height: 20), to: dir.appendingPathComponent("photo.jpg"), format: .jpeg, properties: props)
    }

    static func allSubviews(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(allSubviews)
    }

    static func run(_ t: TestRunner) {
        t("Metadata reader labels and formats camera fields") {
            let info = try ImageDecoder.info(for: try sampleJPEG())
            let entries = MetadataReader.entries(for: info, xmp: [("dc:creator", "Me")])
            func value(_ key: String) -> String? { entries.first { $0.key == key }?.value }
            try expectEqual(value("Aperture"), "f/5.6")
            try expectEqual(value("Exposure Time"), "1/250 s")
            try expectEqual(value("ISO"), "200")
            try expectEqual(value("Focal Length"), "35 mm")
            try expectEqual(value("Flash"), "Fired")
            try expectEqual(value("Model"), "Camera One")
            try expectEqual(value("Latitude"), "52.500000° S")
            try expectEqual(value("Longitude"), "21.000000° W")
            try expectEqual(value("Dimensions"), "30 x 20 pixels")
            try expectEqual(value("Aspect Ratio"), "3:2 (1.500)")
            try expectEqual(value("Keywords"), "a, b")
            try expectEqual(value("dc:creator"), "Me")
            try expect(entries.contains { $0.section == .otherExif && $0.key == "UserComment" })
            try expect(entries.contains { $0.section == .software && $0.key == "Artist" })
            try expect(entries.contains { $0.section == .color })
        }
        t("Metadata formatting helpers") {
            try expectEqual(MetadataFormat.exposure(2), "2 s")
            try expectEqual(MetadataFormat.exposure(0.5), "1/2 s")
            try expectEqual(MetadataFormat.flash(16), "Did not fire")
            try expectEqual(MetadataFormat.aspectRatio(0, 0), "-")
            try expectEqual(MetadataFormat.describe([1, 2.5]), "1, 2.5")
            try expectEqual(MetadataFormat.value(-0.7, for: kCGImagePropertyExifExposureBiasValue as String), "-0.7 EV")
            try expectEqual(MetadataFormat.value(50, for: kCGImagePropertyExifFocalLenIn35mmFilm as String), "50 mm")
            try expectEqual(MetadataFormat.date(nil), "-")
            try expect(GPSCoordinate(gps: [:]) == nil)
            try expectEqual(GPSCoordinate(gps: [kCGImagePropertyGPSLatitude as String: 1, kCGImagePropertyGPSLongitude as String: 2]), GPSCoordinate(latitude: 1, longitude: 2))
            try expect(MetadataReader.gps([:]).isEmpty)
            let info = try ImageDecoder.info(for: try sampleJPEG())
            try expectEqual(MetadataSummary.shortLine(info.properties), "Camera One  ·  f/5.6  ·  1/250 s  ·  ISO 200  ·  35 mm")
            try expect(MetadataFormat.printSize(info).contains("cm"))
            try expect(MetadataReader.xmp(at: URL(fileURLWithPath: "/nonexistent.jpg")).isEmpty)
        }
        t("Metadata table filters by scope and search, and copies text") {
            let entries = [MetadataEntry(section: .general, key: "File Name", value: "a.jpg"),
                           MetadataEntry(section: .exposure, key: "ISO", value: "200")]
            var model = MetadataTableModel(entries: entries)
            try expectEqual(model.rows.count, 4)
            model.scope = .information
            try expectEqual(model.rows, [.header(.general), .entry(entries[0])])
            model.scope = .metadata
            try expectEqual(model.rows, [.header(.exposure), .entry(entries[1])])
            model.scope = .all
            model.query = "iso"
            try expectEqual(model.rows.count, 2)
            try expectEqual(MetadataTableModel.text(model.rows), "[Exposure]\nISO: 200")
        }
        t("Metadata panel shows, filters, copies and follows the viewer") {
            let url = try sampleJPEG()
            let panel = MetadataPanelController()
            panel.show(info: try ImageDecoder.info(for: url), scope: .information)
            try expect(panel.window!.title.contains("photo.jpg"))
            try expect(panel.numberOfRows(in: panel.table) > 10)
            try expect(panel.tableView(panel.table, isGroupRow: 0))
            try expect(!panel.tableView(panel.table, isGroupRow: 1))
            try expectEqual(panel.cellText(row: 0, column: "key"), "General")
            try expectEqual(panel.cellText(row: 1, column: "key"), "File Name")
            try expectEqual(panel.cellText(row: 1, column: "value"), "photo.jpg")
            try expect(panel.tableView(panel.table, viewFor: nil, row: 1) is NSTableCellView)
            panel.scopeControl.selectedSegment = 2
            panel.scopeChanged(panel.scopeControl)
            try expectEqual(panel.cellText(row: 0, column: "key"), "Camera")
            panel.search.stringValue = "aperture"
            panel.controlTextDidChange(Notification(name: .init("x")))
            try expectEqual(panel.numberOfRows(in: panel.table), 2)
            panel.copyAll(nil)
            try expect(NSPasteboard.general.string(forType: .string)?.contains("f/5.6") == true)
            panel.table.selectRowIndexes([1], byExtendingSelection: false)
            panel.copy(nil)
            try expectEqual(NSPasteboard.general.string(forType: .string), "Aperture: f/5.6")
            let viewer = makeViewer()
            viewer.open([url])
            waitUntil { viewer.imageDocument != nil }
            panel.update(info: nil)
            panel.imageChanged(Notification(name: ViewerWindowController.imageDidChange, object: viewer))
            try expectEqual(panel.currentURL?.lastPathComponent, "photo.jpg")
            viewer.showImageInfo(nil)
            viewer.showMetadata(nil)
            MetadataPanelController.shared.close()
            panel.close()
        }
        t("Slideshow plan, transitions and overlay text") {
            let plan = SlideshowPlan(interval: 3, loop: false, shuffle: false)
            try expectEqual(plan.nextStep(isAtEnd: false), .next)
            try expect(plan.nextStep(isAtEnd: true) == nil)
            try expectEqual(SlideshowPlan(interval: 3, loop: true, shuffle: false).nextStep(isAtEnd: true), .next)
            try expectEqual(SlideshowPlan(interval: 3, loop: false, shuffle: true).nextStep(isAtEnd: true), .random)
            try expect(SlideTransition.none.animation(forward: true) == nil)
            try expectEqual(SlideTransition.slide.animation(forward: false)?.subtype, .fromLeft)
            try expectEqual(SlideTransition.fade.animation(forward: true)?.type, .fade)
            let info = try ImageDecoder.info(for: try sampleJPEG())
            try expectEqual(OverlayFormatter.text(mode: .none, info: info, position: "1/2", zoomPercent: 100), "")
            try expectEqual(OverlayFormatter.text(mode: .filename, info: info, position: "1/2", zoomPercent: 100), "photo.jpg   1/2")
            let details = OverlayFormatter.text(mode: .details, info: info, position: "1/2", zoomPercent: 50)
            try expect(details.contains("30 x 20") && details.contains("f/5.6"))
        }
        t("Full screen moves the canvas and back; slideshow advances and stops") {
            let dir = try Fixtures.folder(count: 3)
            let viewer = makeViewer { prefs in
                prefs.set(false, for: PrefKeys.slideshowLoop)
                prefs.set("details", for: PrefKeys.fullscreenOverlay)
            }
            viewer.open([dir.appendingPathComponent("img2.png")])
            waitUntil { viewer.imageDocument != nil }
            viewer.toggleFullScreenView(nil)
            try expect(viewer.fullscreen.isActive)
            try expect(viewer.canvas.window === viewer.fullscreen.window)
            try expect(!viewer.fullscreen.overlay.isHidden)
            viewer.fullscreen.window?.contentView?.layout()
            viewer.fullscreen.window?.cancelOperation(nil)
            try expect(!viewer.fullscreen.isActive)
            try expect(viewer.canvas.window === viewer.window)
            viewer.startSlideshow(nil)
            try expect(viewer.fullscreen.isSlideshowRunning)
            viewer.fullscreen.advance()
            waitUntil { viewer.navigator.positionText == "3/3" && viewer.imageDocument?.pixelWidth == 7 }
            viewer.fullscreen.advance()
            try expect(!viewer.fullscreen.isActive, "show ends after the last image without looping")
            viewer.fullscreen.exit()
            let keyWindow = FullscreenWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
            var exited = 0
            keyWindow.onExit = { exited += 1 }
            let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                       characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
            keyWindow.keyDown(with: esc)
            try expectEqual(exited, 1)
            try expect(keyWindow.canBecomeKey && keyWindow.canBecomeMain)
        }
    }
}
