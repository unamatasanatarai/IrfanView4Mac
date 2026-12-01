import Cocoa

/// Runs the main run loop until `condition` holds (or a timeout), for async image loads.
func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
}

func makeViewer(_ configure: (Preferences) -> Void = { _ in }) -> ViewerWindowController {
    let prefs = Preferences(defaults: testDefaults())
    configure(prefs)
    return ViewerWindowController(prefs: prefs, loader: ImageLoader(capacityBytes: 50_000_000))
}

func render(_ view: NSView) -> NSBitmapImageRep {
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
}

enum ViewerTests {
    static func run(_ t: TestRunner) {
        zoomTests(t)
        navigatorTests(t)
        selectionTests(t)
        canvasTests(t)
        controllerTests(t)
    }

    static func zoomTests(_ t: TestRunner) {
        t("Zoom fit modes compute the right scale") {
            var z = ZoomModel(imageSize: CGSize(width: 2000, height: 1000), viewSize: CGSize(width: 1000, height: 1000))
            try expectEqual(z.scale, 0.5)
            z.apply(.fitHeight)
            try expectEqual(z.scale, 1)
            z.apply(.fitWidth)
            try expectEqual(z.scale, 0.5)
            z.apply(.actual)
            try expectEqual(z.percent, 100)
            let small = ZoomModel(imageSize: CGSize(width: 100, height: 100), viewSize: CGSize(width: 1000, height: 1000))
            try expectEqual(small.scale, 1, "fitLarge does not enlarge small images")
            try expectEqual(small.scale(for: .fitWindow), 10)
            try expectEqual(ZoomModel(imageSize: .zero, viewSize: CGSize(width: 10, height: 10)).scale, 1)
        }
        t("Zoom presets step up and down") {
            var z = ZoomModel(imageSize: CGSize(width: 100, height: 100), viewSize: CGSize(width: 500, height: 500), mode: .actual)
            try expectEqual(z.nextPreset(up: true), 1.5)
            try expectEqual(z.nextPreset(up: false), 0.75)
            z.setScale(8)
            try expectEqual(z.nextPreset(up: true), 12)
            z.setScale(0.1)
            try expectEqual(z.nextPreset(up: false), 0.1 / 1.5)
            z.zoom(up: true)
            try expectEqual(z.percent, 25)
            try expectEqual(z.mode, .none)
            z.setScale(1000)
            try expectEqual(z.scale, ZoomModel.maxScale)
        }
        t("Zooming around a point keeps it under the cursor") {
            var z = ZoomModel(imageSize: CGSize(width: 1000, height: 1000), viewSize: CGSize(width: 500, height: 500), mode: .actual)
            let anchor = CGPoint(x: 100, y: 120)
            let before = z.viewToImage(anchor)
            z.setScale(2, anchor: anchor)
            let after = z.viewToImage(anchor)
            try expect(abs(before.x - after.x) < 0.01 && abs(before.y - after.y) < 0.01)
            z.magnify(by: 0.5, anchor: anchor)
            try expectEqual(z.scale, 3)
        }
        t("Panning is clamped to the image edges") {
            var z = ZoomModel(imageSize: CGSize(width: 1000, height: 500), viewSize: CGSize(width: 500, height: 500), mode: .actual)
            try expect(z.canPan)
            z.pan(dx: 10_000, dy: 0)
            try expectEqual(z.imageRect.minX, 0)
            z.pan(dx: -10_000, dy: 0)
            try expectEqual(z.imageRect.maxX, 500)
            try expectEqual(z.imageRect.minY, 0, "height fits, so it stays centred")
            z.update(viewSize: CGSize(width: 2000, height: 2000))
            try expect(!z.canPan)
            try expectEqual(z.imageRect.midX, 1000)
            var fit = ZoomModel(imageSize: CGSize(width: 100, height: 100), viewSize: CGSize(width: 50, height: 50), mode: .fitWindow)
            fit.update(viewSize: CGSize(width: 100, height: 100))
            try expectEqual(fit.scale, 1)
            try expectEqual(z.imageToView(z.viewToImage(CGPoint(x: 3, y: 4))), CGPoint(x: 3, y: 4))
        }
        t("Scroll policy chooses pan, zoom or navigate") {
            try expectEqual(ScrollPolicy.action(dx: 0, dy: 3, precise: false, command: true, wheelZooms: false, canPan: true), .zoom(up: true))
            try expectEqual(ScrollPolicy.action(dx: 0, dy: -1, precise: false, command: false, wheelZooms: true, canPan: false), .zoom(up: false))
            try expectEqual(ScrollPolicy.action(dx: 2, dy: 3, precise: true, command: false, wheelZooms: true, canPan: false), .pan(2, 3))
            try expectEqual(ScrollPolicy.action(dx: 0, dy: -1, precise: false, command: false, wheelZooms: false, canPan: false), .navigate(next: true))
            try expectEqual(ScrollPolicy.action(dx: 0, dy: 1, precise: false, command: false, wheelZooms: false, canPan: true), .pan(0, 1))
            try expectEqual(ScrollPolicy.action(dx: 1, dy: 0, precise: false, command: false, wheelZooms: false, canPan: false), .none)
            try expectEqual(ScrollPolicy.action(dx: 1, dy: 0, precise: false, command: true, wheelZooms: false, canPan: false), .none)
        }
        t("Window fitting caps to the screen") {
            let size = WindowFitting.contentSize(image: CGSize(width: 4000, height: 100), scale: 1, chrome: 22, limit: CGSize(width: 1400, height: 900))
            try expectEqual(size, CGSize(width: 1400, height: 240))
        }
    }

    static func navigatorTests(_ t: TestRunner) {
        let files = (1...5).map { URL(fileURLWithPath: "/f/\($0).jpg") }
        t("Navigator moves with and without wrapping") {
            var nav = ImageNavigator(files: files, current: files[4])
            try expectEqual(nav.positionText, "5/5")
            try expect(nav.move(.next, wrap: false) == nil)
            try expectEqual(nav.move(.next, wrap: true), files[0])
            try expectEqual(nav.move(.previous, wrap: true), files[4])
            try expectEqual(nav.move(.first, wrap: false), files[0])
            try expect(nav.move(.previous, wrap: false) == nil)
            try expectEqual(nav.move(.last, wrap: false), files[4])
            try expectEqual(nav.move(.index(2), wrap: false), files[2])
            try expect(nav.move(.index(9), wrap: false) == nil)
            try expectEqual(nav.move(.offset(-7), wrap: true), files[0])
        }
        t("Navigator random never repeats the current file") {
            var nav = ImageNavigator(files: files, current: files[1])
            for value in 0..<20 {
                try expect(nav.target(.random, wrap: true, randomSource: { value }) != 1)
            }
            nav.move(.random, wrap: true)
            try expect(nav.index != nil)
            try expectEqual(ImageNavigator(files: [files[0]], current: files[0]).target(.random, wrap: true), 0)
            try expect(ImageNavigator().target(.next, wrap: true) == nil)
        }
        t("Navigator handles removal, rename, reload and neighbours") {
            var nav = ImageNavigator(files: files, current: files[4])
            try expectEqual(nav.remove(files[4]), files[3])
            try expectEqual(nav.remove(URL(fileURLWithPath: "/nope")), files[3])
            nav.rename(files[3], to: URL(fileURLWithPath: "/f/x.jpg"))
            try expectEqual(nav.current?.lastPathComponent, "x.jpg")
            nav.reload(files)
            try expect(nav.index == nil)
            try expectEqual(nav.positionText, "0/5")
            nav.select(files[2])
            try expectEqual(nav.neighbors(radius: 1, wrap: false), [files[3], files[1]])
            try expectEqual(ImageNavigator(files: files, current: files[0]).neighbors(wrap: false), [files[1]])
            var single = ImageNavigator(files: [files[0]], current: files[0])
            try expect(single.remove(files[0]) == nil)
            try expectEqual(single.positionText, "")
            try expect(ImageNavigator(files: files).offsetTarget(-1, wrap: false) == 4)
            try expect(ImageNavigator().neighbors(wrap: true).isEmpty)
        }
        t("Status text matches IrfanView's layout") {
            try expectEqual(StatusFormatter.dimensions(width: 1920, height: 1080, bitsPerPixel: 24), "1920 x 1080 x 24 BPP")
            try expectEqual(StatusFormatter.zoom(percent: 50), "50 %")
            try expectEqual(StatusFormatter.bytes(512), "512 B")
            try expectEqual(StatusFormatter.bytes(1536), "1.50 KB")
            try expectEqual(StatusFormatter.bytes(5 * 1_048_576), "5.00 MB")
            try expectEqual(StatusFormatter.date(nil), "")
            try expect(StatusFormatter.date(Date()).contains(" / "))
            try expectEqual(StatusFormatter.title(fileName: "a.jpg", zoomPercent: 50, modified: true), "a.jpg* - 50% - \(AppConfig.appName)")
            try expectEqual(StatusFormatter.title(fileName: "a.jpg", zoomPercent: 100, modified: false), "a.jpg - \(AppConfig.appName)")
            try expectEqual(StatusFormatter.title(fileName: nil, zoomPercent: nil, modified: false), AppConfig.appName)
            try expectEqual(StatusFormatter.fields(info: nil, position: "1/2", zoomPercent: nil), ["1/2"])
        }
    }

    static func selectionTests(_ t: TestRunner) {
        t("Selection rectangles honour a fixed aspect ratio") {
            try expectEqual(SelectionGeometry.rect(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 0, y: 0), aspect: nil), CGRect(x: 0, y: 0, width: 10, height: 10))
            try expectEqual(SelectionGeometry.rect(from: .zero, to: CGPoint(x: 160, y: 10), aspect: 16.0 / 9), CGRect(x: 0, y: 0, width: 160, height: 90))
            try expectEqual(SelectionGeometry.rect(from: CGPoint(x: 0, y: 100), to: CGPoint(x: 40, y: 50), aspect: 2), CGRect(x: 0, y: 80, width: 40, height: 20))
        }
        t("Selection handles resize the right edges") {
            let r = CGRect(x: 10, y: 10, width: 100, height: 50)
            try expectEqual(SelectionGeometry.resize(r, handle: .bottomRight, to: CGPoint(x: 130, y: 90), aspect: nil), CGRect(x: 10, y: 10, width: 120, height: 80))
            try expectEqual(SelectionGeometry.resize(r, handle: .left, to: CGPoint(x: 0, y: 0), aspect: nil), CGRect(x: 0, y: 10, width: 110, height: 50))
            try expectEqual(SelectionGeometry.resize(r, handle: .topLeft, to: CGPoint(x: 30, y: 0), aspect: 2), CGRect(x: 30, y: 20, width: 80, height: 40))
            try expectEqual(SelectionGeometry.resize(r, handle: .bottom, to: CGPoint(x: 0, y: 110), aspect: 1), CGRect(x: 10, y: 10, width: 100, height: 100))
            try expectEqual(SelectionGeometry.resize(r, handle: .right, to: CGPoint(x: 210, y: 0), aspect: 2), CGRect(x: 10, y: 10, width: 200, height: 100))
            for h in SelectionHandle.allCases { _ = h.point(in: r) }
        }
        t("Selection move, clamp, hit-testing, maximize and centre") {
            let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
            try expectEqual(SelectionGeometry.move(CGRect(x: 10, y: 10, width: 20, height: 20), dx: 200, dy: -50, within: bounds), CGRect(x: 80, y: 0, width: 20, height: 20))
            try expectEqual(SelectionGeometry.clamp(CGRect(x: 200, y: 200, width: 5, height: 5), to: bounds), .zero)
            let r = CGRect(x: 10, y: 10, width: 50, height: 50)
            try expectEqual(SelectionGeometry.handle(at: CGPoint(x: 11, y: 11), in: r), .topLeft)
            try expectEqual(SelectionGeometry.handle(at: CGPoint(x: 35, y: 60), in: r), .bottom)
            try expectEqual(SelectionGeometry.handle(at: CGPoint(x: 30, y: 30), in: r), .inside)
            try expect(SelectionGeometry.handle(at: CGPoint(x: 90, y: 90), in: r) == nil)
            try expectEqual(SelectionGeometry.maximized(aspect: 2, in: bounds), CGRect(x: 0, y: 25, width: 100, height: 50))
            try expectEqual(SelectionGeometry.centered(CGRect(x: 0, y: 0, width: 20, height: 10), in: bounds), CGRect(x: 40, y: 45, width: 20, height: 10))
        }
    }

    static func canvasTests(_ t: TestRunner) {
        t("Canvas draws the image, checkerboard and selection") {
            let canvas = ImageCanvasView(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
            canvas.backgroundColor = .black
            canvas.setImage(Fixtures.solid(width: 40, height: 40, rgba: [255, 0, 0, 255]))
            let rep = render(canvas)
            let center = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)!.usingColorSpace(.sRGB)!
            try expect(center.redComponent > 0.9 && center.greenComponent < 0.25, "\(center)")
            let corner = rep.colorAt(x: 2, y: 2)!.usingColorSpace(.sRGB)!
            try expect(corner.redComponent < 0.1)
            canvas.setImage(Fixtures.solid(width: 40, height: 40, rgba: [0, 0, 0, 0]))
            canvas.selectionTool.set(CGRect(x: 5, y: 5, width: 20, height: 20))
            _ = render(canvas)
            try expect(canvas.selectionTool.selection != nil)
        }
        t("Canvas zoom controls, double-click toggle and lock zoom") {
            let canvas = ImageCanvasView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            canvas.setImage(Fixtures.gradient(width: 400, height: 400))
            try expectEqual(canvas.zoom.percent, 25)
            canvas.toggleFitActual()
            try expectEqual(canvas.zoom.percent, 100)
            canvas.toggleFitActual()
            try expectEqual(canvas.zoom.percent, 25)
            canvas.zoomStep(up: true)
            try expectEqual(canvas.zoom.percent, 50)
            canvas.lockZoom = true
            canvas.setImage(Fixtures.gradient(width: 800, height: 800))
            try expectEqual(canvas.zoom.percent, 50, "locked zoom is kept")
            canvas.lockZoom = false
            canvas.setImage(Fixtures.gradient(width: 800, height: 800))
            try expectEqual(canvas.zoom.percent, 13)
            canvas.setFrameSize(NSSize(width: 200, height: 200))
            try expectEqual(canvas.zoom.percent, 25)
            canvas.perform(.pan(1, 1), at: .zero)
            canvas.perform(.zoom(up: false), at: .zero)
            canvas.perform(.none, at: .zero)
        }
        t("Canvas keys navigate, zoom and track Space") {
            final class Spy: ImageCanvasDelegate {
                var moves: [Bool] = []
                var dropped: [URL] = []
                func canvasZoomDidChange(_ canvas: ImageCanvasView) {}
                func canvas(_ canvas: ImageCanvasView, navigate next: Bool) { moves.append(next) }
                func canvas(_ canvas: ImageCanvasView, didReceiveDroppedURLs urls: [URL]) { dropped = urls }
                func canvasSelectionDidChange(_ canvas: ImageCanvasView) {}
            }
            let spy = Spy()
            let canvas = ImageCanvasView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            canvas.delegate = spy
            canvas.setImage(Fixtures.gradient(width: 50, height: 50))
            for key in [" ", "\u{7f}", KeyShortcut.pageDown, KeyShortcut.pageUp] { try expect(canvas.handleExtraKey(key, isRepeat: false)) }
            try expectEqual(spy.moves, [true, false, true, false])
            try expect(canvas.spaceHeld)
            try expect(canvas.handleExtraKey("+", isRepeat: false) && canvas.handleExtraKey("-", isRepeat: false))
            try expect(!canvas.handleExtraKey("q", isRepeat: false))
            canvas.perform(.navigate(next: true), at: .zero)
            try expectEqual(spy.moves.last, true)
            try expect(canvas.acceptsFirstResponder && canvas.isFlipped && canvas.isOpaque)
        }
        t("Canvas handles mouse and key events") {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
            let canvas = ImageCanvasView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            window.contentView = canvas
            canvas.setImage(Fixtures.gradient(width: 400, height: 400))
            canvas.apply(.actual)
            func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            }
            canvas.mouseDown(with: mouse(.leftMouseDown, 10, 10))
            canvas.mouseDragged(with: mouse(.leftMouseDragged, 60, 60))
            canvas.mouseUp(with: mouse(.leftMouseUp, 60, 60))
            try expect(canvas.selectionTool.selection != nil)
            let before = canvas.zoom.center
            canvas.rightMouseDown(with: mouse(.rightMouseDown, 50, 50))
            canvas.rightMouseDragged(with: mouse(.rightMouseDragged, 30, 50))
            canvas.rightMouseUp(with: mouse(.rightMouseUp, 30, 50))
            try expect(canvas.zoom.center != before, "right-drag pans")
            canvas.otherMouseDown(with: mouse(.otherMouseDown, 50, 50))
            canvas.otherMouseDragged(with: mouse(.otherMouseDragged, 50, 30))
            canvas.otherMouseUp(with: mouse(.otherMouseUp, 50, 30))
            canvas.spaceHeld = true
            canvas.mouseDown(with: mouse(.leftMouseDown, 50, 50))
            canvas.mouseDragged(with: mouse(.leftMouseDragged, 40, 40))
            canvas.mouseUp(with: mouse(.leftMouseUp, 40, 40))
            canvas.mouseDown(with: mouse(.leftMouseDown, 50, 50, clicks: 2))
            try expect(canvas.zoom.percent != 100, "double-click toggles fit")
            let key = { (chars: String, type: NSEvent.EventType) in
                NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                 characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 0)!
            }
            canvas.keyDown(with: key("+", .keyDown))
            canvas.keyDown(with: key("q", .keyDown))
            canvas.keyUp(with: key(" ", .keyUp))
            try expect(!canvas.spaceHeld)
            canvas.apply(.actual)
            canvas.setScale(3)
            _ = render(canvas)
            canvas.setImage(nil)
            _ = render(canvas)
            try expectEqual(canvas.draggingEntered(NSDraggingInfoStub()), .copy)
        }
        t("Selection tool creates, resizes and moves a selection with the mouse") {
            let canvas = ImageCanvasView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            canvas.setImage(Fixtures.gradient(width: 100, height: 100))
            let tool = canvas.selectionTool
            tool.mouseDown(at: CGPoint(x: 10, y: 10), modifiers: [])
            tool.mouseDragged(to: CGPoint(x: 50, y: 40), modifiers: [])
            tool.mouseUp()
            try expectEqual(tool.selection, CGRect(x: 10, y: 10, width: 40, height: 30))
            tool.mouseDown(at: CGPoint(x: 30, y: 25), modifiers: [])
            tool.mouseDragged(to: CGPoint(x: 40, y: 35), modifiers: [])
            tool.mouseUp()
            try expectEqual(tool.selection, CGRect(x: 20, y: 20, width: 40, height: 30))
            tool.mouseDown(at: CGPoint(x: 60, y: 50), modifiers: [])
            tool.mouseDragged(to: CGPoint(x: 80, y: 90), modifiers: [.shift])
            tool.mouseUp()
            try expectEqual(tool.selection, CGRect(x: 20, y: 20, width: 60, height: 60))
            tool.mouseDown(at: CGPoint(x: 95, y: 5), modifiers: [])
            tool.mouseDragged(to: CGPoint(x: 96, y: 6), modifiers: [])
            tool.mouseUp()
            try expect(tool.selection == nil, "tiny drags clear the selection")
            tool.aspect = 2
            try expectEqual(tool.updatedRect(CGPoint(x: 15, y: 0), proportional: false).height, 40)
            tool.clear()
        }
    }

    static func controllerTests(_ t: TestRunner) {
        t("Viewer opens a file, browses its folder and updates the status bar") {
            let dir = try Fixtures.folder(count: 3)
            let viewer = makeViewer()
            viewer.open([dir.appendingPathComponent("img2.png")])
            waitUntil { viewer.imageDocument != nil }
            try expectEqual(viewer.navigator.positionText, "2/3")
            try expectEqual(viewer.statusBar.fields.first, "6 x 3 x 32 BPP")
            try expect(viewer.window!.title.hasPrefix("img2.png"))
            try expectEqual(viewer.toolbarController.positionField.stringValue, "2/3")
            viewer.nextImage(nil)
            waitUntil { viewer.imageDocument?.pixelWidth == 7 }
            try expectEqual(viewer.navigator.positionText, "3/3")
            viewer.nextImage(nil)
            waitUntil { viewer.imageDocument?.pixelWidth == 5 }
            try expectEqual(viewer.navigator.positionText, "1/3", "wraps by default")
            viewer.lastImage(nil); waitUntil { viewer.imageDocument?.pixelWidth == 7 }
            viewer.firstImage(nil); waitUntil { viewer.imageDocument?.pixelWidth == 5 }
            viewer.previousImage(nil); waitUntil { viewer.imageDocument?.pixelWidth == 7 }
            viewer.randomImage(nil); waitUntil { viewer.imageDocument?.pixelWidth != 7 }
            TextPrompt.override = { _ in "2" }
            viewer.goToImage(nil); waitUntil { viewer.imageDocument?.pixelWidth == 6 }
            TextPrompt.override = nil
            try expectEqual(viewer.navigator.positionText, "2/3")
            viewer.reloadImage(nil); waitUntil { viewer.imageDocument != nil }
            try expectEqual(viewer.navigator.positionText, "2/3")
        }
        t("Viewer opens a folder or a list of files") {
            let dir = try Fixtures.folder(count: 3)
            let viewer = makeViewer()
            viewer.open([dir])
            waitUntil { viewer.imageDocument != nil }
            try expectEqual(viewer.navigator.positionText, "1/3")
            viewer.open([dir.appendingPathComponent("img3.png"), dir.appendingPathComponent("img1.png")])
            waitUntil { viewer.imageDocument?.pixelWidth == 7 }
            try expectEqual(viewer.navigator.positionText, "1/2")
            viewer.open([])
            viewer.open([try tempDirectory()])
            waitUntil { viewer.imageDocument == nil }
            try expectEqual(viewer.window?.title, AppConfig.appName)
        }
        t("Viewer skips unreadable files and reports errors") {
            let dir = try Fixtures.folder(count: 2)
            try Data("junk".utf8).write(to: dir.appendingPathComponent("img1b.png"))
            let viewer = makeViewer()
            viewer.open([dir.appendingPathComponent("img1.png")])
            waitUntil { viewer.imageDocument != nil }
            viewer.nextImage(nil)
            waitUntil { viewer.imageDocument?.info.url.lastPathComponent == "img2.png" }
            try expectEqual(viewer.imageDocument?.info.url.lastPathComponent, "img2.png")
            viewer.open([dir.appendingPathComponent("img1b.png")])
            waitUntil { viewer.errorMessage != nil }
            try expect(viewer.statusBar.fields.first?.contains("could not be read") == true)
            let strict = makeViewer { $0.set(false, for: PrefKeys.wrapAround) }
            strict.open([dir.appendingPathComponent("img2.png")])
            waitUntil { strict.imageDocument != nil }
            strict.nextImage(nil)
            try expectEqual(strict.navigator.positionText, "3/3", "no wrap: stays on the last file")
        }
        t("Viewer zoom and view commands") {
            let dir = try Fixtures.folder(count: 1)
            let viewer = makeViewer()
            viewer.open([dir.appendingPathComponent("img1.png")])
            waitUntil { viewer.imageDocument != nil }
            viewer.zoomTo200(nil); try expectEqual(viewer.canvas.zoom.percent, 200)
            viewer.zoomIn(nil); try expectEqual(viewer.canvas.zoom.percent, 300)
            viewer.zoomOut(nil); try expectEqual(viewer.canvas.zoom.percent, 200)
            viewer.zoomToActualSize(nil); try expectEqual(viewer.canvas.zoom.percent, 100)
            viewer.zoomToFit(nil); viewer.zoomToFitWidth(nil); viewer.zoomToFitHeight(nil)
            let item = NSMenuItem(); item.tag = 75
            viewer.zoomToPreset(item); try expectEqual(viewer.canvas.zoom.percent, 75)
            viewer.zoomToPreset(nil)
            viewer.toggleLockZoom(nil); try expect(viewer.canvas.lockZoom)
            viewer.toggleAlwaysOnTop(nil); try expectEqual(viewer.window?.level, .floating)
            viewer.toggleAlwaysOnTop(nil)
            viewer.toggleStatusBar(nil); try expect(viewer.statusBar.isHidden)
            try expectEqual(viewer.chromeHeight(), 0)
            viewer.toggleStatusBar(nil); try expect(!viewer.statusBar.isHidden)
            viewer.fitWindowToImage(nil)
            viewer.canvasZoomDidChange(viewer.canvas)
            viewer.canvasSelectionDidChange(viewer.canvas)
        }
        t("Viewer validates commands by state") {
            let viewer = makeViewer()
            let item = NSMenuItem(title: "x", action: Selector(("saveDocument:")), keyEquivalent: "")
            try expect(!viewer.validateMenuItem(item))
            item.action = Selector(("renameFile:")); try expect(!viewer.validateMenuItem(item))
            item.action = Selector(("nextImage:")); try expect(!viewer.validateMenuItem(item))
            item.action = Selector(("cropToSelection:")); try expect(!viewer.validateMenuItem(item))
            item.action = Selector(("toggleLockZoom:")); _ = viewer.validateMenuItem(item); try expect(item.state == .off)
            item.action = Selector(("newFolder:")); try expect(!viewer.validateMenuItem(item))
            item.action = Selector(("deselectAll:")); try expect(!viewer.validateMenuItem(item))
            for name in ["toggleAlwaysOnTop:", "toggleStatusBar:", "toggleFullScreenView:", "showPreferences:"] {
                item.action = Selector(name); try expect(viewer.validateMenuItem(item))
            }
            let tool = NSToolbarItem(itemIdentifier: .init("x")); tool.action = Selector(("zoomIn:"))
            try expect(!viewer.validateToolbarItem(tool))
            try expectEqual(ViewerWindowController.direction(of: .last), -1)
            try expectEqual(ViewerWindowController.direction(of: .offset(-3)), -1)
            try expectEqual(ViewerWindowController.direction(of: .index(2)), 0)
        }
        t("Viewer asks before discarding edits") {
            let dir = try Fixtures.folder(count: 2)
            let viewer = makeViewer()
            viewer.open([dir.appendingPathComponent("img1.png")])
            waitUntil { viewer.imageDocument != nil }
            viewer.imageDocument?.apply("x") { ImageOps.flip($0, horizontal: true) }
            try expect(viewer.window!.title.contains("*"))
            Dialogs.confirmOverride = { _ in false }
            viewer.nextImage(nil)
            try expectEqual(viewer.navigator.positionText, "1/2")
            Dialogs.confirmOverride = { _ in true }
            viewer.nextImage(nil)
            waitUntil { viewer.navigator.positionText == "2/2" && viewer.imageDocument?.isModified == false }
        }
        t("Toolbar has IrfanView's buttons and parses the position box") {
            let toolbar = ViewerToolbar()
            let bar = toolbar.makeToolbar()
            try expectEqual(toolbar.toolbarDefaultItemIdentifiers(bar).first?.rawValue, "open")
            try expect(toolbar.toolbarAllowedItemIdentifiers(bar).contains(.flexibleSpace))
            try expect(toolbar.toolbar(bar, itemForItemIdentifier: .init("info"), willBeInsertedIntoToolbar: true)?.action == Selector(("showImageInfo:")))
            try expect(toolbar.toolbar(bar, itemForItemIdentifier: ViewerToolbar.positionID, willBeInsertedIntoToolbar: true)?.view != nil)
            try expectEqual(ViewerToolbar.parsePosition("12/45"), 11)
            try expectEqual(ViewerToolbar.parsePosition(" 3 "), 2)
            try expect(ViewerToolbar.parsePosition("x") == nil)
            var jumped = -1
            toolbar.onPositionEntered = { jumped = $0 }
            toolbar.positionField.stringValue = "4"
            toolbar.positionEntered(toolbar.positionField)
            try expectEqual(jumped, 3)
            toolbar.positionField.stringValue = "?"
            toolbar.positionEntered(toolbar.positionField)
        }
        t("Status bar shows fields with dividers") {
            let bar = StatusBarView(frame: NSRect(x: 0, y: 0, width: 400, height: 22))
            bar.setFields(["a", "b"])
            try expectEqual(bar.label.stringValue, "a   │   b")
            bar.layout()
            bar.setFields(["a", "b"])
            _ = render(bar)
        }
    }
}
/// Minimal stand-in for drag-and-drop tests.
final class NSDraggingInfoStub: NSObject, NSDraggingInfo {
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    let draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("test-\(UUID().uuidString)"))
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 0 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
