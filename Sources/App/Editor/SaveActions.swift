import AppKit

/// Format, quality and metadata controls shown inside the Save As panel.
public final class SaveAccessory {
    public private(set) var options: SaveOptions
    public let view: NSView
    weak var panel: NSSavePanel?
    var quality: NSSlider?

    public init(options: SaveOptions) {
        self.options = options
        var this: SaveAccessory?
        let formats = OutputFormat.available
        let popup = Controls.popup(formats.map(\.displayName), selected: formats.firstIndex(of: options.format) ?? 0) { this?.formatChanged(formats[$0]) }
        let slider = Controls.slider(min: 5, max: 100, value: options.encode.quality * 100) { this?.options.encode.quality = $0 / 100 }
        let metadata = Controls.checkbox("Keep EXIF / IPTC / XMP", on: options.encode.keepMetadata) { this?.options.encode.keepMetadata = $0 }
        let progressive = Controls.checkbox("Progressive JPEG", on: options.encode.progressive) { this?.options.encode.progressive = $0 }
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Format:"), popup], [NSTextField(labelWithString: "Quality:"), slider],
            [NSView(), metadata], [NSView(), progressive]
        ])
        grid.column(at: 0).xPlacement = .trailing
        let container = NSStackView(views: [grid])
        container.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        view = container
        quality = slider
        this = self
        formatChanged(options.format)
    }

    func formatChanged(_ format: OutputFormat) {
        options.format = format
        quality?.isEnabled = format.supportsQuality
        let name = panel?.nameFieldStringValue ?? ""
        panel?.nameFieldStringValue = SaveOptions.fileName(for: URL(fileURLWithPath: name), format: format)
    }
}

extension ViewerWindowController {
    var defaultSaveOptions: SaveOptions {
        let encode = EncodeOptions(quality: prefs.value(PrefKeys.jpegQuality), keepMetadata: prefs.value(PrefKeys.keepMetadata))
        return SaveOptions(format: SaveOptions.defaultFormat(for: imageDocument?.info.typeIdentifier ?? ""), encode: encode)
    }

    /// File > Save: overwrites the original (asking first unless turned off in Settings); unsupported formats go to Save As.
    @objc func saveDocument(_ sender: Any?) {
        guard let doc = imageDocument else { return }
        let options = defaultSaveOptions
        guard let url = SaveOptions.inPlaceTarget(doc, format: options.format) else { return saveDocumentAs(sender) }
        guard confirmOverwrite(url, options: options) else { return }
        save(to: url, options: options)
    }

    func confirmOverwrite(_ url: URL, options: SaveOptions) -> Bool {
        guard prefs.value(PrefKeys.confirmOverwrite) else { return true }
        return Dialogs.confirm("Replace “\(url.lastPathComponent)” with the edited image?", info: SaveWarnings.text(for: options), ok: "Replace")
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        guard let doc = imageDocument, let window = window else { return }
        let accessory = SaveAccessory(options: defaultSaveOptions)
        let panel = makeSavePanel(doc, accessory)
        activeDialog = accessory
        panel.beginSheetModal(for: window) { [weak self] response in
            self?.finishSaveAs(response, url: panel.url, options: accessory.options)
        }
    }

    func makeSavePanel(_ doc: ImageDocument, _ accessory: SaveAccessory) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.accessoryView = accessory.view
        panel.directoryURL = doc.isUntitled ? nil : doc.url?.deletingLastPathComponent()
        panel.nameFieldStringValue = SaveOptions.fileName(for: doc.url, format: accessory.options.format)
        accessory.panel = panel
        return panel
    }

    func finishSaveAs(_ response: NSApplication.ModalResponse, url: URL?, options: SaveOptions) {
        guard let target = OpenPanels.chosenURL(response, url) else { return }
        save(to: target, options: options)
    }

    /// Writes the current image and makes the saved file the current one.
    @discardableResult
    func save(to url: URL, options: SaveOptions) -> Bool {
        guard let doc = imageDocument else { return false }
        let ok = Dialogs.attempt(in: window) {
            try ImageEncoder.write(doc.image, to: url, format: options.format, options: options.encode, sourceProperties: doc.info.properties)
        }
        guard ok else { return false }
        loader.invalidate(url)
        doc.markSaved(to: url, info: try? ImageDecoder.info(for: url))
        refreshListAfterSave(url)
        return true
    }

    func refreshListAfterSave(_ url: URL) {
        navigator.reload(scan(url.deletingLastPathComponent()))
        navigator.select(url)
        window?.representedURL = url
        updateChrome()
    }
}

public enum SaveWarnings {
    public static func text(for options: SaveOptions) -> String {
        let lossy = options.format.supportsQuality
            ? "The image will be re-compressed as \(options.format.displayName) at quality \(Int(options.encode.quality * 100))."
            : "The image will be saved as \(options.format.displayName)."
        let metadata = options.encode.keepMetadata ? "Metadata is kept." : "Metadata is removed."
        return "\(lossy) \(metadata) This cannot be undone."
    }
}
