import AppKit

public enum MenuGroup: String, CaseIterable {
    case app, file, edit, image, view, window, help

    public var title: String {
        switch self {
        case .app: return AppConfig.appName
        default: return rawValue.capitalized
        }
    }
}

/// One user-invokable action. Menus, the toolbar, context menus and the shortcut editor are all built from these.
/// Actions travel the responder chain, so a command is enabled only where some responder implements it.
public struct CommandDescriptor {
    public let id: String
    public let title: String
    public let group: MenuGroup
    public let action: Selector
    public let defaultShortcut: KeyShortcut?
    public var submenu: String?
    public var separatorBefore = false
    public var tag = 0

    public init(_ id: String, _ title: String, _ group: MenuGroup, _ action: String, _ shortcut: KeyShortcut? = nil) {
        self.id = id
        self.title = title
        self.group = group
        self.action = Selector(action)
        self.defaultShortcut = shortcut
    }

    func separated() -> CommandDescriptor {
        var copy = self
        copy.separatorBefore = true
        return copy
    }

    func inSubmenu(_ name: String) -> CommandDescriptor {
        var copy = self
        copy.submenu = name
        return copy
    }

    func tagged(_ value: Int) -> CommandDescriptor {
        var copy = self
        copy.tag = value
        return copy
    }
}

private typealias C = CommandDescriptor
private typealias K = KeyShortcut

public enum CommandCatalog {
    public static let openRecentID = "file.openRecent"

    public static let all: [CommandDescriptor] = app + file + edit + image + view + window + help

    public static func descriptor(id: String) -> CommandDescriptor? {
        all.first { $0.id == id }
    }

    static let app: [CommandDescriptor] = [
        C("app.about", "About \(AppConfig.appName)", .app, "showAboutPanel:"),
        C("app.preferences", "Preferences…", .app, "showPreferences:", K(",", .command)).separated(),
        C("app.hide", "Hide \(AppConfig.appName)", .app, "hide:", K("h", .command)).separated(),
        C("app.hideOthers", "Hide Others", .app, "hideOtherApplications:", K("h", [.command, .option])),
        C("app.showAll", "Show All", .app, "unhideAllApplications:"),
        C("app.quit", "Quit \(AppConfig.appName)", .app, "terminate:", K("q", .command)).separated()
    ]

    static let file: [CommandDescriptor] = [
        C("file.open", "Open…", .file, "openDocument:", K("o", .command)),
        C("file.openFolder", "Open Folder…", .file, "openFolder:", K("o", [.command, .shift])),
        C(openRecentID, "Open Recent", .file, "noRecentAction:"),
        C("file.newWindow", "New Window", .file, "newViewerWindow:", K("n", .command)),
        C("file.thumbnails", "Thumbnails", .file, "showThumbnails:", K("t", [.command, .shift])).separated(),
        C("file.slideshow", "Slideshow", .file, "startSlideshow:", K("w")),
        C("file.batch", "Batch Conversion/Rename…", .file, "showBatchConversion:", K("b", [.command, .shift])),
        C("file.duplicates", "Find Duplicates…", .file, "showDuplicateFinder:", K("d", [.command, .shift])),
        C("file.save", "Save", .file, "saveDocument:", K("s", .command)).separated(),
        C("file.saveAs", "Save As…", .file, "saveDocumentAs:", K("s", [.command, .shift])),
        C("file.search", "Search Files…", .file, "showFileSearch:", K("f", .command)),
        C("file.print", "Print…", .file, "printImages:", K("p", .command)).separated(),
        C("file.pageSetup", "Page Setup…", .file, "runPageLayout:", K("p", [.command, .shift])),
        C("file.scan", "Acquire / Scan…", .file, "showScanner:", K("a", [.command, .control])),
        C("file.rename", "Rename File…", .file, "renameFile:", K(K.function(2))),
        C("file.move", "Move File To…", .file, "moveFileTo:", K(K.function(7))),
        C("file.copy", "Copy File To…", .file, "copyFileTo:", K(K.function(8))),
        C("file.trash", "Move to Trash", .file, "moveToTrash:", K(K.delete, .command)),
        C("file.tag", "Tag / Untag", .file, "toggleTag:", K("t", .command)),
        C("file.newFolder", "New Folder", .file, "newFolder:", K("n", [.command, .option])),
        C("file.reveal", "Reveal in Finder", .file, "revealInFinder:", K("r", [.command, .option])),
        C("file.copyPath", "Copy File Path", .file, "copyFilePath:", K("c", [.command, .option])),
        C("file.close", "Close", .file, "performClose:", K("w", .command)).separated()
    ]

    static let edit: [CommandDescriptor] = [
        C("edit.undo", "Undo", .edit, "undo:", K("z", .command)),
        C("edit.redo", "Redo", .edit, "redo:", K("z", [.command, .shift])),
        C("edit.cut", "Cut", .edit, "cut:", K("x", .command)).separated(),
        C("edit.copy", "Copy", .edit, "copy:", K("c", .command)),
        C("edit.paste", "Paste", .edit, "paste:", K("v", .command)),
        C("edit.selectAll", "Select All", .edit, "selectAll:", K("a", .command)).separated(),
        C("edit.deselect", "Deselect", .edit, "deselectAll:", K("a", [.command, .shift])),
        C("edit.crop", "Crop Selection", .edit, "cropToSelection:", K("y", .command)).separated(),
        C("edit.cropDialog", "Crop / Straighten…", .edit, "showCropDialog:", K("c", [.command, .shift]))
    ]

    static let image: [CommandDescriptor] = [
        C("image.info", "Information…", .image, "showImageInfo:", K("i", .command)),
        C("image.metadata", "EXIF / IPTC / XMP…", .image, "showMetadata:", K("e")),
        C("image.editMetadata", "Edit Metadata…", .image, "editMetadata:", K("e", [.command, .shift])),
        C("image.rotateLeft", "Rotate Left", .image, "rotateLeft:", K("l")).separated(),
        C("image.rotateRight", "Rotate Right", .image, "rotateRight:", K("r")),
        C("image.rotate180", "Rotate 180°", .image, "rotate180:"),
        C("image.flipH", "Flip Horizontal", .image, "flipHorizontal:", K("h")),
        C("image.flipV", "Flip Vertical", .image, "flipVertical:", K("v")),
        C("image.straighten", "Custom Rotation / Straighten…", .image, "showRotateDialog:", K("l", [.command, .option])),
        C("image.resize", "Resize / Resample…", .image, "showResizeDialog:", K("r", [.command, .shift])).separated(),
        C("image.canvas", "Canvas Size…", .image, "showCanvasDialog:", K("k", [.command, .shift])),
        C("image.grayscale", "Convert to Grayscale", .image, "convertToGrayscale:", K("g", [.command, .shift])).separated(),
        C("image.negative", "Negative", .image, "invertColors:", K("n", [.command, .shift])),
        C("image.sharpen", "Sharpen", .image, "sharpenImage:", K("s", [.command, .option, .shift]))
    ]

    static let view: [CommandDescriptor] = [
        C("view.next", "Next Image", .view, "nextImage:", K(K.rightArrow)),
        C("view.previous", "Previous Image", .view, "previousImage:", K(K.leftArrow)),
        C("view.first", "First Image", .view, "firstImage:", K(K.home)),
        C("view.last", "Last Image", .view, "lastImage:", K(K.end)),
        C("view.random", "Random Image", .view, "randomImage:", K("m", [.command, .option])),
        C("view.goto", "Go to Image…", .view, "goToImage:", K("l", .command)),
        C("view.zoomIn", "Zoom In", .view, "zoomIn:", K("=", .command)).separated(),
        C("view.zoomOut", "Zoom Out", .view, "zoomOut:", K("-", .command)),
        C("view.fit", "Fit to Window", .view, "zoomToFit:", K("0", .command)),
        C("view.actual", "Original Size", .view, "zoomToActualSize:", K("1", .command)),
        C("view.zoom200", "Zoom 200%", .view, "zoomTo200:", K("2", .command)),
        C("view.fitWidth", "Fit Width", .view, "zoomToFitWidth:"),
        C("view.fitHeight", "Fit Height", .view, "zoomToFitHeight:"),
        C("view.fitWindowToImage", "Fit Window to Image", .view, "fitWindowToImage:"),
        C("view.lockZoom", "Lock Zoom", .view, "toggleLockZoom:", K("l", [.command, .shift])),
        C("view.fullscreen", "Full Screen", .view, "toggleFullScreenView:", K("f")).separated(),
        C("view.toolbar", "Show Toolbar", .view, "toggleToolbarShown:", K("t", [.command, .option])),
        C("view.statusBar", "Show Status Bar", .view, "toggleStatusBar:", K("s", [.command, .option])),
        C("view.interface", "Hide / Show Toolbar and Status Bar", .view, "toggleInterface:", K("\t")),
        C("view.refresh", "Refresh", .view, "reloadImage:", K(K.function(5)))
    ] + zoomPresets

    static let zoomPresets: [CommandDescriptor] = ZoomModel.presets.map { percent in
        C("view.zoomPreset.\(percent)", "\(percent)%", .view, "zoomToPreset:").inSubmenu("Zoom").tagged(percent)
    }

    static let window: [CommandDescriptor] = [
        C("window.minimize", "Minimize", .window, "performMiniaturize:", K("m", .command)),
        C("window.zoom", "Zoom", .window, "performZoom:"),
        C("window.alwaysOnTop", "Always on Top", .window, "toggleAlwaysOnTop:", K("a", [.command, .option])),
        C("window.front", "Bring All to Front", .window, "arrangeInFront:").separated()
    ]

    static let help: [CommandDescriptor] = [
        C("help.formats", "Supported Formats", .help, "showSupportedFormats:"),
        C("help.shortcuts", "Keyboard Shortcuts…", .help, "showShortcutEditor:", K("k", [.command, .option]))
    ]
}
