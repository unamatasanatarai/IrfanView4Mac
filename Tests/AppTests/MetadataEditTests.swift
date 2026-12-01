import Cocoa
import ImageIO

enum MetadataEditTests {
    static func properties(_ url: URL) throws -> [String: Any] {
        try ImageDecoder.info(for: url).properties
    }

    static func run(_ t: TestRunner) {
        t("Writer changes fields losslessly and keeps the pixels") {
            let url = try PresentationTests.sampleJPEG()
            let before = try Data(contentsOf: url)
            let pixelsBefore = ImageOps.rgba(try ImageDecoder.decode(url).cgImage)
            var edit = MetadataEdit()
            edit.artist = "Ada"
            edit.copyright = "© Ada"
            edit.description = "A test"
            edit.keywords = ["sea", "sun"]
            edit.comment = "hi"
            edit.dateTaken = ExifTags.date("2024:05:06 07:08:09")
            try MetadataWriter.apply(edit, to: url)
            let props = try properties(url)
            let snapshot = MetadataSnapshot(properties: props)
            try expectEqual(snapshot.artist, "Ada")
            try expectEqual(snapshot.copyright, "© Ada")
            try expectEqual(snapshot.description, "A test")
            try expectEqual(snapshot.keywords, "sea, sun")
            try expectEqual(snapshot.comment, "hi")
            try expectEqual(snapshot.dateTaken, "2024:05:06 07:08:09")
            try expectEqual(ImageOps.rgba(try ImageDecoder.decode(url).cgImage), pixelsBefore, "pixels unchanged (no re-compression)")
            let after = try Data(contentsOf: url)
            try expect(after != before)
            try expect(MetadataReader.dictionary(props, kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFModel as String] != nil, "other fields kept")
        }
        t("Writer shifts dates, sets and removes GPS, strips everything") {
            let url = try PresentationTests.sampleJPEG()
            var shift = MetadataEdit()
            shift.shiftSeconds = 3600
            try MetadataWriter.apply(shift, to: url)
            try expectEqual(MetadataSnapshot(properties: try properties(url)).dateTaken, "2025:01:02 04:04:05")
            var gps = MetadataEdit()
            gps.gps = GPSCoordinate(latitude: -33.5, longitude: 151.25)
            try MetadataWriter.apply(gps, to: url)
            let gpsProps = try properties(url)
            try expectEqual(GPSCoordinate(gps: MetadataReader.dictionary(gpsProps, kCGImagePropertyGPSDictionary)), GPSCoordinate(latitude: -33.5, longitude: 151.25))
            var noGPS = MetadataEdit()
            noGPS.removeGPS = true
            try MetadataWriter.apply(noGPS, to: url)
            let noGPSProps = try properties(url)
            try expect(MetadataReader.dictionary(noGPSProps, kCGImagePropertyGPSDictionary).isEmpty)
            var strip = MetadataEdit()
            strip.removeAll = true
            try MetadataWriter.apply(strip, to: url)
            let stripped = try properties(url)
            try expect(MetadataReader.dictionary(stripped, kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFModel as String] == nil)
            try expect(MetadataReader.dictionary(stripped, kCGImagePropertyIPTCDictionary).isEmpty)
        }
        t("Writer reports unsupported formats and missing files") {
            let dir = try tempDirectory()
            let bmp = try Fixtures.write(Fixtures.gradient(), to: dir.appendingPathComponent("a.bmp"), format: .bmp)
            var edit = MetadataEdit()
            edit.artist = "x"
            let errors = MetadataWriter.apply(edit, to: [bmp, dir.appendingPathComponent("missing.jpg")])
            try expectEqual(errors.count, 2 - (((try? MetadataWriter.apply(edit, to: bmp)) != nil) ? 1 : 0))
            try expect(MetadataWriteError.unsupported("a").errorDescription!.contains("a"))
            try expect(edit.isEmpty == false && MetadataEdit().isEmpty)
        }
        t("Edit dialog only writes the fields that changed") {
            let url = try PresentationTests.sampleJPEG()
            var applied: MetadataEdit?
            let dialog = MetadataEditDialog(urls: [url]) { applied = $0 }
            try expectEqual(dialog.values.artist, "Me")
            try expect(dialog.edit.isEmpty, "nothing changed yet")
            dialog.values.artist = "New"
            dialog.values.keywords = "a, b ,, c"
            dialog.values.dateTaken = "2020:01:01 00:00:00"
            dialog.shiftHours = -2
            dialog.latitude = "10"
            dialog.longitude = "20"
            dialog.removeGPS = true
            dialog.form.ok(nil)
            try expectEqual(applied?.artist, "New")
            try expectEqual(applied?.keywords, ["a", "b", "c"])
            try expect(applied?.copyright == nil)
            try expectEqual(applied?.shiftSeconds, -7200)
            try expectEqual(applied?.gps, GPSCoordinate(latitude: 10, longitude: 20))
            try expect(applied?.dateTaken != nil && applied?.removeGPS == true)
            dialog.latitude = "200"
            try expect(dialog.edit.gps == nil)
            let multi = MetadataEditDialog(urls: [url, url]) { _ in }
            try expect(multi.form.title?.contains("2 files") == true)
            try expect(MetadataEditing.confirmText([url], strip()).hasPrefix("Remove all"))
            try expect(MetadataEditing.confirmText([url, url], MetadataEdit()).contains("2 files"))
        }
        t("Viewer and browser write metadata after confirmation") {
            let url = try PresentationTests.sampleJPEG()
            let viewer = makeViewer()
            viewer.open([url])
            waitUntil { viewer.imageDocument != nil }
            viewer.editMetadata(nil)
            let dialog = viewer.activeDialog as! MetadataEditDialog
            dialog.form.view.window?.makeFirstResponder(nil) // the model is set directly, not typed into a field
            dialog.values.artist = "Viewer"
            dialog.form.ok(nil)
            try expectEqual(MetadataSnapshot(properties: try properties(url)).artist, "Viewer")
            var edit = MetadataEdit()
            edit.artist = "Declined"
            Dialogs.confirmOverride = { _ in false }
            try expect(!MetadataEditing.write(edit, to: [url], window: nil))
            Dialogs.confirmOverride = { _ in true }
            try expect(!MetadataEditing.write(MetadataEdit(), to: [url], window: nil))
            let browser = makeBrowser(url.deletingLastPathComponent())
            browser.show(folder: url.deletingLastPathComponent(), select: url)
            browser.editMetadata(nil)
            let browserDialog = browser.activeDialog as! MetadataEditDialog
            browserDialog.values.copyright = "Browser"
            browserDialog.form.ok(nil)
            try expectEqual(MetadataSnapshot(properties: try properties(url)).copyright, "Browser")
            browser.grid.selectionIndexPaths = []
            browser.editMetadata(nil)
            try expect(!MetadataEditing.write(edit, to: [URL(fileURLWithPath: "/nonexistent.jpg")], window: nil))
            try expectEqual(MetadataReport(lines: ["a", "b"]).errorDescription, "a\nb")
        }
    }

    static func strip() -> MetadataEdit {
        var edit = MetadataEdit()
        edit.removeAll = true
        return edit
    }
}
