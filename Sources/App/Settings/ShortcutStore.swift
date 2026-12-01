import Foundation

/// User overrides of the default shortcuts in `CommandCatalog`. An override can also remove a shortcut.
public final class ShortcutStore {
    public static let didChange = Notification.Name("ShortcutStoreDidChange")
    public static let shared = ShortcutStore(defaults: .standard)

    struct Override: Codable, Equatable {
        var shortcut: KeyShortcut?
    }

    struct ExportFile: Codable {
        var version = 1
        var overrides: [String: Override]
    }

    private let defaults: UserDefaults
    private let storageKey = "shortcutOverrides"
    private(set) var overrides: [String: Override]

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        let data = defaults.data(forKey: storageKey) ?? Data()
        overrides = (try? JSONDecoder().decode([String: Override].self, from: data)) ?? [:]
    }

    public func shortcut(for command: CommandDescriptor) -> KeyShortcut? {
        guard let override = overrides[command.id] else { return command.defaultShortcut }
        return override.shortcut
    }

    public func isCustomized(_ id: String) -> Bool {
        overrides[id] != nil
    }

    public func set(_ shortcut: KeyShortcut?, for command: CommandDescriptor) {
        let isDefault = shortcut == command.defaultShortcut
        overrides[command.id] = isDefault ? nil : Override(shortcut: shortcut)
        persist()
    }

    public func reset(id: String) {
        overrides[id] = nil
        persist()
    }

    public func resetAll() {
        overrides = [:]
        persist()
    }

    /// Commands bound to `shortcut`, excluding `exceptID`.
    public func commands(using shortcut: KeyShortcut, in catalog: [CommandDescriptor], except exceptID: String? = nil) -> [CommandDescriptor] {
        catalog.filter { $0.id != exceptID && self.shortcut(for: $0) == shortcut }
    }

    /// Every shortcut that is bound to more than one command.
    public func conflicts(in catalog: [CommandDescriptor]) -> [KeyShortcut: [String]] {
        var byShortcut: [KeyShortcut: [String]] = [:]
        for command in catalog {
            guard let shortcut = shortcut(for: command) else { continue }
            byShortcut[shortcut, default: []].append(command.id)
        }
        return byShortcut.filter { $0.value.count > 1 }
    }

    public func exportData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(ExportFile(overrides: overrides))
    }

    public func importData(_ data: Data) throws {
        overrides = try JSONDecoder().decode(ExportFile.self, from: data).overrides
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(overrides), forKey: storageKey)
        NotificationCenter.default.post(name: ShortcutStore.didChange, object: self)
    }
}
