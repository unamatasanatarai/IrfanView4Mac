import AppKit

/// Quitting with the keyboard shortcut needs a second press within `interval`, so a stray ⌘Q never closes the app.
/// Quit chosen with the mouse (app menu, Dock menu) or sent by the system (logout, Apple Event) quits at once.
public final class QuitGuard {
    let interval: TimeInterval
    let now: () -> Date
    let quitShortcut: () -> KeyShortcut?
    private(set) var firstPress: Date?
    let hint = QuitHint()

    public init(interval: TimeInterval = 1.5, now: @escaping () -> Date = Date.init, quitShortcut: @escaping () -> KeyShortcut? = QuitGuard.currentShortcut) {
        self.interval = interval
        self.now = now
        self.quitShortcut = quitShortcut
    }

    public static func currentShortcut() -> KeyShortcut? {
        CommandCatalog.descriptor(id: "app.quit").flatMap { ShortcutStore.shared.shortcut(for: $0) }
    }

    /// True when the app may quit for the event that triggered the request.
    public func allowsQuit(for event: NSEvent?) -> Bool {
        guard let shortcut = pressedQuitShortcut(event) else { return true }
        let confirmed = firstPress.map { now().timeIntervalSince($0) <= interval } ?? false
        firstPress = confirmed ? nil : now()
        if !confirmed { hint.show("Press \(shortcut.displayString) again to quit", for: interval) }
        return confirmed
    }

    /// The quit shortcut when `event` is that key press (not ⌘W closing the last window, not a mouse click).
    func pressedQuitShortcut(_ event: NSEvent?) -> KeyShortcut? {
        guard let event = event, event.type == .keyDown, let shortcut = quitShortcut(), shortcut.matches(event) else { return nil }
        return shortcut
    }
}

/// A small rounded message near the top of the screen that fades out on its own.
final class QuitHint {
    let label = NSTextField(labelWithString: "")
    lazy var panel: NSPanel = makePanel()

    func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 44), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hasShadow = true
        let box = NSVisualEffectView()
        box.material = .hudWindow
        box.state = .active
        box.maskImage = QuitHint.roundedMask(radius: 10)
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        label.centerXAnchor.constraint(equalTo: box.centerXAnchor).isActive = true
        label.centerYAnchor.constraint(equalTo: box.centerYAnchor).isActive = true
        panel.contentView = box
        return panel
    }

    /// A stretchable rounded-rectangle mask, so the panel (and its shadow) has rounded corners and no square edge.
    static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    func show(_ text: String, for duration: TimeInterval) {
        label.stringValue = text
        let width = label.intrinsicContentSize.width + 40
        let screen = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: screen.midX - width / 2, y: screen.maxY - 120, width: width, height: 44), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        panel.invalidateShadow()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in self?.hide(text) }
    }

    func hide(_ text: String) {
        guard label.stringValue == text else { return }
        panel.animator().alphaValue = 0
    }
}
