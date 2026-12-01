import AppKit
import QuartzCore

/// What to draw over the image in full screen.
public enum OverlayMode: String, CaseIterable {
    case none, filename, details
}

public enum OverlayFormatter {
    /// IrfanView-like full-screen text: file name and position, optionally size and EXIF summary.
    public static func text(mode: OverlayMode, info: ImageInfo?, position: String, zoomPercent: Int) -> String {
        guard mode != .none, let info = info else { return "" }
        let name = "\(info.url.lastPathComponent)   \(position)"
        guard mode == .details else { return name }
        let size = "\(info.pixelWidth) x \(info.pixelHeight)  ·  \(zoomPercent)%  ·  \(StatusFormatter.bytes(info.fileSize))"
        let exif = MetadataSummary.shortLine(info.properties)
        return [name, size, exif].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// Slideshow settings and the decision of what to show next.
public struct SlideshowPlan: Equatable {
    public var interval: TimeInterval
    public var loop: Bool
    public var shuffle: Bool

    /// The step for the next slide, or nil when the show is over.
    public func nextStep(isAtEnd: Bool) -> NavigationStep? {
        if shuffle { return .random }
        return isAtEnd && !loop ? nil : .next
    }
}

/// Full-screen transitions between images.
public enum SlideTransition: String, CaseIterable {
    case none, fade, slide, zoom

    public func animation(forward: Bool) -> CATransition? {
        guard self != .none else { return nil }
        let t = CATransition()
        t.duration = 0.35
        t.type = self == .slide ? .push : .fade
        t.subtype = forward ? .fromRight : .fromLeft
        return t
    }
}

/// Borderless window covering a screen; Escape leaves full screen.
final class FullscreenWindow: NSWindow {
    var onExit: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onExit?()
    }

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 53 else { return super.keyDown(with: event) }
        onExit?()
    }
}

/// Moves the viewer's canvas into a borderless full-screen window, with a text overlay and an optional slideshow.
public final class FullscreenController {
    unowned let viewer: ViewerWindowController
    public private(set) var isActive = false
    public private(set) var isSlideshowRunning = false
    var window: FullscreenWindow?
    let overlay = NSTextField(labelWithString: "")
    var timer: Timer?
    var savedBackground: NSColor?

    init(viewer: ViewerWindowController) {
        self.viewer = viewer
        overlay.font = .boldSystemFont(ofSize: 14)
        overlay.textColor = .white
        overlay.shadow = FullscreenController.textShadow
        overlay.maximumNumberOfLines = 3
    }

    static let textShadow: NSShadow = {
        let shadow = NSShadow()
        shadow.shadowColor = .black
        shadow.shadowBlurRadius = 3
        return shadow
    }()

    var prefs: Preferences { viewer.prefs }

    public func toggle() {
        isActive ? exit() : enter()
    }

    public func enter() {
        guard !isActive, let screen = viewer.window?.screen ?? NSScreen.main else { return }
        isActive = true
        let fullscreen = makeWindow(on: screen)
        window = fullscreen
        savedBackground = viewer.canvas.backgroundColor
        viewer.canvas.backgroundColor = prefs.color(PrefKeys.fullscreenBackground)
        fullscreen.contentView = FullscreenContentView(canvas: viewer.canvas, overlay: overlay)
        fullscreen.makeKeyAndOrderFront(nil)
        fullscreen.makeFirstResponder(viewer.canvas)
        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
        NSCursor.setHiddenUntilMouseMoves(prefs.value(PrefKeys.hideCursor))
        updateOverlay()
    }

    func makeWindow(on screen: NSScreen) -> FullscreenWindow {
        let window = FullscreenWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .mainMenu
        window.isReleasedWhenClosed = false
        window.onExit = { [weak self] in self?.exit() }
        window.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        return window
    }

    public func exit() {
        guard isActive else { return }
        isActive = false
        stopSlideshow()
        viewer.canvas.backgroundColor = savedBackground ?? viewer.canvas.backgroundColor
        (viewer.window?.contentView as? ViewerContentView)?.restore(canvas: viewer.canvas)
        window?.orderOut(nil)
        window = nil
        NSApp.presentationOptions = []
        viewer.window?.makeKeyAndOrderFront(nil)
        viewer.window?.makeFirstResponder(viewer.canvas)
    }

    // MARK: Slideshow

    var plan: SlideshowPlan {
        SlideshowPlan(interval: max(0.5, prefs.value(PrefKeys.slideshowInterval)), loop: prefs.value(PrefKeys.slideshowLoop),
                      shuffle: prefs.value(PrefKeys.slideshowShuffle))
    }

    public func startSlideshow() {
        enter()
        isSlideshowRunning = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: plan.interval, repeats: true) { [weak self] _ in self?.advance() }
    }

    public func stopSlideshow() {
        timer?.invalidate()
        timer = nil
        isSlideshowRunning = false
    }

    /// Shows the next slide; ends the show (and full screen) after the last image when not looping.
    func advance() {
        let atEnd = viewer.navigator.index == viewer.navigator.count - 1
        guard let step = plan.nextStep(isAtEnd: atEnd) else { return exit() }
        animateTransition(forward: true)
        viewer.navigate(step)
    }

    func animateTransition(forward: Bool) {
        let transition = SlideTransition(rawValue: prefs.value(PrefKeys.slideshowTransition)) ?? .fade
        guard let animation = transition.animation(forward: forward) else { return }
        viewer.canvas.wantsLayer = true
        viewer.canvas.layer?.add(animation, forKey: "slide")
    }

    func updateOverlay() {
        let mode = OverlayMode(rawValue: prefs.value(PrefKeys.fullscreenOverlay)) ?? .filename
        overlay.stringValue = OverlayFormatter.text(mode: mode, info: viewer.imageDocument?.info,
                                                    position: viewer.navigator.positionText, zoomPercent: viewer.canvas.zoom.percent)
        overlay.isHidden = overlay.stringValue.isEmpty
        overlay.sizeToFit()
    }
}

/// Canvas filling the screen with the overlay text in the top-left corner.
final class FullscreenContentView: NSView {
    let canvas: NSView
    let overlay: NSView

    init(canvas: NSView, overlay: NSView) {
        self.canvas = canvas
        self.overlay = overlay
        super.init(frame: .zero)
        addSubview(canvas)
        addSubview(overlay)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        canvas.frame = bounds
        overlay.setFrameOrigin(NSPoint(x: 20, y: bounds.height - overlay.frame.height - 20))
    }
}

extension ViewerContentView {
    /// Puts the canvas back after full screen.
    func restore(canvas view: NSView) {
        addSubview(view, positioned: .below, relativeTo: statusBar)
        needsLayout = true
    }
}
