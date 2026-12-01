import Cocoa
import ImageIO

enum CoreImageTests {
    static func run(_ t: TestRunner) {
        t("Decoder reads info and detects type by content, not extension") {
            let dir = try tempDirectory()
            let url = try Fixtures.write(Fixtures.gradient(width: 8, height: 5), to: dir.appendingPathComponent("misnamed.jpg"))
            let info = try ImageDecoder.info(for: url)
            try expectEqual(info.typeIdentifier, "public.png")
            try expectEqual(info.formatName, "PNG")
            try expectEqual(info.pixelWidth, 8)
            try expectEqual(info.pixelHeight, 5)
            try expect(info.fileSize > 0 && info.modificationDate != nil)
            try expect(info.memorySize >= 8 * 5 * 3)
            try expectEqual(info.pixelSize, CGSize(width: 8, height: 5))
            let decoded = try ImageDecoder.decode(url, maxPixelSize: 4)
            try expectEqual(decoded.cgImage.width, 4)
        }
        t("Negative inverts colour, keeps alpha, and is fast on large images") {
            let inverted = Filters.negative(Fixtures.solid(width: 2, height: 2, rgba: [255, 0, 0, 255]))!
            let p = Fixtures.pixel(inverted, 1, 1)
            try expect(p[0] < 5 && p[1] > 250 && p[2] > 250 && p[3] == 255, "\(p)")
            try expectEqual(Fixtures.pixel(Filters.negative(Fixtures.solid(width: 2, height: 2, rgba: [0, 0, 0, 0]))!, 0, 0)[3], 0)
            let red = Filters.negative(Fixtures.solid(width: 2, height: 2, rgba: [200, 30, 30, 255]))!
            try expectEqual(Fixtures.pixel(red, 0, 0), [55, 225, 225, 255], "inverts stored values exactly")
            let large = ImageOps.image(fromRGBA: [UInt8](repeating: 255, count: 4000 * 3000 * 4), width: 4000, height: 3000)!
            let start = Date()
            _ = Filters.negative(large)
            try expect(Date().timeIntervalSince(start) < 2, "12 MP took \(Date().timeIntervalSince(start)) s")
        }
        t("Decoder rejects garbage and missing files") {
            let dir = try tempDirectory()
            let junk = dir.appendingPathComponent("junk.png")
            try Data("not an image".utf8).write(to: junk)
            try expect((try? ImageDecoder.decode(junk)) == nil)
            try expect((try? ImageDecoder.info(for: dir.appendingPathComponent("none.png"))) == nil)
            try expect(ImageError.tooLarge(1, 2).errorDescription!.contains("1 × 2"))
            for e in [ImageError.unreadable("a"), .noImage("a"), .encodeFailed("a"), .unsupportedFormat("a")] {
                try expect(e.errorDescription != nil)
            }
        }
        t("EXIF orientation swaps reported and decoded size") {
            try expect(ImageDecoder.orientedSize(4, 3, 6) == (3, 4))
            try expect(ImageDecoder.orientedSize(4, 3, 1) == (4, 3))
            let dir = try tempDirectory()
            let url = dir.appendingPathComponent("rot.jpg")
            let data = NSMutableData()
            let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, Fixtures.gradient(width: 8, height: 4), [kCGImagePropertyOrientation: 6] as CFDictionary)
            CGImageDestinationFinalize(dest)
            try (data as Data).write(to: url)
            let decoded = try ImageDecoder.decode(url)
            try expectEqual(decoded.info.orientation, 6)
            try expectEqual(decoded.cgImage.width, 4)
            try expectEqual(decoded.cgImage.height, 8)
        }
        t("Readable extensions include the common formats") {
            for ext in ["jpg", "png", "tif", "gif", "heic", "bmp"] {
                try expect(ImageDecoder.readableExtensions.contains(ext), ext)
            }
            try expect(ImageDecoder.isReadableExtension(URL(fileURLWithPath: "/a/B.JPG")))
            try expect(!ImageDecoder.isReadableExtension(URL(fileURLWithPath: "/a/b.txt")))
            try expectEqual(ImageFormatNames.name(for: "public.jpeg"), "JPEG")
            try expectEqual(ImageFormatNames.name(for: "x.unknown"), "x.unknown")
            try expectEqual(ImageFormatNames.name(for: "public.mpeg-4"), "MP4")
        }
        t("Encoder writes every available format and keeps metadata") {
            let dir = try tempDirectory()
            let exif: [String: Any] = [kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifUserComment as String: "hello"]]
            for format in OutputFormat.available where format != .pdf {
                let url = dir.appendingPathComponent("out.\(format.fileExtension)")
                try ImageEncoder.write(Fixtures.gradient(width: 16, height: 8), to: url, format: format,
                                       options: EncodeOptions(quality: 0.8, progressive: true, dpi: 300), sourceProperties: exif)
                let info = try ImageDecoder.info(for: url)
                try expectEqual(info.pixelWidth, 16, format.rawValue)
            }
            let jpeg = try ImageDecoder.info(for: dir.appendingPathComponent("out.jpg"))
            let comment = (jpeg.properties[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifUserComment as String] as? String
            try expectEqual(comment, "hello")
            try expectEqual(jpeg.dpi, 300)
            try expect(OutputFormat.available.contains(.jpeg) && OutputFormat.available.contains(.png))
        }
        t("Output format lookups and capabilities") {
            try expectEqual(OutputFormat.forExtension("JPEG"), .jpeg)
            try expectEqual(OutputFormat.forExtension("tif"), .tiff)
            try expectEqual(OutputFormat.forExtension("heif"), .heic)
            try expectEqual(OutputFormat.forExtension("webp"), nil)
            try expectEqual(OutputFormat.forTypeIdentifier("public.png"), .png)
            try expect(OutputFormat.jpeg.supportsQuality && !OutputFormat.png.supportsQuality)
            try expect(!OutputFormat.jpeg.supportsAlpha && OutputFormat.png.supportsAlpha)
            try expect(OutputFormat.tiff.supportsMetadata && !OutputFormat.bmp.supportsMetadata)
            try expectEqual(OutputFormat.jpeg2000.fileExtension, "jp2")
            try expectEqual(OutputFormat.bmp.displayName, "BMP")
        }
        t("JPEG output flattens transparency onto white") {
            let clear = Fixtures.solid(width: 2, height: 2, rgba: [0, 0, 0, 0])
            let data = try ImageEncoder.data(clear, format: .jpeg, options: EncodeOptions())
            let source = CGImageSourceCreateWithData(data as CFData, nil)!
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            try expect(Fixtures.pixel(image, 0, 0)[0] > 240)
            try expect(ImageEncoder.prepared(clear, for: .png) === clear)
        }
        t("Rotate 90° clockwise and counter-clockwise move pixels correctly") {
            let img = Fixtures.gradient(width: 4, height: 3)
            let cw = ImageOps.rotate90(img, clockwise: true)!
            try expectEqual(cw.width, 3)
            try expectEqual(cw.height, 4)
            // Top-left of a clockwise rotation is the old bottom-left pixel (x=0, y=2).
            try expectEqual(Fixtures.pixel(cw, 0, 0), [0, 40, 100, 255])
            let ccw = ImageOps.rotate90(img, clockwise: false)!
            // Top-left of a counter-clockwise rotation is the old top-right pixel (x=3, y=0).
            try expectEqual(Fixtures.pixel(ccw, 0, 0), [60, 0, 100, 255])
        }
        t("Rotate 180 and flips mirror pixels") {
            let img = Fixtures.gradient(width: 4, height: 3)
            try expectEqual(Fixtures.pixel(ImageOps.rotate180(img)!, 0, 0), [60, 40, 100, 255])
            try expectEqual(Fixtures.pixel(ImageOps.flip(img, horizontal: true)!, 0, 0), [60, 0, 100, 255])
            try expectEqual(Fixtures.pixel(ImageOps.flip(img, horizontal: false)!, 0, 0), [0, 40, 100, 255])
        }
        t("Arbitrary rotation grows the canvas; straighten crops corners") {
            let bounds = ImageOps.rotatedBounds(width: 100, height: 50, degrees: 90)
            try expectEqual(bounds, CGSize(width: 50, height: 100))
            let img = Fixtures.solid(width: 100, height: 50, rgba: [200, 0, 0, 255])
            let rotated = ImageOps.rotate(img, degrees: 30, background: CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))!
            try expect(rotated.width > 100 && rotated.height > 50)
            try expectEqual(Fixtures.pixel(rotated, 0, 0), [0, 0, 255, 255])
            let straight = ImageOps.straighten(img, degrees: 5)!
            try expect(straight.width < 100 && straight.height < 50)
            try expect(abs(Double(straight.width) / Double(straight.height) - 2) < 0.1)
            try expect(Fixtures.pixel(straight, 0, 0)[3] == 255, "no transparent corners")
            try expectEqual(ImageOps.straightenCropSize(width: 100, height: 50, degrees: 0), CGSize(width: 100, height: 50))
        }
        t("Crop takes the requested region and rejects empty ones") {
            let img = Fixtures.gradient(width: 4, height: 3)
            let crop = ImageOps.crop(img, to: CGRect(x: 1, y: 1, width: 2, height: 2))!
            try expectEqual(crop.width, 2)
            try expectEqual(Fixtures.pixel(crop, 0, 0), [20, 20, 100, 255])
            try expect(ImageOps.crop(img, to: CGRect(x: 10, y: 10, width: 2, height: 2)) == nil)
            try expectEqual(ImageOps.crop(img, to: CGRect(x: -5, y: 0, width: 7, height: 3))?.width, 2)
        }
        t("Canvas places the image at the anchor and fills padding") {
            let img = Fixtures.solid(width: 2, height: 2, rgba: [255, 0, 0, 255])
            let red: [UInt8] = [255, 0, 0, 255], green: [UInt8] = [0, 255, 0, 255]
            let fill = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
            let tl = ImageOps.canvas(img, width: 4, height: 4, anchor: .topLeft, fill: fill)!
            try expectEqual(Fixtures.pixel(tl, 0, 0), red)
            try expectEqual(Fixtures.pixel(tl, 3, 3), green)
            let br = ImageOps.canvas(img, width: 4, height: 4, anchor: .bottomRight, fill: fill)!
            try expectEqual(Fixtures.pixel(br, 3, 3), red)
            try expectEqual(Fixtures.pixel(br, 0, 0), green)
            let clear = ImageOps.canvas(img, width: 4, height: 4, anchor: .center, fill: nil)!
            try expectEqual(Fixtures.pixel(clear, 0, 0)[3], 0)
            try expectEqual(Fixtures.pixel(clear, 1, 1), red)
            try expectEqual(ImageOps.canvasOrigin(imageSize: CGSize(width: 4, height: 4), canvas: CGSize(width: 2, height: 2), anchor: .center), CGPoint(x: -1, y: -1))
            try expect(Anchor.bottomRight.fraction == (1, 1))
        }
        t("Resize with every filter produces the requested size") {
            let img = Fixtures.gradient(width: 40, height: 30)
            for filter in ResampleFilter.allCases {
                let out = ImageOps.resize(img, width: 20, height: 10, filter: filter)!
                try expectEqual(out.width, 20, filter.rawValue)
                try expectEqual(out.height, 10, filter.rawValue)
                try expect(!filter.displayName.isEmpty)
            }
            let up = ImageOps.resize(Fixtures.solid(width: 2, height: 2, rgba: [10, 200, 30, 255]), width: 8, height: 8, filter: .lanczos)!
            let p = Fixtures.pixel(up, 4, 4)
            try expect(abs(Int(p[1]) - 200) <= 3, "solid colour survives upscaling: \(p)")
            try expect(ImageOps.resize(img, width: 0, height: 5, filter: .bicubic) == nil)
            let nearest = ImageOps.resize(Fixtures.gradient(width: 2, height: 1), width: 4, height: 1, filter: .nearest)!
            try expectEqual(Fixtures.pixel(nearest, 1, 0), [0, 0, 100, 255])
        }
        t("Alpha detection and flattening") {
            try expect(ImageOps.hasAlpha(Fixtures.gradient(alpha: 128)))
            let flat = ImageOps.flatten(Fixtures.solid(width: 1, height: 1, rgba: [0, 0, 0, 0]), background: CGColor(red: 1, green: 1, blue: 1, alpha: 1))!
            try expectEqual(Fixtures.pixel(flat, 0, 0), [255, 255, 255, 255])
            let gray = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!.makeImage()!
            try expect(ImageOps.workingColorSpace(gray).model == .rgb)
            try expect(!ImageOps.hasAlpha(gray))
        }
        t("Folder scanner lists images in natural order and sorts by attributes") {
            let dir = try Fixtures.folder(count: 3)
            try Fixtures.write(Fixtures.gradient(), to: dir.appendingPathComponent("img10.png"))
            try Data("x".utf8).write(to: dir.appendingPathComponent("notes.txt"))
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try Fixtures.write(Fixtures.gradient(), to: dir.appendingPathComponent("sub/deep.png"))
            let names = FolderScanner.images(in: dir).map(\.lastPathComponent)
            try expectEqual(names, ["img1.png", "img2.png", "img3.png", "img10.png"])
            try expectEqual(FolderScanner.images(in: dir, sort: .nameDescending).first?.lastPathComponent, "img10.png")
            try expectEqual(FolderScanner.images(in: dir, recursive: true).count, 5)
            let bySize = FolderScanner.images(in: dir, sort: .sizeDescending).map { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
            try expectEqual(bySize, bySize.sorted(by: >))
            for order in FileSortOrder.allCases {
                try expectEqual(FolderScanner.images(in: dir, sort: order).count, 4)
                try expect(!order.displayName.isEmpty)
            }
            try expectEqual(FolderScanner.folder(for: dir.appendingPathComponent("img1.png")).lastPathComponent, dir.lastPathComponent)
            try expectEqual(FolderScanner.folder(for: dir), dir)
            try expect(FolderScanner.images(in: dir.appendingPathComponent("missing")).isEmpty)
        }
        t("Attribute sorting falls back to name on ties") {
            let a = FileEntry(url: URL(fileURLWithPath: "/b.png"), size: 5)
            let b = FileEntry(url: URL(fileURLWithPath: "/a.png"), size: 5)
            try expectEqual([a, b].sorted(by: .size).map(\.url.lastPathComponent), ["a.png", "b.png"])
            let c = FileEntry(url: URL(fileURLWithPath: "/c.jpg"), modified: Date(timeIntervalSince1970: 5), created: Date(timeIntervalSince1970: 1))
            try expectEqual([c, a].sorted(by: .modifiedDescending).first?.url.lastPathComponent, "c.jpg")
            try expectEqual([a, c].sorted(by: .type).first?.url.lastPathComponent, "c.jpg")
            try expectEqual([a, c].sorted(by: .created).first?.url.lastPathComponent, "b.png")
            try expectEqual([c, a].sorted(by: .modified).first?.url.lastPathComponent, "b.png")
        }
        t("LRU cache evicts the least recently used entries by cost") {
            let cache = LRUCache<String, Int>(capacity: 10)
            cache.insert(1, for: "a", cost: 4)
            cache.insert(2, for: "b", cost: 4)
            _ = cache.value(for: "a")
            cache.insert(3, for: "c", cost: 4)
            try expect(cache.value(for: "b") == nil, "b was least recently used")
            try expectEqual(cache.value(for: "a"), 1)
            try expectEqual(cache.totalCost, 8)
            cache.insert(9, for: "huge", cost: 100)
            try expectEqual(cache.count, 1, "the newest entry is always kept")
            cache.remove("huge")
            try expectEqual(cache.totalCost, 0)
            cache.insert(1, for: "a", cost: 1)
            cache.removeAll()
            try expectEqual(cache.count, 0)
        }
        t("Image loader decodes asynchronously, caches and coalesces") {
            let dir = try Fixtures.folder(count: 2)
            let url = dir.appendingPathComponent("img1.png")
            let gb: UInt64 = 1 << 30
            try expectEqual(ImageLoader.automaticCapacity(physicalMemory: 16 * gb), 1 << 30, "capped at 1 GB")
            try expectEqual(ImageLoader.automaticCapacity(physicalMemory: 4 * gb), 512 << 20, "1/8 of memory")
            try expectEqual(ImageLoader.automaticCapacity(physicalMemory: 1 * gb), 256 << 20, "at least 256 MB")
            let loader = ImageLoader(capacityBytes: 10_000_000)
            var results: [Int] = []
            loader.load(url) { results.append((try? $0.get().cgImage.width) ?? -1) }
            loader.load(url) { results.append((try? $0.get().cgImage.width) ?? -1) }
            loader.preload([dir.appendingPathComponent("img2.png"), url])
            let deadline = Date().addingTimeInterval(5)
            while (results.count < 2 || loader.cached(dir.appendingPathComponent("img2.png")) == nil) && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            try expectEqual(results, [5, 5])
            try expect(loader.cached(url) != nil)
            var hit = 0
            loader.load(url) { _ in hit += 1 }
            try expectEqual(hit, 1, "cache hits complete synchronously")
            loader.invalidate(url)
            try expect(loader.cached(url) == nil)
            loader.finish(url, .failure(ImageError.noImage("x")))
        }
        t("Image document applies undoable edits") {
            let dir = try Fixtures.folder(count: 1)
            let doc = ImageDocument(decoded: try ImageDecoder.decode(dir.appendingPathComponent("img1.png")))
            var changes = 0
            doc.onChange = { changes += 1 }
            try expect(doc.apply("Rotate") { ImageOps.rotate90($0, clockwise: true) })
            try expectEqual(doc.pixelWidth, 3)
            try expect(doc.isModified && doc.undoManager.canUndo)
            try expectEqual(doc.undoManager.undoActionName, "Rotate")
            doc.undoManager.undo()
            try expectEqual(doc.pixelWidth, 5)
            try expect(!doc.isModified)
            doc.undoManager.redo()
            try expectEqual(doc.pixelWidth, 3)
            try expect(!doc.apply("Fail") { _ in nil })
            doc.markSaved(to: dir.appendingPathComponent("x.png"), info: nil)
            try expect(!doc.isModified && doc.url?.lastPathComponent == "x.png")
            try expectEqual(changes, 4)
        }
    }
}
