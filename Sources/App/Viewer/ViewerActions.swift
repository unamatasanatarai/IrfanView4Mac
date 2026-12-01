import AppKit

/// Navigation, zoom and view menu actions of the viewer.
extension ViewerWindowController {
    @objc func nextImage(_ sender: Any?) { navigate(.next) }
    @objc func previousImage(_ sender: Any?) { navigate(.previous) }
    @objc func firstImage(_ sender: Any?) { navigate(.first) }
    @objc func lastImage(_ sender: Any?) { navigate(.last) }
    @objc func randomImage(_ sender: Any?) { navigate(.random) }

    @objc func goToImage(_ sender: Any?) {
        let prompt = "Go to image (1–\(navigator.count)):"
        guard let text = TextPrompt.ask(prompt, defaultValue: "\((navigator.index ?? 0) + 1)", in: window),
              let index = ViewerToolbar.parsePosition(text) else { return }
        navigate(.index(index))
    }

    @objc func reloadImage(_ sender: Any?) {
        guard confirmDiscardChanges(), let current = navigator.current else { return }
        loader.invalidate(current)
        navigator.reload(scan(current.deletingLastPathComponent()))
        if navigator.index == nil { navigator = ImageNavigator(files: navigator.files, current: navigator.files.first) }
        showCurrent()
    }

    // MARK: Zoom

    @objc func zoomIn(_ sender: Any?) { canvas.zoomStep(up: true) }
    @objc func zoomOut(_ sender: Any?) { canvas.zoomStep(up: false) }
    @objc func zoomToFit(_ sender: Any?) { canvas.apply(.fitWindow) }
    @objc func zoomToActualSize(_ sender: Any?) { canvas.apply(.actual) }
    @objc func zoomTo200(_ sender: Any?) { canvas.setScale(2) }
    @objc func zoomToFitWidth(_ sender: Any?) { canvas.apply(.fitWidth) }
    @objc func zoomToFitHeight(_ sender: Any?) { canvas.apply(.fitHeight) }

    @objc func zoomToPreset(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag, tag > 0 else { return }
        canvas.setScale(CGFloat(tag) / 100)
    }

    @objc func toggleLockZoom(_ sender: Any?) {
        canvas.lockZoom.toggle()
    }

    /// Resizes the window so the image is shown at its current zoom, limited to the screen.
    @objc func fitWindowToImage(_ sender: Any?) {
        guard let window = window, let doc = imageDocument else { return }
        let scale = canvas.zoom.mode == .none ? canvas.zoom.scale : 1
        window.setContentSize(WindowFitting.contentSize(image: CGSize(width: doc.pixelWidth, height: doc.pixelHeight), scale: scale,
                                                        chrome: chromeHeight(), limit: WindowFitting.screenLimit(window)))
        canvas.setScale(scale)
    }

    func chromeHeight() -> CGFloat {
        statusBar.isHidden ? 0 : StatusBarView.height
    }

    // MARK: View toggles

    @objc func toggleStatusBar(_ sender: Any?) {
        prefs.set(statusBar.isHidden, for: PrefKeys.showStatusBar)
    }

    /// Tab: hides the toolbar and status bar for an uncluttered view, or brings both back.
    @objc func toggleInterface(_ sender: Any?) {
        let show = statusBar.isHidden && window?.toolbar?.isVisible == false
        prefs.set(show, for: PrefKeys.showToolbar)
        prefs.set(show, for: PrefKeys.showStatusBar)
    }

    @objc func toggleAlwaysOnTop(_ sender: Any?) {
        window?.level = window?.level == .floating ? .normal : .floating
    }

    @objc func toggleFullScreenView(_ sender: Any?) {
        fullscreen.toggle()
    }

    @objc func startSlideshow(_ sender: Any?) {
        fullscreen.startSlideshow()
    }

    // MARK: Information

    @objc func showImageInfo(_ sender: Any?) {
        MetadataPanelController.shared.show(info: imageDocument?.info, scope: .all)
    }

    @objc func showMetadata(_ sender: Any?) {
        MetadataPanelController.shared.show(info: imageDocument?.info, scope: .metadata)
    }
}

public enum WindowFitting {
    static func screenLimit(_ window: NSWindow) -> CGSize {
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
        return window.contentRect(forFrameRect: visible).size
    }

    /// Content size that shows `image` at `scale` plus the status bar, capped to `limit`.
    public static func contentSize(image: CGSize, scale: CGFloat, chrome: CGFloat, limit: CGSize) -> CGSize {
        CGSize(width: max(360, min(limit.width, (image.width * scale).rounded())),
               height: max(240, min(limit.height, (image.height * scale).rounded() + chrome)))
    }
}

public enum TextPrompt {
    /// Hook so tests can answer prompts without UI.
    public static var override: ((String) -> String?)?

    public static func ask(_ message: String, defaultValue: String, in window: NSWindow?) -> String? {
        if let override = override { return override(message) }
        let alert = NSAlert()
        alert.messageText = message
        let field = NSTextField(string: defaultValue)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
