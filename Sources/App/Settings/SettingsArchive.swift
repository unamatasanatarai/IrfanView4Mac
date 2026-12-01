import AppKit

public enum SettingsArchiveError: LocalizedError {
    case notSettingsFile

    public var errorDescription: String? { "This file is not an \(AppConfig.appName) settings file." }
}

/// Every setting from the Settings window, the keyboard shortcuts and the batch presets in one JSON file.
/// Import checks the whole file first, then replaces all settings (missing ones go back to their defaults).
public struct SettingsArchive {
    public static let didImport = Notification.Name("SettingsArchiveDidImport")
    static let format = "\(AppConfig.appName) settings"
    static let version = 1

    let prefs: Preferences
    let shortcuts: ShortcutStore
    let presets: PresetStore
    /// Exported preference names and their defaults (which also give each setting's type).
    let defaults: [String: Any]

    public init(prefs: Preferences = .shared, shortcuts: ShortcutStore = .shared, presets: PresetStore = .shared,
                panes: [PreferencePane] = PreferencePanes.all) {
        self.prefs = prefs
        self.shortcuts = shortcuts
        self.presets = presets
        let pairs = panes.flatMap(\.rows).compactMap { row in row.keyName.flatMap { name in row.defaultValue.map { (name, $0) } } }
        defaults = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Export

    public func exportData() throws -> Data {
        let root: [String: Any] = [
            "format": SettingsArchive.format,
            "version": SettingsArchive.version,
            "settings": currentSettings(),
            "shortcuts": try JSONSerialization.jsonObject(with: shortcuts.exportData()),
            "batchPresets": try presetObjects()
        ]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    /// Current value of every setting, defaults included, so the file is complete and readable.
    func currentSettings() -> [String: Any] {
        defaults.reduce(into: [String: Any]()) { result, entry in
            result[entry.key] = prefs.defaults.object(forKey: entry.key) ?? entry.value
        }
    }

    func presetObjects() throws -> [String: Any] {
        try presets.names.reduce(into: [String: Any]()) { result, name in
            result[name] = try JSONSerialization.jsonObject(with: Data(contentsOf: presets.url(name)))
        }
    }

    // MARK: Import

    public func importData(_ data: Data) throws {
        let root = try SettingsArchive.root(of: data)
        let shortcutData = try (root["shortcuts"]).map { try JSONSerialization.data(withJSONObject: $0) }
        _ = try shortcutData.map { try JSONDecoder().decode(ShortcutStore.ExportFile.self, from: $0) }
        let presetFiles = try SettingsArchive.presetFiles(root["batchPresets"])
        apply(root["settings"] as? [String: Any] ?? [:])
        try shortcutData.map(shortcuts.importData)
        try presetFiles.forEach { try $0.value.write(to: presets.url($0.key), options: .atomic) }
        NotificationCenter.default.post(name: SettingsArchive.didImport, object: nil)
    }

    static func root(of data: Data) throws -> [String: Any] {
        let object = try? JSONSerialization.jsonObject(with: data)
        guard let root = object as? [String: Any], root["format"] as? String == format else { throw SettingsArchiveError.notSettingsFile }
        return root
    }

    /// Preset files to write, each checked to be valid batch settings.
    static func presetFiles(_ value: Any?) throws -> [String: Data] {
        try (value as? [String: Any] ?? [:]).mapValues { object in
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
            _ = try JSONDecoder().decode(BatchSettings.self, from: data)
            return data
        }
    }

    /// Resets every exported setting, then stores the imported values that fit; unknown or mistyped entries are skipped.
    func apply(_ settings: [String: Any]) {
        prefs.reset(names: Array(defaults.keys))
        for (name, value) in settings {
            SettingsArchive.converted(value, like: defaults[name]).map { prefs.defaults.set($0, forKey: name) }
        }
        NotificationCenter.default.post(name: Preferences.didChange, object: prefs)
    }

    /// How a JSON value becomes each setting type.
    static let coercions: [ObjectIdentifier: (Any) -> Any?] = [
        ObjectIdentifier(Bool.self): { $0 as? Bool },
        ObjectIdentifier(Int.self): { ($0 as? NSNumber)?.intValue },
        ObjectIdentifier(Double.self): { ($0 as? NSNumber)?.doubleValue },
        ObjectIdentifier(String.self): { $0 as? String }
    ]

    /// `value` in the type of `defaultValue`, or nil when it does not fit (true/false only for switches).
    static func converted(_ value: Any, like defaultValue: Any?) -> Any? {
        guard let defaultValue = defaultValue, isBool(value) == (defaultValue is Bool),
              let coerce = coercions[ObjectIdentifier(type(of: defaultValue))] else { return nil }
        return coerce(value)
    }

    static func isBool(_ value: Any) -> Bool {
        CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
    }
}

/// Settings › General › Backup: export and import through file panels.
public enum SettingsFiles {
    public static var archive: () -> SettingsArchive = { SettingsArchive() }

    static func exportWithPanel() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(AppConfig.appName) Settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK else { return }
        export(to: panel.url)
    }

    static func importWithPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK else { return }
        importSettings(from: panel.url)
    }

    @discardableResult
    static func export(to url: URL?) -> Bool {
        Dialogs.attempt(in: NSApp.keyWindow) { try archive().exportData().write(to: url.orThrow(), options: .atomic) }
    }

    @discardableResult
    static func importSettings(from url: URL?) -> Bool {
        guard let url = url, Dialogs.confirm("Replace all settings with the ones in “\(url.lastPathComponent)”?",
                                             info: "Settings and keyboard shortcuts are replaced. Batch presets with the same name are overwritten.",
                                             ok: "Import") else { return false }
        return Dialogs.attempt(in: NSApp.keyWindow) { try archive().importData(Data(contentsOf: url)) }
    }
}
