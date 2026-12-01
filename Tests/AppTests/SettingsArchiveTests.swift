import Cocoa

enum SettingsArchiveTests {
    static func makeArchive() throws -> (SettingsArchive, Preferences, ShortcutStore, PresetStore) {
        let prefs = Preferences(defaults: testDefaults())
        let shortcuts = ShortcutStore(defaults: testDefaults())
        let presets = PresetStore(directory: try tempDirectory())
        return (SettingsArchive(prefs: prefs, shortcuts: shortcuts, presets: presets), prefs, shortcuts, presets)
    }

    static func run(_ t: TestRunner) {
        t("Settings export to one JSON file and import back exactly") {
            let (archive, prefs, shortcuts, presets) = try makeArchive()
            prefs.defaults.set("dark", forKey: PrefKeys.appearance.name)
            prefs.defaults.set(false, forKey: PrefKeys.confirmOverwrite.name)
            prefs.defaults.set(4.5, forKey: PrefKeys.slideshowInterval.name)
            prefs.defaults.set(8, forKey: PrefKeys.batchThreads.name)
            prefs.defaults.set("/private/state", forKey: PrefKeys.lastOpenedPath.name)
            let save = CommandCatalog.descriptor(id: "file.save")!
            shortcuts.set(KeyShortcut("j", .command), for: save)
            var batch = BatchSettings()
            batch.pattern = "holiday_###"
            try presets.save(batch, as: "Holiday")
            let data = try archive.exportData()
            let text = String(decoding: data, as: UTF8.self)
            try expect(text.contains("\"general.appearance\" : \"dark\"") && text.contains("\"nav.wrapAround\" : true"), "defaults are included")
            try expect(!text.contains("lastOpenedPath"), "internal state is not exported")

            let (other, otherPrefs, otherShortcuts, otherPresets) = try makeArchive()
            otherPrefs.defaults.set(true, forKey: PrefKeys.wheelZooms.name)
            try other.importData(data)
            try expectEqual(otherPrefs.value(PrefKeys.appearance), "dark")
            try expect(!otherPrefs.value(PrefKeys.confirmOverwrite))
            try expectEqual(otherPrefs.value(PrefKeys.slideshowInterval), 4.5)
            try expectEqual(otherPrefs.value(PrefKeys.batchThreads), 8)
            try expect(!otherPrefs.value(PrefKeys.wheelZooms), "settings are replaced, not merged")
            try expectEqual(otherShortcuts.shortcut(for: save), KeyShortcut("j", .command))
            try expectEqual(try otherPresets.load("Holiday").pattern, "holiday_###")
        }
        t("Settings import rejects other files and skips mistyped values") {
            let (archive, prefs, _, _) = try makeArchive()
            prefs.defaults.set("light", forKey: PrefKeys.appearance.name)
            for bad in ["not json", "{\"format\": \"something else\"}", "[1, 2]"] {
                try expectThrows { try archive.importData(Data(bad.utf8)) }
            }
            let badPreset = "{\"format\": \"\(SettingsArchive.format)\", \"batchPresets\": {\"X\": {\"nonsense\": 1}}}"
            try expectThrows { try archive.importData(Data(badPreset.utf8)) }
            try expectEqual(prefs.value(PrefKeys.appearance), "light", "nothing changes when a file is rejected")
            let mixed = """
            {"format": "\(SettingsArchive.format)", "settings": {"general.appearance": 5, "nav.wrapAround": "yes",
             "batch.threads": true, "slideshow.interval": 2, "view.checkerboard": false, "unknown.key": 1}}
            """
            try archive.importData(Data(mixed.utf8))
            try expectEqual(prefs.value(PrefKeys.appearance), "system", "wrong type: back to the default")
            try expect(prefs.value(PrefKeys.wrapAround))
            try expectEqual(prefs.value(PrefKeys.batchThreads), 0)
            try expectEqual(prefs.value(PrefKeys.slideshowInterval), 2.0)
            try expect(!prefs.value(PrefKeys.checkerboard))
            try expect(prefs.defaults.object(forKey: "unknown.key") == nil)
        }
        t("Settings window exports and imports through files, with confirmation") {
            let (archive, prefs, _, _) = try makeArchive()
            SettingsFiles.archive = { archive }
            defer { SettingsFiles.archive = { SettingsArchive() } }
            let url = try tempDirectory().appendingPathComponent("settings.json")
            prefs.defaults.set("dark", forKey: PrefKeys.appearance.name)
            try expect(SettingsFiles.export(to: url))
            prefs.defaults.set("light", forKey: PrefKeys.appearance.name)
            let window = PreferencesWindowController(prefs: prefs)
            var imported = false
            let observer = NotificationCenter.default.addObserver(forName: SettingsArchive.didImport, object: nil, queue: nil) { _ in imported = true }
            defer { NotificationCenter.default.removeObserver(observer) }
            try expect(SettingsFiles.importSettings(from: url))
            try expect(imported && prefs.value(PrefKeys.appearance) == "dark")
            Dialogs.confirmOverride = { _ in false }
            try expect(!SettingsFiles.importSettings(from: url), "declined")
            Dialogs.confirmOverride = { _ in true }
            try expect(!SettingsFiles.importSettings(from: nil))
            try expect(!SettingsFiles.export(to: nil))
            window.settingsImported()
        }
    }
}
