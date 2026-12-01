import AppKit
import ObjectiveC

/// Target object that forwards a control's action to a closure. Retained by the control itself.
final class ActionTarget: NSObject {
    private static var key = 0
    let handler: (NSControl) -> Void

    init(_ handler: @escaping (NSControl) -> Void) {
        self.handler = handler
    }

    @objc func fire(_ sender: NSControl) {
        handler(sender)
    }

    static func attach(to control: NSControl, _ handler: @escaping (NSControl) -> Void) {
        let target = ActionTarget(handler)
        objc_setAssociatedObject(control, &key, target, .OBJC_ASSOCIATION_RETAIN)
        control.target = target
        control.action = #selector(fire(_:))
    }
}

/// The one look for every text input in the app: rounded bezel, standard size and font, a single line that scrolls.
public enum TextInput {
    public static func field(_ text: String = "", placeholder: String? = nil) -> NSTextField {
        let field = style(NSTextField(string: text))
        field.placeholderString = placeholder
        return field
    }

    public static func search(placeholder: String) -> NSSearchField {
        let field = style(NSSearchField())
        field.placeholderString = placeholder
        return field
    }

    @discardableResult
    public static func style<Field: NSTextField>(_ field: Field) -> Field {
        field.controlSize = .regular
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        guard !(field is NSSearchField) else { return field }
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        return field
    }
}

/// Factory for small form controls wired to closures.
public enum Controls {
    public static func number(_ value: Double, width: CGFloat = 80, _ onChange: @escaping (Double) -> Void) -> NSTextField {
        let field = TextInput.field(MetadataFormat.trimmed(value))
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        field.cell?.sendsActionOnEndEditing = true
        ActionTarget.attach(to: field) { onChange($0.doubleValue) }
        return field
    }

    public static func popup(_ titles: [String], selected: Int = 0, _ onChange: @escaping (Int) -> Void) -> NSPopUpButton {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: titles)
        popup.selectItem(at: selected)
        ActionTarget.attach(to: popup) { onChange(($0 as? NSPopUpButton)?.indexOfSelectedItem ?? 0) }
        return popup
    }

    public static func checkbox(_ title: String, on: Bool, _ onChange: @escaping (Bool) -> Void) -> NSButton {
        let box = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        box.state = on ? .on : .off
        ActionTarget.attach(to: box) { onChange(($0 as? NSButton)?.state == .on) }
        return box
    }

    public static func button(_ title: String, _ onClick: @escaping () -> Void) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        ActionTarget.attach(to: button) { _ in onClick() }
        return button
    }

    public static func colorWell(_ hex: String, _ onChange: @escaping (String) -> Void) -> NSColorWell {
        let well = NSColorWell()
        well.color = NSColor(hexString: hex) ?? .white
        well.widthAnchor.constraint(equalToConstant: 44).isActive = true
        ActionTarget.attach(to: well) { onChange((($0 as? NSColorWell)?.color ?? .white).hexString) }
        return well
    }

    public static func slider(min: Double, max: Double, value: Double, _ onChange: @escaping (Double) -> Void) -> NSSlider {
        let slider = NSSlider(value: value, minValue: min, maxValue: max, target: nil, action: nil)
        slider.isContinuous = true
        slider.widthAnchor.constraint(equalToConstant: 220).isActive = true
        ActionTarget.attach(to: slider) { onChange($0.doubleValue) }
        return slider
    }

    public static func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 8
        return stack
    }
}

/// A titled form shown as a sheet, with Cancel and a default OK button.
public final class FormDialog: NSViewController {
    let heading: String
    let rows: [(String, NSView)]
    let okTitle: String
    public var onOK: (() -> Void)?
    public var onCancel: (() -> Void)?

    public init(title: String, rows: [(String, NSView)], okTitle: String = "OK") {
        heading = title
        self.rows = rows
        self.okTitle = okTitle
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) { nil }

    public override func loadView() {
        let titleLabel = NSTextField(labelWithString: heading)
        titleLabel.font = .boldSystemFont(ofSize: 13)
        let grid = FormDialog.makeGrid(rows)
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let ok = NSButton(title: okTitle, target: self, action: #selector(ok(_:)))
        ok.keyEquivalent = "\r"
        let buttons = Controls.row([NSView(), cancel, ok])
        let stack = NSStackView(views: [titleLabel, grid, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        buttons.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        view = stack
    }

    static func makeGrid(_ rows: [(String, NSView)]) -> NSGridView {
        guard !rows.isEmpty else { return NSGridView() }
        let labels = rows.map { NSTextField(labelWithString: $0.0) }
        let grid = NSGridView(views: zip(labels, rows).map { [$0, $1.1] })
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = labels.map { $0.intrinsicContentSize.width }.max() ?? 0
        grid.rowSpacing = 8
        return grid
    }

    @objc public func ok(_ sender: Any?) {
        // Commit the field being edited: clicking OK does not end editing, so a typed value would be lost.
        view.window?.makeFirstResponder(nil)
        onOK?()
        dismissSheet()
    }

    @objc public func cancel(_ sender: Any?) {
        onCancel?()
        dismissSheet()
    }

    /// Shows as a sheet on `window` (or as a normal window when there is none).
    public func present(in window: NSWindow?) {
        let sheet = NSWindow(contentViewController: self)
        sheet.setContentSize(view.fittingSize)
        guard let parent = window else { return sheet.makeKeyAndOrderFront(nil) }
        parent.beginSheet(sheet)
    }

    func dismissSheet() {
        guard let sheet = view.window else { return }
        sheet.sheetParent?.endSheet(sheet)
        sheet.orderOut(nil)
    }
}
