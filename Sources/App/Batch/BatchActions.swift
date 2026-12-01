import AppKit

/// Buttons of the batch dialog.
extension BatchWindowController {
    func showFormatOptions() {
        let encode = controller.settings.encode
        var edited = encode
        let form = FormDialog(title: "\(controller.settings.format.displayName) options", rows: [
            ("Quality:", Controls.slider(min: 5, max: 100, value: encode.quality * 100) { edited.quality = $0 / 100 }),
            ("", Controls.checkbox("Progressive JPEG", on: encode.progressive) { edited.progressive = $0 }),
            ("", Controls.checkbox("Keep EXIF / IPTC / XMP metadata", on: encode.keepMetadata) { edited.keepMetadata = $0 }),
            ("DPI (0 = keep):", Controls.number(encode.dpi ?? 0) { edited.dpi = $0 > 0 ? $0 : nil })
        ])
        form.onOK = { [weak self] in self?.controller.update { $0.encode = edited } }
        present(form)
    }

    func showRenameOptions() {
        let s = controller.settings
        var edited = s
        var first = s.replacements.first ?? Replacement(find: "", replace: "")
        let form = FormDialog(title: "Batch rename options", rows: [
            ("Counter starts at:", Controls.number(Double(s.counterStart)) { edited.counterStart = Int($0) }),
            ("Counter step:", Controls.number(Double(s.counterStep)) { edited.counterStep = max(1, Int($0)) }),
            ("Digits for $C:", Controls.number(Double(s.padding)) { edited.padding = max(1, Int($0)) }),
            ("Replace text:", FileSearchDialog.text { first.find = $0 }.withValue(first.find)),
            ("With:", FileSearchDialog.text { first.replace = $0 }.withValue(first.replace)),
            ("", Controls.checkbox("Regular expression", on: first.isRegex) { first.isRegex = $0 }),
            ("Name case:", Controls.popup(TextCase.allCases.map(\.title), selected: s.nameCase.rawValue) { edited.nameCase = TextCase.allCases[$0] }),
            ("Extension case:", Controls.popup(TextCase.allCases.map(\.title), selected: s.extensionCase.rawValue) { edited.extensionCase = TextCase.allCases[$0] })
        ])
        form.onOK = { [weak self] in
            edited.replacements = first.find.isEmpty ? [] : [first]
            self?.controller.update { $0 = edited }
        }
        present(form)
    }

    func showStepsEditor() {
        let editor = StepsListEditor(steps: controller.settings.steps) { [weak self] steps in
            self?.controller.update { $0.steps = steps; $0.useSteps = $0.useSteps || !steps.isEmpty }
        }
        activeDialog = editor
        editor.form.present(in: window)
    }

    func present(_ form: FormDialog) {
        activeDialog = form
        form.present(in: window)
    }

    func chooseOutput() {
        OpenPanels.chooseFolder(prompt: "Choose") { [weak self] url in self?.setOutput(url.path) }
    }

    func chooseInputs() {
        OpenPanels.chooseImages { [weak self] urls in self?.add(urls) }
    }

    // MARK: Presets

    func reloadPresets() {
        presetPopup.removeAllItems()
        presetPopup.addItems(withTitles: ["Choose…"] + presets.names)
    }

    func loadPreset(_ name: String) {
        guard let settings = try? presets.load(name) else { return }
        controller.update { $0 = settings }
        syncControls()
    }

    func savePreset() {
        guard let name = TextPrompt.ask("Save these settings as:", defaultValue: "My preset", in: window), !name.isEmpty else { return }
        Dialogs.attempt(in: window) { try presets.save(controller.settings, as: name) }
        reloadPresets()
    }

    // MARK: Running

    func startOrStop() {
        controller.isRunning ? controller.runner.cancel() : start()
    }

    /// Asks before overwriting, then runs with progress in the bottom bar.
    func start() {
        guard !controller.inputs.isEmpty else { return }
        controller.refreshPlan()
        let confirmed = !controller.willOverwrite || Dialogs.confirm("Some existing files will be overwritten.", info: "Overwritten files cannot be restored.", ok: "Overwrite")
        guard confirmed else { return }
        startButton.title = "Stop"
        progress.doubleValue = 0
        controller.start(threads: prefs.value(PrefKeys.batchThreads), progress: { [weak self] done, total in
            self?.showProgress(done, total)
        }, finish: { [weak self] results, cancelled in
            self?.finished(results, cancelled: cancelled)
        })
    }

    func showProgress(_ done: Int, _ total: Int) {
        progress.maxValue = Double(max(1, total))
        progress.doubleValue = Double(done)
        progressLabel.stringValue = "\(done) / \(total)"
    }

    func togglePause() {
        controller.runner.isPaused ? controller.runner.resume() : controller.runner.pause()
        pauseButton.title = controller.runner.isPaused ? "Resume" : "Pause"
    }

    func finished(_ results: [BatchResult], cancelled: Bool) {
        startButton.title = "Start Batch"
        pauseButton.title = "Pause"
        lastReport = BatchController.report(results, cancelled: cancelled)
        progressLabel.stringValue = lastReport.components(separatedBy: "\n").first ?? ""
        controller.refreshPlan()
        guard Dialogs.confirm(lastReport, info: "Open the output folder?", ok: "Open Folder") else { return }
        _ = controller.outputFolder.map { NSWorkspace.shared.open($0) }
    }
}

/// "Advanced options": an ordered list of processing steps with add, edit, remove and reorder.
public final class StepsListEditor: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    public private(set) var steps: [ProcessingStep]
    let table = NSTableView()
    public let form: FormDialog
    var editor: StepEditor?

    public init(steps: [ProcessingStep], apply: @escaping ([ProcessingStep]) -> Void) {
        self.steps = steps
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 220))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.widthAnchor.constraint(equalToConstant: 360).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 220).isActive = true
        var this: StepsListEditor?
        let add = Controls.popup(["Add step…"] + ProcessingStep.Kind.allCases.map { StepCatalog.titles[$0] ?? $0.rawValue }) { i in this?.addStep(i) }
        let buttons = Controls.row([add, Controls.button("Edit…") { this?.editSelected() }, Controls.button("Remove") { this?.removeSelected() },
                                    Controls.button("↑") { this?.moveSelected(by: -1) }, Controls.button("↓") { this?.moveSelected(by: 1) }])
        form = FormDialog(title: "Advanced options (applied in this order)", rows: [("Steps:", scroll), ("", buttons)])
        super.init()
        this = self
        let column = NSTableColumn(identifier: .init("step"))
        column.width = 340
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        form.onOK = { this.map { apply($0.steps) } }
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { steps.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        NSTextField(labelWithString: "\(row + 1). \(steps[row].title)")
    }

    func addStep(_ popupIndex: Int) {
        guard popupIndex > 0 else { return }
        steps.append(ProcessingStep(ProcessingStep.Kind.allCases[popupIndex - 1]))
        table.reloadData()
        select(steps.count - 1)
    }

    func select(_ row: Int) {
        table.selectRowIndexes([row], byExtendingSelection: false)
    }

    var selected: Int? {
        let row = table.selectedRow
        return row >= 0 && row < steps.count ? row : nil
    }

    @objc func doubleClicked() { editSelected() }

    func editSelected() {
        guard let row = selected else { return }
        let editor = StepEditor(step: steps[row]) { [weak self] step in self?.replace(row, with: step) }
        self.editor = editor
        editor.form.present(in: table.window)
    }

    func replace(_ row: Int, with step: ProcessingStep) {
        steps[row] = step
        table.reloadData()
    }

    func removeSelected() {
        guard let row = selected else { return }
        steps.remove(at: row)
        table.reloadData()
    }

    func moveSelected(by delta: Int) {
        guard let row = selected, steps.indices.contains(row + delta) else { return }
        steps.swapAt(row, row + delta)
        table.reloadData()
        select(row + delta)
    }
}
