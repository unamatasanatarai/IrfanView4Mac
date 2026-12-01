import AppKit

/// Image > Resize / Resample.
public final class ResizeDialog {
    public private(set) var model: ResizeModel
    let widthField: NSTextField
    let heightField: NSTextField
    let summary = NSTextField(labelWithString: "")
    public let form: FormDialog
    var apply: ((ResizeModel) -> Void)?

    public init(original: CGSize, filter: ResampleFilter, apply: @escaping (ResizeModel) -> Void) {
        let model = ResizeModel(original: original, filter: filter)
        self.model = model
        self.apply = apply
        var this: ResizeDialog?
        widthField = Controls.number(model.width) { this?.widthChanged($0) }
        heightField = Controls.number(model.height) { this?.heightChanged($0) }
        let unit = Controls.popup(["pixels", "percent"]) { this?.unitChanged($0) }
        let presets = Controls.popup(["Choose…"] + ResizeModel.presets.map(\.title)) { this?.presetChosen($0) }
        let filters = Controls.popup(ResampleFilter.allCases.map(\.displayName), selected: ResampleFilter.allCases.firstIndex(of: filter) ?? 0) { this?.model.filter = ResampleFilter.allCases[$0] }
        let aspect = Controls.checkbox("Preserve aspect ratio", on: true) { this?.model.keepAspect = $0 }
        form = FormDialog(title: "Resize / Resample", rows: [
            ("Width:", Controls.row([widthField, unit])), ("Height:", heightField), ("", aspect),
            ("Common sizes:", presets), ("Resample filter:", filters), ("", summary)
        ])
        this = self
        form.onOK = { this?.confirm() }
        refresh()
    }

    func widthChanged(_ value: Double) { model.setWidth(value); refresh() }
    func heightChanged(_ value: Double) { model.setHeight(value); refresh() }

    func unitChanged(_ index: Int) {
        model.setUnit(ResizeModel.Unit.allCases[index])
        refresh()
    }

    func presetChosen(_ index: Int) {
        guard index > 0 else { return }
        model.apply(ResizeModel.presets[index - 1])
        refresh()
    }

    func refresh() {
        widthField.stringValue = MetadataFormat.trimmed(model.width)
        heightField.stringValue = MetadataFormat.trimmed(model.height)
        summary.stringValue = model.summary
    }

    func confirm() {
        apply?(model)
    }
}

/// Image > Canvas Size.
public final class CanvasDialog {
    public private(set) var model: CanvasModel
    let widthField: NSTextField
    let heightField: NSTextField
    var anchorButtons: [NSButton] = []
    public let form: FormDialog

    public init(original: CGSize, apply: @escaping (CanvasModel) -> Void) {
        let model = CanvasModel(original: original)
        self.model = model
        var this: CanvasDialog?
        widthField = Controls.number(Double(model.width)) { this?.model.width = Int($0) }
        heightField = Controls.number(Double(model.height)) { this?.model.height = Int($0) }
        let margin = Controls.number(0) { this?.marginChanged(Int($0)) }
        let color = Controls.colorWell(model.fillHex) { this?.model.fillHex = $0 }
        let transparent = Controls.checkbox("Transparent", on: false) { this?.model.transparent = $0 }
        form = FormDialog(title: "Canvas Size", rows: [
            ("Width:", widthField), ("Height:", heightField), ("Add on each side:", margin),
            ("Anchor:", NSView()), ("Fill:", Controls.row([color, transparent]))
        ])
        this = self
        anchorButtons = Anchor.allCases.map { anchor in Controls.button(" ") { this?.select(anchor) } }
        anchorButtons.forEach { $0.widthAnchor.constraint(equalToConstant: 36).isActive = true }
        form.onOK = { this.map { apply($0.confirmedModel()) } }
        _ = form.view
        installAnchorGrid()
        select(.center)
    }

    func installAnchorGrid() {
        let grid = NSGridView(views: (0..<3).map { row in (0..<3).map { anchorButtons[row * 3 + $0] } })
        grid.rowSpacing = 2
        grid.columnSpacing = 2
        let formGrid = (form.view as? NSStackView)?.arrangedSubviews.compactMap { $0 as? NSGridView }.first
        formGrid?.cell(atColumnIndex: 1, rowIndex: 3).contentView = grid
    }

    /// The model with the size exactly as the fields show it.
    func confirmedModel() -> CanvasModel {
        model.width = widthField.integerValue
        model.height = heightField.integerValue
        return model
    }

    func marginChanged(_ pixels: Int) {
        model.addMargin(pixels)
        widthField.integerValue = model.width
        heightField.integerValue = model.height
    }

    func select(_ anchor: Anchor) {
        model.anchor = anchor
        for (i, button) in anchorButtons.enumerated() {
            button.title = i == anchor.rawValue ? "●" : " "
        }
    }
}

/// Edit > Crop / Straighten: exact selection coordinates with aspect presets; the canvas selection follows.
public final class CropDialog {
    public private(set) var model: CropModel
    let fields: [NSTextField]
    public let form: FormDialog
    let onSelection: (CGRect, CGFloat?) -> Void

    public init(imageSize: CGSize, selection: CGRect?, onSelection: @escaping (CGRect, CGFloat?) -> Void, apply: @escaping (CGRect) -> Void) {
        model = CropModel(imageSize: imageSize, rect: selection)
        self.onSelection = onSelection
        var this: CropDialog?
        let r = model.rect
        fields = [r.minX, r.minY, r.width, r.height].map { value in Controls.number(Double(value)) { _ in this?.fieldsChanged() } }
        let aspect = Controls.popup(CropModel.aspectPresets.map(\.title)) { this?.aspectChosen($0) }
        form = FormDialog(title: "Crop", rows: [
            ("Aspect ratio:", aspect), ("Left (X):", fields[0]), ("Top (Y):", fields[1]), ("Width:", fields[2]), ("Height:", fields[3]),
            ("", Controls.row([Controls.button("Maximize") { this?.maximize() }, Controls.button("Center") { this?.center() }]))
        ], okTitle: "Crop")
        this = self
        form.onOK = { this.map { apply($0.model.rect) } }
        sync()
    }

    func fieldsChanged() {
        let v = fields.map { CGFloat($0.doubleValue) }
        model.set(x: v[0], y: v[1], width: v[2], height: v[3])
        sync()
    }

    func aspectChosen(_ index: Int) {
        model.setAspect(CropModel.aspectPresets[index].ratio)
        sync()
    }

    func maximize() { model.maximize(); sync() }
    func center() { model.center(); sync() }

    func sync() {
        let r = model.rect
        zip(fields, [r.minX, r.minY, r.width, r.height]).forEach { $0.stringValue = MetadataFormat.trimmed(Double($1)) }
        onSelection(r, model.ratio)
    }
}

/// Image > Custom Rotation / Straighten, with a live preview on the canvas.
public final class RotateDialog {
    public private(set) var model = RotateModel()
    let angleField: NSTextField
    let slider: NSSlider
    public let form: FormDialog
    let preview: (RotateModel) -> Void

    public init(preview: @escaping (RotateModel) -> Void, apply: @escaping (RotateModel) -> Void, cancel: @escaping () -> Void) {
        self.preview = preview
        var this: RotateDialog?
        angleField = Controls.number(0) { this?.angleChanged($0) }
        slider = Controls.slider(min: -45, max: 45, value: 0) { this?.angleChanged($0) }
        let mode = Controls.popup(["Rotate and enlarge canvas", "Straighten (crop empty corners)"]) { this?.modeChanged($0) }
        let color = Controls.colorWell("#FFFFFF") { this?.colorChanged($0) }
        let transparent = Controls.checkbox("Transparent", on: false) { this?.transparencyChanged($0) }
        form = FormDialog(title: "Custom Rotation / Straighten", rows: [
            ("Angle (°, + = clockwise):", Controls.row([angleField, slider])), ("Mode:", mode),
            ("Background:", Controls.row([color, transparent]))
        ])
        this = self
        form.onOK = { this.map { apply($0.model) } }
        form.onCancel = cancel
    }

    func angleChanged(_ value: Double) {
        model.degrees = CGFloat(max(-360, min(360, value)))
        angleField.stringValue = MetadataFormat.trimmed(Double(model.degrees))
        slider.doubleValue = Double(model.degrees)
        preview(model)
    }

    func modeChanged(_ index: Int) {
        model.mode = RotateModel.Mode(rawValue: index) ?? .expand
        preview(model)
    }

    func colorChanged(_ hex: String) {
        model.backgroundHex = hex
        preview(model)
    }

    func transparencyChanged(_ transparent: Bool) {
        model.backgroundHex = transparent ? nil : "#FFFFFF"
        preview(model)
    }
}
