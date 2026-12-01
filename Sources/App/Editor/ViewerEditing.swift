import AppKit

/// Edit and Image menu actions: rotate, flip, crop, resize, canvas, clipboard, save.
extension ViewerWindowController {
    /// Image edits first; otherwise file actions, so a file moved to the Trash can be brought back with Undo.
    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        let edits = imageDocument?.undoManager
        return edits?.canUndo == true || edits?.canRedo == true ? edits : fileUndo
    }

    /// Applies an undoable pixel edit to the current image.
    @discardableResult
    func edit(_ name: String, _ transform: (CGImage) -> CGImage?) -> Bool {
        imageDocument?.apply(name, transform) ?? false
    }

    @objc func rotateLeft(_ sender: Any?) { edit("Rotate Left") { ImageOps.rotate90($0, clockwise: false) } }
    @objc func rotateRight(_ sender: Any?) { edit("Rotate Right") { ImageOps.rotate90($0, clockwise: true) } }
    @objc func rotate180(_ sender: Any?) { edit("Rotate 180°") { ImageOps.rotate180($0) } }
    @objc func flipHorizontal(_ sender: Any?) { edit("Flip Horizontal") { ImageOps.flip($0, horizontal: true) } }
    @objc func flipVertical(_ sender: Any?) { edit("Flip Vertical") { ImageOps.flip($0, horizontal: false) } }

    @objc func convertToGrayscale(_ sender: Any?) { edit("Grayscale") { Filters.grayscale($0) } }
    @objc func invertColors(_ sender: Any?) { edit("Negative") { Filters.negative($0) } }
    @objc func sharpenImage(_ sender: Any?) { edit("Sharpen") { Filters.sharpen($0) } }

    // MARK: Selection and crop

    @objc public override func selectAll(_ sender: Any?) {
        canvas.selectionTool.set(CGRect(origin: .zero, size: canvas.zoom.imageSize))
    }

    @objc func deselectAll(_ sender: Any?) {
        canvas.selectionTool.clear()
    }

    @objc func cropToSelection(_ sender: Any?) {
        guard let rect = canvas.selectionTool.selection else { return }
        edit("Crop") { ImageOps.crop($0, to: rect) }
    }

    @objc func showCropDialog(_ sender: Any?) {
        guard let doc = imageDocument else { return }
        let size = CGSize(width: doc.pixelWidth, height: doc.pixelHeight)
        let tool = canvas.selectionTool
        let dialog = CropDialog(imageSize: size, selection: tool.selection, onSelection: { rect, ratio in
            tool.aspect = ratio
            tool.set(rect)
        }, apply: { [weak self] rect in
            self?.edit("Crop") { ImageOps.crop($0, to: rect) }
        })
        activeDialog = dialog
        dialog.form.present(in: window)
    }

    // MARK: Dialogs

    @objc func showResizeDialog(_ sender: Any?) {
        guard let doc = imageDocument else { return }
        let filter = prefs.choice(PrefKeys.resampleFilter, as: ResampleFilter.self, fallback: .lanczos)
        let dialog = ResizeDialog(original: CGSize(width: doc.pixelWidth, height: doc.pixelHeight), filter: filter) { [weak self] model in
            self?.applyResize(model)
        }
        activeDialog = dialog
        dialog.form.present(in: window)
    }

    func applyResize(_ model: ResizeModel) {
        let size = model.targetSize
        edit("Resize") { ImageOps.resize($0, width: size.width, height: size.height, filter: model.filter) }
    }

    @objc func showCanvasDialog(_ sender: Any?) {
        guard let doc = imageDocument else { return }
        let dialog = CanvasDialog(original: CGSize(width: doc.pixelWidth, height: doc.pixelHeight)) { [weak self] model in
            self?.applyCanvas(model)
        }
        activeDialog = dialog
        dialog.form.present(in: window)
    }

    func applyCanvas(_ model: CanvasModel) {
        guard model.isValid else { return }
        edit("Canvas Size") { ImageOps.canvas($0, width: model.width, height: model.height, anchor: model.anchor, fill: model.fill) }
    }

    @objc func showRotateDialog(_ sender: Any?) {
        guard let original = imageDocument?.image else { return }
        let previewSource = RotatePreview.source(for: original)
        let dialog = RotateDialog(preview: { [weak self] model in
            self?.canvas.setImage(model.apply(to: previewSource), resetZoom: false)
        }, apply: { [weak self] model in
            self?.canvas.setImage(original, resetZoom: false)
            self?.edit(model.actionName) { model.apply(to: $0) }
        }, cancel: { [weak self] in
            self?.canvas.setImage(original, resetZoom: false)
        })
        activeDialog = dialog
        dialog.form.present(in: window)
    }

    // MARK: Printing

    /// What File > Print prints from the viewer: the selection if there is one, else the whole (edited) image.
    func printItems() -> [PrintItem] {
        guard let doc = imageDocument else { return [] }
        let image = canvas.selectionTool.selection.flatMap { ImageOps.crop(doc.image, to: $0) } ?? doc.image
        return [PrintItem.image(image, name: doc.url?.lastPathComponent ?? "Image")]
    }

    @objc func printImages(_ sender: Any?) {
        ImagePrinter.run(printItems(), in: window)
    }

    // MARK: Clipboard

    @objc func copy(_ sender: Any?) {
        guard let image = imageDocument?.image else { return }
        let selected = canvas.selectionTool.selection.flatMap { ImageOps.crop(image, to: $0) } ?? image
        ImageClipboard.write(selected)
    }

    /// Pastes the clipboard image as a new, unsaved image (like IrfanView).
    @objc func paste(_ sender: Any?) {
        guard confirmDiscardChanges(), let image = ImageClipboard.read() else { return NSSound.beep() }
        navigator = ImageNavigator()
        display(ImageClipboard.decoded(image))
        imageDocument?.markPasted()
        updateChrome()
    }
}

enum RotatePreview {
    /// A smaller copy for interactive previews of large images.
    static func source(for image: CGImage, maxSide: Int = 1600) -> CGImage {
        let longSide = max(image.width, image.height)
        guard longSide > maxSide else { return image }
        let scale = Double(maxSide) / Double(longSide)
        let w = Int(Double(image.width) * scale), h = Int(Double(image.height) * scale)
        return ImageOps.resize(image, width: w, height: h, filter: .bilinear) ?? image
    }
}

public enum ImageClipboard {
    public static func write(_ image: CGImage, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.writeObjects([NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))])
    }

    public static func read(from pasteboard: NSPasteboard = .general) -> CGImage? {
        let image = (pasteboard.readObjects(forClasses: [NSImage.self]) as? [NSImage])?.first
        return image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// Wraps a clipboard image as an untitled document.
    static func decoded(_ image: CGImage) -> DecodedImage {
        let info = ImageInfo(url: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Clipboard.png"),
                             typeIdentifier: "public.png", pixelWidth: image.width, pixelHeight: image.height,
                             bitsPerPixel: image.bitsPerPixel, hasAlpha: ImageOps.hasAlpha(image), colorModel: "RGB", dpi: 72,
                             orientation: 1, frameCount: 1, fileSize: 0, modificationDate: Date(), creationDate: Date(),
                             profileName: nil, properties: [:])
        return DecodedImage(info: info, cgImage: image)
    }
}

extension ImageDocument {
    /// A pasted image has no file yet: mark it modified so closing asks to save.
    func markPasted() {
        isUntitled = true
        apply("Paste") { $0 }
    }
}
