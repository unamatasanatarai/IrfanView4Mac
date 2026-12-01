import Cocoa

enum EditTests {
    static func loadedViewer(_ name: String = "img2.png", count: Int = 3) throws -> (ViewerWindowController, URL) {
        let dir = try Fixtures.folder(count: count)
        let viewer = makeViewer()
        viewer.open([dir.appendingPathComponent(name)])
        waitUntil { viewer.imageDocument != nil }
        return (viewer, dir)
    }

    static func run(_ t: TestRunner) {
        modelTests(t)
        dialogTests(t)
        viewerTests(t)
    }

    static func modelTests(_ t: TestRunner) {
        t("Resize model keeps aspect, converts units and applies presets") {
            var m = ResizeModel(original: CGSize(width: 2000, height: 1000))
            m.setWidth(1000)
            try expectEqual(m.height, 500)
            m.setHeight(250)
            try expectEqual(m.width, 500)
            m.setUnit(.percent)
            try expectEqual(m.width, 25)
            m.setWidth(50)
            try expectEqual(m.height, 50)
            try expect(m.targetSize == (1000, 500))
            m.setUnit(.percent)
            m.setUnit(.pixels)
            try expectEqual(m.width, 1000)
            m.apply(ResizeModel.presets[6])
            try expect(m.targetSize == (1920, 960), "fits inside 1920x1080")
            m.apply(ResizeModel.presets[0])
            try expect(m.targetSize == (1000, 500))
            m.keepAspect = false
            m.setWidth(10)
            try expectEqual(m.height, 500)
            m.setHeight(-3)
            try expect(m.targetSize == (10, 1))
            m.apply(ResizeModel.presets[2])
            try expect(m.targetSize == (640, 480))
            try expect(m.summary.contains("640 x 480"))
        }
        t("Canvas, crop, rotate and save models") {
            var canvas = CanvasModel(original: CGSize(width: 100, height: 50))
            canvas.addMargin(10)
            try expect(canvas.width == 120 && canvas.height == 70 && canvas.isValid)
            try expect(canvas.fill != nil)
            canvas.transparent = true
            try expect(canvas.fill == nil)
            canvas.addMargin(-60)
            try expect(!canvas.isValid)

            var crop = CropModel(imageSize: CGSize(width: 400, height: 200))
            crop.setAspect(1)
            try expectEqual(crop.rect, CGRect(x: 0, y: 0, width: 200, height: 200))
            crop.maximize()
            try expectEqual(crop.rect, CGRect(x: 100, y: 0, width: 200, height: 200))
            crop.set(x: 10, y: 10, width: 50, height: 20)
            crop.center()
            try expectEqual(crop.rect, CGRect(x: 175, y: 90, width: 50, height: 20))
            crop.setAspect(0)
            try expectEqual(crop.ratio, 2)
            crop.setAspect(nil)
            crop.maximize()
            try expectEqual(crop.rect.size, CGSize(width: 400, height: 200))
            crop.set(x: 390, y: 0, width: 100, height: 100)
            try expectEqual(crop.rect.width, 10, "clamped to the image")

            var rotate = RotateModel()
            rotate.degrees = 90
            let img = Fixtures.gradient(width: 4, height: 2)
            try expectEqual(rotate.apply(to: img)?.width, 2)
            try expectEqual(rotate.actionName, "Rotate 90°")
            rotate.mode = .straighten
            rotate.degrees = 3
            try expectEqual(rotate.actionName, "Straighten")
            try expect(rotate.apply(to: Fixtures.gradient(width: 100, height: 100))!.width < 100)

            try expectEqual(SaveOptions.defaultFormat(for: "public.jpeg"), .jpeg)
            try expectEqual(SaveOptions.defaultFormat(for: "org.webmproject.webp"), .png)
            try expectEqual(SaveOptions.fileName(for: URL(fileURLWithPath: "/a/b.jpeg"), format: .png), "b.png")
            try expectEqual(SaveOptions.fileName(for: nil, format: .jpeg), "Untitled.jpg")
            let jpeg = SaveOptions(format: .jpeg, encode: EncodeOptions(quality: 0.8, keepMetadata: false))
            try expect(SaveWarnings.text(for: jpeg).contains("quality 80") && SaveWarnings.text(for: jpeg).contains("removed"))
            try expect(SaveWarnings.text(for: SaveOptions(format: .png, encode: EncodeOptions())).contains("Metadata is kept"))
        }
    }

    static func dialogTests(_ t: TestRunner) {
        t("Resize dialog updates fields and applies the model") {
            var applied: ResizeModel?
            let dialog = ResizeDialog(original: CGSize(width: 400, height: 200), filter: .bicubic) { applied = $0 }
            _ = dialog.form.view
            dialog.widthChanged(200)
            try expectEqual(dialog.heightField.stringValue, "100")
            dialog.heightChanged(50)
            try expectEqual(dialog.widthField.stringValue, "100")
            dialog.unitChanged(1)
            try expectEqual(dialog.widthField.stringValue, "25")
            dialog.presetChosen(0)
            dialog.presetChosen(1)
            try expectEqual(dialog.widthField.stringValue, "200")
            try expect(dialog.summary.stringValue.contains("200 x 100"))
            dialog.form.ok(nil)
            try expect(applied.map { $0.targetSize == (200, 100) } == true)
            try expectEqual(applied?.filter, .bicubic)
        }
        t("Canvas dialog sets margins and anchor") {
            var applied: CanvasModel?
            let dialog = CanvasDialog(original: CGSize(width: 10, height: 10)) { applied = $0 }
            dialog.marginChanged(5)
            try expectEqual(dialog.widthField.integerValue, 20)
            dialog.select(.topLeft)
            try expectEqual(dialog.anchorButtons[0].title, "●")
            try expectEqual(dialog.anchorButtons[4].title, " ")
            dialog.form.ok(nil)
            try expectEqual(applied?.anchor, .topLeft)
            try expectEqual(applied?.height, 20)
            dialog.widthField.stringValue = "33"
            dialog.form.ok(nil)
            try expectEqual(applied?.width, 33, "typed width counts without ending editing")
            dialog.form.cancel(nil)
        }
        t("Crop dialog edits coordinates, aspect, maximize and centre") {
            var selections: [CGRect] = []
            var cropped: CGRect?
            let dialog = CropDialog(imageSize: CGSize(width: 300, height: 100), selection: nil, onSelection: { r, _ in selections.append(r) }, apply: { cropped = $0 })
            dialog.fields[2].stringValue = "50"
            dialog.fieldsChanged()
            try expectEqual(selections.last?.width, 50)
            dialog.aspectChosen(1)
            try expectEqual(selections.last?.height, 50)
            dialog.maximize()
            try expectEqual(selections.last, CGRect(x: 100, y: 0, width: 100, height: 100))
            dialog.fields[0].stringValue = "0"
            dialog.fieldsChanged()
            dialog.center()
            try expectEqual(selections.last?.minX, 100)
            dialog.form.ok(nil)
            try expectEqual(cropped?.width, 100)
        }
        t("Rotate dialog previews, applies and cancels") {
            var previews: [RotateModel] = []
            var applied: RotateModel?
            var cancelled = false
            let dialog = RotateDialog(preview: { previews.append($0) }, apply: { applied = $0 }, cancel: { cancelled = true })
            dialog.angleChanged(500)
            try expectEqual(dialog.model.degrees, 360)
            dialog.angleChanged(12.5)
            try expectEqual(dialog.slider.doubleValue, 12.5)
            dialog.modeChanged(1)
            dialog.colorChanged("#000000")
            dialog.transparencyChanged(true)
            try expect(dialog.model.backgroundHex == nil)
            dialog.transparencyChanged(false)
            try expectEqual(previews.count, 6)
            dialog.form.ok(nil)
            try expectEqual(applied?.mode, .straighten)
            dialog.form.cancel(nil)
            try expect(cancelled)
        }
        t("Dialog controls forward actions to closures") {
            var values: [String] = []
            let field = Controls.number(3) { values.append("n\($0)") }
            field.doubleValue = 4
            field.sendAction(field.action, to: field.target)
            let popup = Controls.popup(["a", "b"], selected: 1) { values.append("p\($0)") }
            popup.sendAction(popup.action, to: popup.target)
            let box = Controls.checkbox("x", on: true) { values.append("c\($0)") }
            box.sendAction(box.action, to: box.target)
            let button = Controls.button("b") { values.append("b") }
            button.sendAction(button.action, to: button.target)
            let well = Controls.colorWell("#00FF00") { values.append($0) }
            well.sendAction(well.action, to: well.target)
            let slider = Controls.slider(min: 0, max: 10, value: 5) { values.append("s\($0)") }
            slider.sendAction(slider.action, to: slider.target)
            try expectEqual(values, ["n4.0", "p1", "ctrue", "b", "#00FF00", "s5.0"])
            let form = FormDialog(title: "T", rows: [("a", NSView())])
            let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            form.present(in: host)
            form.ok(nil)
            FormDialog(title: "T", rows: []).dismissSheet()
        }
    }

    static func viewerTests(_ t: TestRunner) {
        t("Viewer rotates, flips and undoes through the window's undo manager") {
            let (viewer, _) = try loadedViewer()
            let window = viewer.window!
            viewer.rotateRight(nil)
            try expectEqual(viewer.imageDocument?.pixelWidth, 3)
            try expectEqual(viewer.canvas.image?.width, 3, "canvas shows the edit")
            try expect(viewer.windowWillReturnUndoManager(window) === viewer.imageDocument?.undoManager)
            viewer.imageDocument?.undoManager.undo()
            try expectEqual(viewer.imageDocument?.pixelWidth, 6)
            viewer.rotateLeft(nil)
            viewer.rotate180(nil)
            viewer.flipHorizontal(nil)
            viewer.flipVertical(nil)
            try expectEqual(viewer.imageDocument?.undoManager.undoActionName, "Flip Vertical")
            try expect(viewer.statusBar.fields.first?.hasPrefix("3 x 6") == true)
        }
        t("Viewer selects, crops, resizes and changes the canvas") {
            let (viewer, _) = try loadedViewer()
            viewer.selectAll(nil)
            try expectEqual(viewer.canvas.selectionTool.selection?.size, CGSize(width: 6, height: 3))
            viewer.canvas.selectionTool.set(CGRect(x: 1, y: 1, width: 2, height: 2))
            let item = NSMenuItem(title: "", action: Selector(("cropToSelection:")), keyEquivalent: "")
            try expect(viewer.validateMenuItem(item))
            viewer.cropToSelection(nil)
            try expectEqual(viewer.imageDocument?.pixelWidth, 2)
            viewer.deselectAll(nil)
            viewer.cropToSelection(nil)
            var resize = ResizeModel(original: CGSize(width: 2, height: 2))
            resize.setWidth(8)
            viewer.applyResize(resize)
            try expectEqual(viewer.imageDocument?.pixelHeight, 8)
            var canvas = CanvasModel(original: CGSize(width: 8, height: 8))
            canvas.addMargin(1)
            viewer.applyCanvas(canvas)
            try expectEqual(viewer.imageDocument?.pixelWidth, 10)
            canvas.addMargin(-9)
            viewer.applyCanvas(canvas)
            try expectEqual(viewer.imageDocument?.pixelWidth, 10, "invalid canvas is ignored")
        }
        t("Viewer opens each edit dialog as a sheet") {
            let (viewer, _) = try loadedViewer()
            viewer.showResizeDialog(nil)
            try expect(viewer.activeDialog is ResizeDialog)
            (viewer.activeDialog as? ResizeDialog)?.form.cancel(nil)
            viewer.showCanvasDialog(nil)
            (viewer.activeDialog as? CanvasDialog)?.form.ok(nil)
            viewer.showCropDialog(nil)
            let crop = viewer.activeDialog as? CropDialog
            crop?.aspectChosen(1)
            try expectEqual(viewer.canvas.selectionTool.selection?.size, CGSize(width: 3, height: 3))
            crop?.form.ok(nil)
            try expectEqual(viewer.imageDocument?.pixelWidth, 3)
            viewer.showRotateDialog(nil)
            let rotate = viewer.activeDialog as? RotateDialog
            rotate?.angleChanged(90)
            try expectEqual(viewer.canvas.image?.width, 3)
            rotate?.form.cancel(nil)
            viewer.showRotateDialog(nil)
            (viewer.activeDialog as? RotateDialog)?.angleChanged(90)
            (viewer.activeDialog as? RotateDialog)?.form.ok(nil)
            try expectEqual(viewer.imageDocument?.undoManager.undoActionName, "Rotate 90°")
            let big = Fixtures.gradient(width: 3200, height: 100)
            try expectEqual(RotatePreview.source(for: big).width, 1600)
        }
        t("Copy puts the selection on the clipboard; paste opens it untitled") {
            let (viewer, _) = try loadedViewer()
            let board = NSPasteboard(name: .init("iv-test-\(UUID().uuidString)"))
            ImageClipboard.write(Fixtures.gradient(width: 5, height: 4), to: board)
            try expectEqual(ImageClipboard.read(from: board)?.width, 5)
            viewer.canvas.selectionTool.set(CGRect(x: 0, y: 0, width: 2, height: 2))
            viewer.copy(nil)
            try expectEqual(ImageClipboard.read()?.width, 2)
            viewer.paste(nil)
            try expectEqual(viewer.imageDocument?.pixelWidth, 2)
            try expect(viewer.imageDocument?.isUntitled == true && viewer.imageDocument?.isModified == true)
            try expectEqual(viewer.navigator.count, 0)
        }
        t("Save As writes the chosen format; Save replaces after confirmation") {
            let (viewer, dir) = try loadedViewer()
            viewer.flipHorizontal(nil)
            let out = dir.appendingPathComponent("saved.jpg")
            try expect(viewer.save(to: out, options: SaveOptions(format: .jpeg, encode: EncodeOptions(quality: 0.7))))
            try expectEqual(try ImageDecoder.info(for: out).typeIdentifier, "public.jpeg")
            try expectEqual(viewer.navigator.current?.lastPathComponent, "saved.jpg")
            try expect(viewer.imageDocument?.isModified == false)
            try expect(!viewer.save(to: dir.appendingPathComponent("missing/x.png"), options: SaveOptions(format: .png, encode: EncodeOptions())))
            viewer.rotateRight(nil)
            viewer.saveDocument(nil)
            try expectEqual(try ImageDecoder.info(for: out).pixelWidth, 3, "confirm hook answers yes")
            Dialogs.confirmOverride = { _ in false }
            viewer.rotateRight(nil)
            viewer.saveDocument(nil)
            try expectEqual(try ImageDecoder.info(for: out).pixelWidth, 3, "declined: file untouched")
            viewer.prefs.set(false, for: PrefKeys.confirmOverwrite)
            viewer.saveDocument(nil)
            let widthAfterSave = try ImageDecoder.info(for: out).pixelWidth
            try expect(widthAfterSave != 3, "asking turned off: saved without the (declining) prompt")
            viewer.prefs.set(true, for: PrefKeys.confirmOverwrite)
            Dialogs.confirmOverride = { _ in true }
            try expectEqual(viewer.defaultSaveOptions.format, .jpeg)
            let accessory = SaveAccessory(options: viewer.defaultSaveOptions)
            let panel = viewer.makeSavePanel(viewer.imageDocument!, accessory)
            try expectEqual(panel.nameFieldStringValue, "saved.jpg")
            let other = dir.appendingPathComponent("other.png")
            viewer.finishSaveAs(.cancel, url: other, options: SaveOptions(format: .png, encode: EncodeOptions()))
            try expect(!FileManager.default.fileExists(atPath: other.path))
            viewer.finishSaveAs(.OK, url: other, options: SaveOptions(format: .png, encode: EncodeOptions()))
            try expect(FileManager.default.fileExists(atPath: other.path))
            viewer.paste(nil)
            try expect(SaveOptions.inPlaceTarget(viewer.imageDocument!, format: .png) == nil, "untitled images go to Save As")
            viewer.saveDocument(nil)
            viewer.saveDocumentAs(nil)
            viewer.window?.attachedSheet.map { viewer.window?.endSheet($0) }
        }
        t("Save accessory switches format and quality availability") {
            let accessory = SaveAccessory(options: SaveOptions(format: .jpeg, encode: EncodeOptions()))
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "photo.jpg"
            accessory.panel = panel
            try expect(accessory.quality?.isEnabled == true)
            accessory.formatChanged(.png)
            try expectEqual(panel.nameFieldStringValue, "photo.png")
            try expect(accessory.quality?.isEnabled == false)
            try expectEqual(accessory.options.format, .png)
        }
    }
}
