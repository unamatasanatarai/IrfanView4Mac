import Cocoa
import ImageIO

func runBatch(_ controller: BatchController, threads: Int = 2) -> ([BatchResult], Bool) {
    var outcome: ([BatchResult], Bool)?
    controller.start(threads: threads, progress: { _, _ in }, finish: { outcome = ($0, $1) })
    waitUntil(10) { outcome != nil }
    return outcome ?? ([], true)
}

enum BatchTests {
    static func run(_ t: TestRunner) {
        patternTests(t)
        planTests(t)
        stepTests(t)
        runnerTests(t)
        windowTests(t)
    }

    static func patternTests(_ t: TestRunner) {
        let url = URL(fileURLWithPath: "/photos/Trip/DSC_1234.JPG")
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func render(_ pattern: String, _ counter: Int = 7, info: ImageInfo? = nil) -> String {
            RenamePattern(pattern).render(RenameSource(url: url, counter: counter, now: now) { info })
        }
        t("Rename patterns expand IrfanView placeholders") {
            try expectEqual(render("image_###"), "image_007")
            try expectEqual(render("#"), "7")
            try expectEqual(render("$C", 12), "012")
            try expectEqual(render("$N-small"), "DSC_1234-small")
            try expectEqual(render("$N[1-3]"), "DSC")
            try expectEqual(render("$N[5-99]"), "1234")
            try expectEqual(render("$N[9-3]"), "DSC_1234", "invalid range keeps the name")
            try expectEqual(render("$F"), "DSC_1234.JPG")
            try expectEqual(render("$O"), "JPG")
            try expectEqual(render("$d_$N"), "Trip_DSC_1234")
            try expectEqual(render("$$5"), "$5")
            try expectEqual(render("$U(%Y)"), StrftimeFormatter.format(now, "%Y"))
            try expectEqual(render("$Q"), "$Q", "unknown placeholders stay")
            try expectEqual(render("end$"), "end$")
            try expectEqual(render("$T(%Y)"), "$T", "missing file date")
            try expectEqual(render("$W"), "")
        }
        t("Rename patterns read image size and EXIF dates") {
            let info = try ImageDecoder.info(for: try PresentationTests.sampleJPEG())
            try expectEqual(render("$Wx$H", info: info), "30x20")
            try expectEqual(render("$E36867(%Y-%m-%d)", info: info), "2025-01-02")
            try expectEqual(render("$E272", info: info), "Camera One")
            try expectEqual(render("$E36867", info: info), "2025-01-02 03-04-05")
            try expectEqual(render("$E1", info: info), "")
            let dir = try Fixtures.folder(count: 1)
            let file = dir.appendingPathComponent("img1.png")
            try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
            let rendered = RenamePattern("$T(%Y%m%d)").render(RenameSource(url: file, counter: 1))
            try expectEqual(rendered, StrftimeFormatter.format(now, "%Y%m%d"))
            try expectEqual(StrftimeFormatter.format(now, "%q%"), "q")
            try expect(StrftimeFormatter.format(now, "%A %b").count > 4)
            try expect(ExifTags.date("nope") == nil)
            try expect(ExifTags.value(tag: 999, in: [:]) == nil)
        }
        t("Replacements and text case") {
            try expectEqual(Replacement(find: "dsc", replace: "Photo").apply("DSC_1"), "Photo_1")
            try expectEqual(Replacement(find: "[0-9]+", replace: "#", isRegex: true).apply("a12b3"), "a#b#")
            try expectEqual(Replacement(find: "", replace: "x").apply("abc"), "abc")
            try expectEqual(TextCase.upper.apply("aB"), "AB")
            try expectEqual(TextCase.lower.apply("aB"), "ab")
            try expectEqual(TextCase.unchanged.title, "Unchanged")
            try expectEqual(RenamePattern.safe("a/b:c"), "a-b-c")
        }
    }

    static func planTests(_ t: TestRunner) {
        t("Planner names files per mode and handles conflicts") {
            let dir = try Fixtures.folder(count: 3)
            let inputs = (1...3).map { dir.appendingPathComponent("img\($0).png") }
            var s = BatchSettings()
            s.mode = .convert
            s.format = .jpeg
            try expectEqual(BatchPlanner.plan(inputs, settings: s).map(\.destination.lastPathComponent), ["img1.jpg", "img2.jpg", "img3.jpg"])
            s.mode = .rename
            s.pattern = "pic_##"
            s.counterStart = 5
            s.counterStep = 5
            try expectEqual(BatchPlanner.plan(inputs, settings: s).map(\.destination.lastPathComponent), ["pic_05.png", "pic_10.png", "pic_15.png"])
            s.mode = .convertAndRename
            s.pattern = "same"
            let clash = BatchPlanner.plan(inputs, settings: s)
            try expectEqual(clash.map(\.destination.lastPathComponent), ["same.jpg", "same (2).jpg", "same (3).jpg"])
            try expect(clash[1].note != nil)
            s.conflict = .skip
            try expectEqual(BatchPlanner.plan(inputs, settings: s).filter(\.skip).count, 2)
            s.conflict = .overwrite
            try expectEqual(BatchPlanner.plan(inputs, settings: s).filter(\.skip).count, 2, "same name twice in one job is never written twice")
            s.mode = .convert
            s.format = .png
            s.conflict = .rename
            try expectEqual(BatchPlanner.plan(inputs, settings: s).first?.destination.lastPathComponent, "img1 (2).png", "never targets an existing file")
            s.extensionCase = .upper
            s.format = .jpeg
            try expectEqual(BatchPlanner.plan(inputs, settings: s).first?.destination.pathExtension, "JPG")
        }
        t("Planner writes to an output folder and can keep the folder structure") {
            let dir = try Fixtures.folder(count: 1)
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("a/b"), withIntermediateDirectories: true)
            let deep = try Fixtures.write(Fixtures.gradient(), to: dir.appendingPathComponent("a/b/deep.png"))
            let out = try tempDirectory()
            var s = BatchSettings()
            s.outputFolder = out.path
            let inputs = [dir.appendingPathComponent("img1.png"), deep]
            try expectEqual(BatchPlanner.plan(inputs, settings: s, root: dir)[1].destination.deletingLastPathComponent().canonical, out.canonical)
            s.preserveStructure = true
            let kept = BatchPlanner.plan(inputs, settings: s, root: dir)[1].destination
            try expectEqual(kept.canonical, out.appendingPathComponent("a/b/deep.jpg").canonical)
            try expectEqual(BatchPlanner.folder(for: deep, settings: s, root: nil).canonical, out.canonical)
            try expectEqual(BatchController.commonFolder(inputs)?.canonical, dir.canonical)
            try expect(BatchController.commonFolder([]) == nil)
            s.replacements = [Replacement(find: "img", replace: "photo")]
            s.mode = .convertAndRename
            s.pattern = "$N"
            s.nameCase = .upper
            try expectEqual(BatchPlanner.plan([inputs[0]], settings: s).first?.destination.lastPathComponent, "PHOTO1.jpg")
            try expectEqual(BatchMode.rename.title, "Batch rename")
            try expect(!ConflictPolicy.skip.title.isEmpty)
        }
    }

    static func stepTests(_ t: TestRunner) {
        t("Processing steps change pixels and sizes as configured") {
            let img = Fixtures.gradient(width: 40, height: 20)
            func size(_ step: ProcessingStep, _ image: CGImage = img) -> [Int] {
                let out = step.apply(to: image)
                return [out?.width ?? -1, out?.height ?? -1]
            }
            try expectEqual(size(ProcessingStep(.resize, ["mode": 4, "width": 10, "height": 10, "onlyShrink": 1])), [10, 5])
            try expectEqual(size(ProcessingStep(.resize, ["mode": 0, "width": 7, "height": 9])), [7, 9])
            try expectEqual(size(ProcessingStep(.resize, ["mode": 1, "value": 20])), [20, 10])
            try expectEqual(size(ProcessingStep(.resize, ["mode": 2, "value": 10])), [20, 10])
            try expectEqual(size(ProcessingStep(.resize, ["mode": 3, "value": 200, "onlyShrink": 1])), [40, 20], "only shrink")
            try expectEqual(size(ProcessingStep(.resize, ["mode": 3, "value": 200, "onlyShrink": 0])), [80, 40])
            try expectEqual(size(ProcessingStep(.crop, ["x": 5, "y": 2, "width": 10, "height": 8])), [10, 8])
            try expectEqual(size(ProcessingStep(.crop, ["x": 5, "y": 5, "width": -5, "height": -5])), [30, 10], "IrfanView: crop 5 px from every side")
            try expectEqual(StepCatalog.cropRect(ProcessingStep(.crop, ["x": 0, "y": 0, "width": 10, "height": 5, "anchor": 8]), img), CGRect(x: 30, y: 15, width: 10, height: 5))
            try expectEqual(size(ProcessingStep(.canvas, ["margin": 3])), [46, 26])
            try expectEqual(size(ProcessingStep(.border, ["width": 2])), [44, 24])
            for degrees in [90.0, 270.0] { try expectEqual(size(ProcessingStep(.rotate, ["degrees": degrees])), [20, 40]) }
            try expectEqual(size(ProcessingStep(.rotate, ["degrees": 180])), [40, 20])
            try expect(size(ProcessingStep(.rotate, ["degrees": 45]))[0] > 40)
            try expectEqual(Fixtures.pixel(ProcessingStep(.flipHorizontal).apply(to: img)!, 0, 0), Fixtures.pixel(img, 39, 0))
            try expectEqual(Fixtures.pixel(ProcessingStep(.flipVertical).apply(to: img)!, 0, 0), Fixtures.pixel(img, 0, 19))
            let red = Fixtures.solid(width: 4, height: 4, rgba: [200, 30, 30, 255])
            let gray = Fixtures.pixel(ProcessingStep(.grayscale).apply(to: red)!, 1, 1)
            try expect(abs(Int(gray[0]) - Int(gray[1])) < 4, "grayscale: \(gray)")
            try expect(Fixtures.pixel(ProcessingStep(.negative).apply(to: red)!, 1, 1)[0] < 80)
            try expectEqual(size(ProcessingStep(.sharpen)), [40, 20])
            try expectEqual(size(ProcessingStep(.blur)), [40, 20])
            let brighter = ProcessingStep(.color, ["brightness": 0.3, "gamma": 1.5]).apply(to: red)!
            try expect(Fixtures.pixel(brighter, 1, 1)[1] > 30)
            try expectEqual(size(ProcessingStep(.color)), [40, 20])
            let marked = ProcessingStep(.watermark, ["size": 12, "anchor": 4, "opacity": 1], text: "HELLO", colorHex: "#FFFFFF").apply(to: Fixtures.solid(width: 80, height: 40, rgba: [0, 0, 0, 255]))!
            let bytes = ImageOps.rgba(marked)
            try expect(stride(from: 0, to: bytes.count, by: 4).contains { bytes[$0] > 200 }, "text was drawn")
            var step = ProcessingStep(.sharpen)
            step["amount"] = 1
            try expectEqual(step["amount"], 1)
            try expectEqual(step.title, "Sharpen")
            try expectEqual(StepCatalog.ResizeMode.percent.title, "Percent")
        }
    }

    static func runnerTests(_ t: TestRunner) {
        t("Runner converts with steps and metadata, isolating bad files") {
            let dir = try Fixtures.folder(count: 3)
            try Data("broken".utf8).write(to: dir.appendingPathComponent("img2b.png"))
            let out = try tempDirectory()
            let controller = BatchController()
            controller.add([dir])
            try expectEqual(controller.inputs.count, 4)
            controller.update { s in
                s.outputFolder = out.path
                s.format = .jpeg
                s.useSteps = true
                s.steps = [ProcessingStep(.resize, ["mode": 0, "width": 2, "height": 2])]
            }
            let (results, cancelled) = runBatch(controller)
            try expect(!cancelled)
            try expectEqual(results.filter(\.succeeded).count, 3)
            try expectEqual(results.filter { $0.error != nil }.count, 1, "the broken file fails alone")
            try expectEqual(try ImageDecoder.info(for: out.appendingPathComponent("img1.jpg")).pixelWidth, 2)
            try expect(BatchController.report(results, cancelled: false).contains("3 processed"))
            try expect(controller.outputFolder?.canonical == out.canonical)
        }
        t("Runner renames in place in two phases, even when names swap") {
            let dir = try Fixtures.folder(count: 2)
            let controller = BatchController()
            controller.add([dir.appendingPathComponent("img2.png"), dir.appendingPathComponent("img1.png")])
            controller.update { s in
                s.mode = .rename
                s.pattern = "img#"
            }
            try expectEqual(controller.plan.map(\.destination.lastPathComponent), ["img1.png", "img2.png"])
            let (results, _) = runBatch(controller)
            try expectEqual(results.filter(\.succeeded).count, 2)
            try expectEqual(try ImageDecoder.info(for: dir.appendingPathComponent("img1.png")).pixelWidth, 6, "old img2 is now img1")
            try expectEqual(try ImageDecoder.info(for: dir.appendingPathComponent("img2.png")).pixelWidth, 5)
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".iv-rename") }
            try expect(leftovers.isEmpty)
        }
        t("Runner copies renamed files to an output folder and honours overwrite") {
            let dir = try Fixtures.folder(count: 1)
            let out = try tempDirectory()
            try Data("old".utf8).write(to: out.appendingPathComponent("new.png"))
            let controller = BatchController()
            controller.add([dir.appendingPathComponent("img1.png")])
            controller.update { s in
                s.mode = .rename
                s.pattern = "new"
                s.outputFolder = out.path
                s.conflict = .overwrite
            }
            try expect(controller.willOverwrite)
            let (results, _) = runBatch(controller)
            try expectEqual(results.first?.succeeded, true)
            try expectEqual(try ImageDecoder.info(for: out.appendingPathComponent("new.png")).pixelWidth, 5)
            try expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("img1.png").path), "original kept")
        }
        t("Runner refuses to overwrite the source and supports skip, pause and cancel") {
            let dir = try Fixtures.folder(count: 2)
            let item = BatchPlanItem(source: dir.appendingPathComponent("img1.png"), destination: dir.appendingPathComponent("img1.png"), note: nil, skip: false)
            var settings = BatchSettings()
            settings.format = .png
            try expect((try? BatchRunner.process(item, settings: settings)) == nil)
            try expect(BatchError.wouldOverwriteSource("x").errorDescription!.contains("original"))
            try expect(BatchError.processingFailed("x").errorDescription != nil)
            let skipped = BatchRunner.run(BatchPlanItem(source: item.source, destination: item.destination, note: nil, skip: true)) {}
            try expect(skipped.skipped && !skipped.succeeded)
            let runner = BatchRunner()
            runner.pause()
            try expect(runner.isPaused)
            runner.resume()
            var finished = false
            runner.onFinish = { _, cancelled in finished = cancelled }
            runner.start([item], settings: settings)
            runner.cancel()
            waitUntil { finished }
            try expect(runner.isCancelled)
            try BatchRunner.finishRename(item, from: nil)
            let missing = dir.appendingPathComponent("gone.tmp")
            try expect((try? BatchRunner.finishRename(item, from: missing)) == nil)
        }
        t("Controller edits the input list") {
            let dir = try Fixtures.folder(count: 3)
            let controller = BatchController()
            var changes = 0
            controller.onChange = { changes += 1 }
            controller.add([dir.appendingPathComponent("img3.png"), dir.appendingPathComponent("img1.png"), dir.appendingPathComponent("img1.png")])
            try expectEqual(controller.inputs.count, 2, "duplicates ignored")
            controller.sortByName()
            try expectEqual(controller.inputs.first?.lastPathComponent, "img1.png")
            controller.remove(at: [0])
            try expectEqual(controller.inputs.map(\.lastPathComponent), ["img3.png"])
            controller.removeAll()
            try expect(controller.inputs.isEmpty && controller.root == nil)
            try expect(changes >= 4)
        }
        t("Presets save, list, load and delete") {
            let store = PresetStore(directory: try tempDirectory())
            var settings = BatchSettings()
            settings.pattern = "x_##"
            settings.steps = [ProcessingStep(.watermark, text: "©", colorHex: "#000000")]
            try store.save(settings, as: "Web/export")
            try expectEqual(store.names, ["Web-export"])
            try expectEqual(try store.load("Web/export"), settings)
            try store.delete("Web/export")
            try expect(store.names.isEmpty)
            try expect(PresetStore.defaultDirectory().path.contains("Presets"))
        }
    }

    static func windowTests(_ t: TestRunner) {
        t("Batch window binds settings, previews names and runs") {
            let dir = try Fixtures.folder(count: 2)
            let out = try tempDirectory()
            let window = BatchWindowController(prefs: Preferences(defaults: testDefaults()), presets: PresetStore(directory: try tempDirectory()))
            window.add([dir])
            try expectEqual(window.numberOfRows(in: window.table), 2)
            window.setMode(2)
            try expectEqual(window.modeButtons[2].state, .on)
            window.patternField.stringValue = "shot_##"
            window.patternField.sendAction(window.patternField.action, to: window.patternField.target)
            try expectEqual(window.cellText(row: 0, column: "new"), "shot_01.jpg")
            try expectEqual(window.cellText(row: 0, column: "name"), "img1.png")
            try expect(window.tableView(window.table, viewFor: nil, row: 0) is NSTableCellView)
            window.setFormat(OutputFormat.available.firstIndex(of: .png)!)
            try expectEqual(window.controller.settings.format, .png)
            window.setOutput(out.path)
            try expectEqual(window.outputField.stringValue, out.path)
            window.outputField.stringValue = ""
            window.outputField.sendAction(window.outputField.action, to: window.outputField.target)
            try expect(window.controller.settings.outputFolder == nil)
            window.setOutput(out.path)
            Dialogs.confirmOverride = { _ in false }
            window.start()
            waitUntil { !window.controller.isRunning && !window.lastReport.isEmpty }
            Dialogs.confirmOverride = { _ in true }
            try expect(window.lastReport.contains("2 processed"))
            try expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("shot_01.png").path))
            window.showProgress(1, 2)
            try expectEqual(window.progressLabel.stringValue, "1 / 2")
            window.togglePause()
            try expectEqual(window.pauseButton.title, "Resume")
            window.togglePause()
            window.table.selectRowIndexes([0], byExtendingSelection: false)
            window.removeSelected()
            try expectEqual(window.controller.inputs.count, 1)
            try expectEqual(window.tableView(window.table, validateDrop: NSDraggingInfoStub(), proposedRow: 0, proposedDropOperation: .on), .copy)
            try expect(!window.tableView(window.table, acceptDrop: NSDraggingInfoStub(), row: 0, dropOperation: .on))
            window.startOrStop()
            window.startOrStop()
            waitUntil { !window.controller.isRunning }
        }
        t("Batch window options, presets and steps editor") {
            let presets = PresetStore(directory: try tempDirectory())
            let window = BatchWindowController(prefs: Preferences(defaults: testDefaults()), presets: presets)
            window.showFormatOptions()
            (window.activeDialog as? FormDialog)?.ok(nil)
            window.showRenameOptions()
            (window.activeDialog as? FormDialog)?.ok(nil)
            TextPrompt.override = { _ in "Small JPEG" }
            window.savePreset()
            TextPrompt.override = nil
            try expectEqual(presets.names, ["Small JPEG"])
            window.loadPreset("Small JPEG")
            window.loadPreset("missing")
            window.showStepsEditor()
            let editor = window.activeDialog as! StepsListEditor
            editor.addStep(0)
            editor.addStep(1)
            editor.addStep(9)
            try expectEqual(editor.steps.map(\.kind), [.resize, .sharpen])
            try expectEqual(editor.numberOfRows(in: editor.table), 2)
            try expect(editor.tableView(editor.table, viewFor: nil, row: 0) is NSTableCellView)
            editor.moveSelected(by: -1)
            try expectEqual(editor.steps.first?.kind, .sharpen)
            editor.moveSelected(by: -1)
            editor.editSelected()
            editor.editor?.form.ok(nil)
            editor.doubleClicked()
            editor.replace(0, with: ProcessingStep(.blur))
            editor.select(0)
            editor.removeSelected()
            try expectEqual(editor.steps.count, 1)
            editor.table.deselectAll(nil)
            editor.removeSelected()
            editor.form.ok(nil)
            try expectEqual(window.controller.settings.steps.count, 1)
            try expect(window.controller.settings.useSteps)
            try expect(window.stepsLabel.stringValue.contains("Resize"))
        }
        t("Step editors expose every field kind") {
            for kind in ProcessingStep.Kind.allCases {
                var applied: ProcessingStep?
                let editor = StepEditor(step: ProcessingStep(kind)) { applied = $0 }
                editor.form.ok(nil)
                try expectEqual(applied?.kind, kind)
            }
            var applied: ProcessingStep?
            let editor = StepEditor(step: ProcessingStep(.watermark)) { applied = $0 }
            _ = editor.form.view
            let rows = StepField.fields[.watermark]!.map { StepEditor.row($0, editor.step) { change in _ = change(editor.step) } }
            try expectEqual(rows.count, 5)
            let resizeRows = StepField.fields[.resize]!.map { StepEditor.row($0, ProcessingStep(.resize)) { _ in } }
            for (_, view) in resizeRows + rows {
                guard let control = (view as? NSControl) else { continue }
                control.sendAction(control.action, to: control.target)
            }
            editor.form.ok(nil)
            try expect(applied != nil)
        }
        t("App delegate opens the batch window with the current file") {
            let dir = try Fixtures.folder(count: 1)
            let delegate = AppDelegate()
            delegate.open([dir.appendingPathComponent("img1.png")])
            waitUntil { delegate.windows.viewers.first?.imageDocument != nil }
            delegate.showBatchConversion(nil)
            try expectEqual(delegate.batch.controller.inputs.count, 1)
            delegate.batch.close()
            delegate.windows.viewers.forEach { $0.close() }
        }
    }
}
