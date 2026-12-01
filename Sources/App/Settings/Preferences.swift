import AppKit

/// A typed preference key with its default value. Values must be property-list types.
public struct PrefKey<Value> {
    public let name: String
    public let defaultValue: Value

    public init(_ name: String, _ defaultValue: Value) {
        self.name = name
        self.defaultValue = defaultValue
    }
}

/// Typed access to simple settings stored in UserDefaults.
public final class Preferences {
    public static let didChange = Notification.Name("PreferencesDidChange")
    public static let shared = Preferences(defaults: .standard)

    public let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func value<V>(_ key: PrefKey<V>) -> V {
        defaults.object(forKey: key.name) as? V ?? key.defaultValue
    }

    public func set<V>(_ value: V, for key: PrefKey<V>) {
        defaults.set(value, forKey: key.name)
        NotificationCenter.default.post(name: Preferences.didChange, object: self, userInfo: ["key": key.name])
    }

    public func reset<V>(_ key: PrefKey<V>) {
        defaults.removeObject(forKey: key.name)
        NotificationCenter.default.post(name: Preferences.didChange, object: self, userInfo: ["key": key.name])
    }

    public func choice<E: RawRepresentable>(_ key: PrefKey<String>, as type: E.Type, fallback: E) -> E where E.RawValue == String {
        E(rawValue: value(key)) ?? fallback
    }

    public func color(_ key: PrefKey<String>) -> NSColor {
        NSColor(hexString: value(key)) ?? NSColor(hexString: key.defaultValue) ?? .black
    }

    /// The viewer background: follows light/dark mode unless the user picked a fixed colour.
    public var canvasBackground: NSColor {
        value(PrefKeys.autoBackground) ? Theme.canvasBackground : color(PrefKeys.backgroundColor)
    }

    /// Resets several keys at once (used by "Restore Defaults" in Preferences).
    public func reset(names: [String]) {
        names.forEach { defaults.removeObject(forKey: $0) }
        NotificationCenter.default.post(name: Preferences.didChange, object: self)
    }
}

public enum PrefKeys {
    // General
    public static let reuseWindow = PrefKey("general.reuseWindow", true)
    public static let restoreLastFile = PrefKey("general.restoreLastFile", false)
    public static let lastOpenedPath = PrefKey("general.lastOpenedPath", "")
    public static let confirmDelete = PrefKey("general.confirmDelete", true)
    public static let confirmOverwrite = PrefKey("general.confirmOverwrite", true)
    /// "system", "light" or "dark".
    public static let appearance = PrefKey("general.appearance", "system")
    // Viewing
    public static let backgroundColor = PrefKey("view.backgroundColor", "#404040")
    public static let autoBackground = PrefKey("view.autoBackground", true)
    public static let fullscreenBackground = PrefKey("view.fullscreenBackground", "#000000")
    public static let zoomMode = PrefKey("view.zoomMode", "fitLarge")
    public static let interpolation = PrefKey("view.interpolation", "high")
    public static let wheelZooms = PrefKey("view.wheelZooms", false)
    public static let checkerboard = PrefKey("view.checkerboard", true)
    public static let showToolbar = PrefKey("view.showToolbar", true)
    public static let toolbarLabels = PrefKey("view.toolbarLabels", true)
    public static let showStatusBar = PrefKey("view.showStatusBar", true)
    public static let fitWindowToImage = PrefKey("view.fitWindowToImage", false)
    // Navigation
    public static let wrapAround = PrefKey("nav.wrapAround", true)
    public static let preloadNeighbors = PrefKey("nav.preload", true)
    public static let sortOrder = PrefKey("nav.sortOrder", "name")
    public static let skipUnreadable = PrefKey("nav.skipUnreadable", true)
    // Fullscreen / slideshow
    public static let fullscreenOverlay = PrefKey("fullscreen.overlay", "filename")
    public static let hideCursor = PrefKey("fullscreen.hideCursor", true)
    public static let slideshowInterval = PrefKey("slideshow.interval", 3.0)
    public static let slideshowLoop = PrefKey("slideshow.loop", true)
    public static let slideshowShuffle = PrefKey("slideshow.shuffle", false)
    public static let slideshowTransition = PrefKey("slideshow.transition", "fade")
    // Editing / saving
    public static let jpegQuality = PrefKey("save.jpegQuality", 0.9)
    public static let keepMetadata = PrefKey("save.keepMetadata", true)
    public static let resampleFilter = PrefKey("edit.resampleFilter", "lanczos")
    // Browser
    public static let thumbnailSize = PrefKey("browser.thumbnailSize", 128.0)
    public static let showThumbnailLabels = PrefKey("browser.showLabels", true)
    public static let browserLastFolder = PrefKey("browser.lastFolder", "")
    /// Open the selected thumbnail in the viewer as soon as it is selected (instead of on double-click).
    public static let openOnSelect = PrefKey("browser.openOnSelect", false)
    // Batch
    public static let batchThreads = PrefKey("batch.threads", 0)
    // Performance
    public static let diskThumbnailCache = PrefKey("perf.diskThumbnailCache", true)
}

/// Colours and appearance handling for light and dark mode.
public enum Theme {
    /// Neutral viewer background: light grey in light mode, near-black in dark mode.
    public static let canvasBackground = NSColor(name: "CanvasBackground") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.86, alpha: 1)
    }

    public static let appearances: [String: NSAppearance.Name?] = ["system": nil, "light": .aqua, "dark": .darkAqua]

    /// The NSAppearance for a preference value (nil = follow the system).
    public static func appearance(for value: String) -> NSAppearance? {
        (appearances[value] ?? nil).flatMap(NSAppearance.init(named:))
    }

    /// Applies the Appearance preference to the whole app.
    public static func apply(_ prefs: Preferences = .shared) {
        NSApp.appearance = appearance(for: prefs.value(PrefKeys.appearance))
    }
}

public extension NSColor {
    convenience init?(hexString: String) {
        let hex = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard hex.count == 6, let rgb = UInt32(hex, radix: 16) else { return nil }
        let red: CGFloat = CGFloat((rgb >> 16) & 0xFF) / 255
        let green: CGFloat = CGFloat((rgb >> 8) & 0xFF) / 255
        let blue: CGFloat = CGFloat(rgb & 0xFF) / 255
        self.init(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? .black
        let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}
