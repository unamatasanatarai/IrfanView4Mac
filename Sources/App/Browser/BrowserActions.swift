import AppKit

/// File management actions of the thumbnail browser.
extension ThumbnailBrowserWindowController {
    func openSelected() {
        let urls = selectedURLs
        guard !urls.isEmpty else { return }
        onOpen?(urls)
    }

    @objc func openSelectedImages(_ sender: Any?) { openSelected() }
    @objc func moveToTrash(_ sender: Any?) { fileActions.trash(selectedURLs) }
    @objc func moveFileTo(_ sender: Any?) { fileActions.chooseAndMove(selectedURLs) }
    @objc func copyFileTo(_ sender: Any?) { fileActions.chooseAndCopy(selectedURLs) }
    @objc func revealInFinder(_ sender: Any?) { FileOperations.reveal(selectedURLs) }
    @objc func copyFilePath(_ sender: Any?) { FileOperations.copyPaths(selectedURLs) }
    @objc func toggleTag(_ sender: Any?) { tags.toggle(selectedURLs) }
    @objc func reloadImage(_ sender: Any?) { forceRefresh() }

    @objc func renameFile(_ sender: Any?) {
        guard let url = selectedURLs.first, let move = fileActions.promptRename(url) else { return }
        reload(selecting: [move.to])
    }

    @objc func newFolder(_ sender: Any?) {
        guard let folder = model.folder else { return }
        Dialogs.attempt(in: window) { _ = try FileOperations.newFolder(in: folder) }
        tree.outline.reloadData()
    }

    @objc func showImageInfo(_ sender: Any?) {
        MetadataPanelController.shared.show(info: selectedURLs.first.flatMap { try? ImageDecoder.info(for: $0) }, scope: .all)
    }

    @objc func showMetadata(_ sender: Any?) {
        MetadataPanelController.shared.show(info: selectedURLs.first.flatMap { try? ImageDecoder.info(for: $0) }, scope: .metadata)
    }

    /// Slideshow over the selection, or over everything shown when nothing is selected.
    @objc func startSlideshow(_ sender: Any?) {
        let urls = selectedURLs.count > 1 ? selectedURLs : items.map(\.url)
        onOpen?(urls)
        // Sent to nil: after onOpen the viewer, not this browser, is in the responder chain.
        NSApp.sendAction(#selector(startSlideshow(_:)), to: nil, from: self)
    }

    @objc func showBatchConversion(_ sender: Any?) {
        onBatch?(selectedURLs.isEmpty ? items.map(\.url) : selectedURLs)
    }

    /// The selected images (or all shown), one per page.
    func printItems() -> [PrintItem] {
        (selectedURLs.isEmpty ? items.map(\.url) : selectedURLs).compactMap(PrintItem.file)
    }

    @objc func printImages(_ sender: Any?) {
        ImagePrinter.run(printItems(), in: window)
    }

    // MARK: Clipboard (files)

    /// Copies the selected files (Finder-compatible file URLs).
    @objc func copy(_ sender: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(selectedURLs as [NSURL])
    }

    /// Pastes files copied in Finder or here into the current folder.
    @objc func paste(_ sender: Any?) {
        let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard let folder = model.folder, !urls.isEmpty else { return NSSound.beep() }
        let copied = fileActions.copy(urls, to: folder)
        reload(selecting: copied)
    }

    // MARK: Search

    @objc func showFileSearch(_ sender: Any?) {
        guard let folder = model.folder ?? prefs.folderURL(PrefKeys.browserLastFolder) else { return }
        let dialog = FileSearchDialog(folder: folder) { [weak self] criteria in self?.runSearch(criteria, in: folder) }
        activeDialog = dialog
        dialog.form.present(in: window)
    }

    /// Searches off the main thread, then shows the results in the grid.
    func runSearch(_ criteria: FileSearchCriteria, in folder: URL, completion: (() -> Void)? = nil) {
        statusLabel.stringValue = "Searching…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let results = criteria.run(in: folder)
            DispatchQueue.main.async {
                self?.showSearchResults(results, title: "Search results in \(folder.lastPathComponent) (\(results.count))")
                completion?()
            }
        }
    }

    // MARK: Context menu

    func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let entries: [(String, String)] = [
            ("Open", "openSelectedImages:"), ("Slideshow", "startSlideshow:"), ("Batch Conversion/Rename…", "showBatchConversion:"),
            ("-", ""), ("Tag / Untag", "toggleTag:"), ("Rename…", "renameFile:"), ("Copy To…", "copyFileTo:"),
            ("Move To…", "moveFileTo:"), ("Move to Trash", "moveToTrash:"), ("-", ""), ("Reveal in Finder", "revealInFinder:"),
            ("Copy Path", "copyFilePath:"), ("Information…", "showImageInfo:"), ("Print…", "printImages:"), ("Edit Metadata…", "editMetadata:"), ("-", ""), ("New Folder", "newFolder:"), ("Refresh", "reloadImage:")
        ]
        entries.forEach { menu.addItem(ThumbnailBrowserWindowController.menuItem($0.0, $0.1, target: self)) }
        return menu
    }

    static func menuItem(_ title: String, _ action: String, target: AnyObject) -> NSMenuItem {
        guard title != "-" else { return .separator() }
        let item = NSMenuItem(title: title, action: Selector(action), keyEquivalent: "")
        item.target = target
        return item
    }
}

/// File > Search Files: name, extensions, size, date and minimum dimensions.
public final class FileSearchDialog {
    public private(set) var criteria = FileSearchCriteria()
    public let form: FormDialog

    public init(folder: URL, run: @escaping (FileSearchCriteria) -> Void) {
        var this: FileSearchDialog?
        let name = FileSearchDialog.text { this?.criteria.nameContains = $0 }
        let ext = FileSearchDialog.text { this?.criteria.extensions = FileSearchCriteria.parseExtensions($0) }
        form = FormDialog(title: "Search Files in “\(folder.lastPathComponent)”", rows: [
            ("Name contains:", name), ("Extensions:", ext),
            ("Min size (KB):", Controls.number(0) { this?.criteria.minBytes = $0 > 0 ? Int64($0 * 1024) : nil }),
            ("Max size (KB):", Controls.number(0) { this?.criteria.maxBytes = $0 > 0 ? Int64($0 * 1024) : nil }),
            ("Modified in last (days):", Controls.number(0) { this?.setDays($0) }),
            ("Min width (px):", Controls.number(0) { this?.criteria.minWidth = $0 > 0 ? Int($0) : nil }),
            ("Min height (px):", Controls.number(0) { this?.criteria.minHeight = $0 > 0 ? Int($0) : nil }),
            ("", Controls.checkbox("Include subfolders", on: true) { this?.criteria.recursive = $0 })
        ], okTitle: "Search")
        this = self
        form.onOK = { this.map { run($0.criteria) } }
    }

    func setDays(_ days: Double) {
        criteria.modifiedAfter = days > 0 ? Date().addingTimeInterval(-days * 86_400) : nil
    }

    static func text(_ onChange: @escaping (String) -> Void) -> NSTextField {
        let field = NSTextField(string: "")
        field.widthAnchor.constraint(equalToConstant: 200).isActive = true
        field.cell?.sendsActionOnEndEditing = true
        ActionTarget.attach(to: field) { onChange($0.stringValue) }
        return field
    }
}

extension Preferences {
    /// A stored folder path as a URL, when it is set.
    func folderURL(_ key: PrefKey<String>) -> URL? {
        let path = value(key)
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }
}
