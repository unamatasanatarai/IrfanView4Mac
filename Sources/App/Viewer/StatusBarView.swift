import AppKit

/// IrfanView-style status bar: fields separated by vertical dividers. Frame-based, so it never constrains the window.
public final class StatusBarView: NSView {
    public static let height: CGFloat = 22
    let label = NSTextField(labelWithString: "")
    public private(set) var fields: [String] = []

    public override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.isSelectable = true
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    public override func layout() {
        super.layout()
        label.frame = NSRect(x: 8, y: (bounds.height - 15) / 2, width: max(0, bounds.width - 16), height: 15)
    }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    public func setFields(_ newFields: [String]) {
        guard newFields != fields else { return }
        fields = newFields
        label.attributedStringValue = StatusBarView.text(newFields)
    }

    static func text(_ fields: [String]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let divider = NSAttributedString(string: "   │   ", attributes: [.foregroundColor: NSColor.tertiaryLabelColor])
        for (i, field) in fields.enumerated() {
            if i > 0 { result.append(divider) }
            result.append(NSAttributedString(string: field, attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
        }
        return result
    }
}
