import AppKit

/// Toolbar in IrfanView's order: Open, Slideshow, Thumbnails, Save As, Delete, Copy, Undo, Info, Zoom In/Out,
/// Previous, position, Next, Rotate, Properties. Buttons send their action through the responder chain.
public final class ViewerToolbar: NSObject, NSToolbarDelegate {
    struct Button {
        let id: String
        let label: String
        let symbol: String
        let action: String
    }

    static let buttons: [Button] = [
        Button(id: "open", label: "Open", symbol: "folder", action: "openDocument:"),
        Button(id: "thumbnails", label: "Thumbnails", symbol: "square.grid.3x3", action: "showThumbnails:"),
        Button(id: "slideshow", label: "Slideshow", symbol: "play.rectangle", action: "startSlideshow:"),
        Button(id: "saveAs", label: "Save As", symbol: "square.and.arrow.down", action: "saveDocumentAs:"),
        Button(id: "print", label: "Print", symbol: "printer", action: "printImages:"),
        Button(id: "trash", label: "Delete", symbol: "trash", action: "moveToTrash:"),
        Button(id: "undo", label: "Undo", symbol: "arrow.uturn.backward", action: "undo:"),
        Button(id: "info", label: "Info", symbol: "info.circle", action: "showImageInfo:"),
        Button(id: "zoomOut", label: "Zoom Out", symbol: "minus.magnifyingglass", action: "zoomOut:"),
        Button(id: "zoomIn", label: "Zoom In", symbol: "plus.magnifyingglass", action: "zoomIn:"),
        Button(id: "fit", label: "Fit", symbol: "arrow.up.left.and.down.right.magnifyingglass", action: "zoomToFit:"),
        Button(id: "previous", label: "Previous", symbol: "chevron.left", action: "previousImage:"),
        Button(id: "next", label: "Next", symbol: "chevron.right", action: "nextImage:"),
        Button(id: "rotateLeft", label: "Rotate Left", symbol: "arrow.counterclockwise", action: "rotateLeft:"),
        Button(id: "rotateRight", label: "Rotate Right", symbol: "arrow.clockwise", action: "rotateRight:"),
        Button(id: "crop", label: "Crop", symbol: "crop", action: "cropToSelection:"),
        Button(id: "fullscreen", label: "Full Screen", symbol: "arrow.up.left.and.arrow.down.right", action: "toggleFullScreenView:"),
        Button(id: "batch", label: "Batch", symbol: "square.stack.3d.up", action: "showBatchConversion:"),
        Button(id: "preferences", label: "Settings", symbol: "gearshape", action: "showPreferences:")
    ]

    static let positionID = NSToolbarItem.Identifier("position")
    public let positionField = TextInput.field()
    public var onPositionEntered: ((Int) -> Void)?

    public func makeToolbar() -> NSToolbar {
        // Versioned so an old saved layout (icons only, older buttons) does not override the current defaults.
        let toolbar = NSToolbar(identifier: "ViewerToolbar.v2")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        return toolbar
    }

    var orderedIDs: [NSToolbarItem.Identifier] {
        var ids = ViewerToolbar.buttons.map { NSToolbarItem.Identifier($0.id) }
        ids.insert(ViewerToolbar.positionID, at: ids.firstIndex(of: .init("next")) ?? ids.count)
        return ids
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { orderedIDs }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        orderedIDs + [.flexibleSpace, .space]
    }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        id == ViewerToolbar.positionID ? positionItem() : ViewerToolbar.buttons.first { $0.id == id.rawValue }.map(ViewerToolbar.item)
    }

    static func item(_ button: Button) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: .init(button.id))
        item.label = button.label
        item.paletteLabel = button.label
        item.toolTip = ViewerToolbar.tooltip(button)
        item.image = ViewerToolbar.icon(button)
        item.action = Selector(button.action)
        return item
    }

    /// Symbols at a fixed small size: unconfigured symbols are scaled to the expanded toolbar's image height,
    /// which makes them large and clips tall ones at the top.
    static let iconConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular, scale: .medium)

    static func icon(_ button: Button) -> NSImage? {
        NSImage(systemSymbolName: button.symbol, accessibilityDescription: button.label)?
            .withSymbolConfiguration(iconConfiguration)
    }

    /// "Rotate Left (L)": the label plus the current shortcut of the matching menu command.
    static func tooltip(_ button: Button) -> String {
        let command = CommandCatalog.all.first { $0.action == Selector(button.action) }
        let shortcut = command.flatMap { ShortcutStore.shared.shortcut(for: $0) }
        return shortcut.map { "\(button.label) (\($0.displayString))" } ?? button.label
    }

    func positionItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: ViewerToolbar.positionID)
        item.label = "Position"
        item.paletteLabel = "Position"
        positionField.alignment = .center
        positionField.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        positionField.target = self
        positionField.action = #selector(positionEntered(_:))
        positionField.widthAnchor.constraint(equalToConstant: 70).isActive = true
        item.view = positionField
        return item
    }

    /// Accepts "12" or "12/45"; jumps to that 1-based index.
    @objc func positionEntered(_ sender: NSTextField) {
        guard let index = ViewerToolbar.parsePosition(sender.stringValue) else { return }
        onPositionEntered?(index)
    }

    static func parsePosition(_ text: String) -> Int? {
        let first = text.split(separator: "/").first.map(String.init) ?? text
        return Int(first.trimmingCharacters(in: .whitespaces)).map { $0 - 1 }
    }
}
