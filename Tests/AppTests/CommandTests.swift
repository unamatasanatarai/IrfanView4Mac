import Cocoa

enum CommandTests {
    static func keyEvent(_ chars: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 0)!
    }

    static func run(_ t: TestRunner) {
        t("KeyShortcut normalizes and displays keys") {
            try expectEqual(KeyShortcut("O", [.command, .shift]).displayString, "⇧⌘O")
            try expectEqual(KeyShortcut(KeyShortcut.rightArrow).displayString, "→")
            try expectEqual(KeyShortcut(KeyShortcut.function(5)).displayString, "F5")
            try expectEqual(KeyShortcut("\u{7f}", .command).key, KeyShortcut.delete)
            try expectEqual(KeyShortcut("a", [.control, .option, .capsLock]).displayString, "⌃⌥A")
            try expect(KeyShortcut("l").isPlain && !KeyShortcut("l", .command).isPlain)
        }
        t("KeyShortcut is built from and matches key events") {
            let event = keyEvent("o", [.command])
            try expectEqual(KeyShortcut.from(event: event), KeyShortcut("o", .command))
            try expect(KeyShortcut("o", .command).matches(event))
            try expect(KeyShortcut.from(event: keyEvent("")) == nil)
        }
        t("Catalog ids are unique and default shortcuts do not conflict") {
            let ids = CommandCatalog.all.map(\.id)
            try expectEqual(Set(ids).count, ids.count)
            let store = ShortcutStore(defaults: testDefaults())
            try expectEqual(store.conflicts(in: CommandCatalog.all).count, 0, "\(store.conflicts(in: CommandCatalog.all))")
            try expect(CommandCatalog.descriptor(id: "file.open")?.action == Selector(("openDocument:")))
            try expect(CommandCatalog.descriptor(id: "nope") == nil)
            try expectEqual(MenuGroup.file.title, "File")
            try expectEqual(MenuGroup.app.title, AppConfig.appName)
        }
        t("Shortcut store overrides, resets, detects conflicts and round-trips") {
            let defaults = testDefaults()
            let store = ShortcutStore(defaults: defaults)
            let open = CommandCatalog.descriptor(id: "file.open")!
            let save = CommandCatalog.descriptor(id: "file.save")!
            store.set(KeyShortcut("s", .command), for: open)
            try expect(store.isCustomized("file.open"))
            try expectEqual(store.conflicts(in: CommandCatalog.all)[KeyShortcut("s", .command)]?.sorted(), ["file.open", "file.save"])
            try expectEqual(store.commands(using: KeyShortcut("s", .command), in: CommandCatalog.all, except: "file.open").map(\.id), ["file.save"])
            store.set(nil, for: save)
            try expect(store.shortcut(for: save) == nil)
            try expectEqual(ShortcutStore(defaults: defaults).shortcut(for: open), KeyShortcut("s", .command), "persisted")
            let exported = try store.exportData()
            store.resetAll()
            try expectEqual(store.shortcut(for: open), open.defaultShortcut)
            try store.importData(exported)
            try expectEqual(store.shortcut(for: open), KeyShortcut("s", .command))
            store.reset(id: "file.open")
            store.set(open.defaultShortcut, for: open)
            try expect(!store.isCustomized("file.open"), "setting the default clears the override")
            try expect((try? store.importData(Data("{}".utf8))) == nil)
        }
        t("Menu builder creates groups, submenus, separators and shortcuts") {
            let store = ShortcutStore(defaults: testDefaults())
            let menu = MenuBuilder.buildMainMenu(shortcuts: store)
            let open = MenuBuilder.findItem(id: "file.open", in: menu)
            try expectEqual(open?.keyEquivalent, "o")
            try expectEqual(open?.keyEquivalentModifierMask, [.command])
            let preset = MenuBuilder.findItem(id: "view.zoomPreset.50", in: menu)
            try expectEqual(preset?.tag, 50)
            try expectEqual(preset?.menu?.title, "Zoom")
            let file = menu.item(withTitle: "File")!.submenu!
            try expect(file.items.contains { $0.isSeparatorItem })
            try expect(MenuBuilder.findItem(id: "missing", in: menu) == nil)
        }
        t("Plain key equivalents only reach the menu from the canvas") {
            let plain = keyEvent("l"), command = keyEvent("o", .command)
            try expect(MainMenu.allowsKeyEquivalent(command, firstResponder: nil))
            try expect(!MainMenu.allowsKeyEquivalent(plain, firstResponder: NSTextView()))
            try expect(MainMenu.allowsKeyEquivalent(plain, firstResponder: ImageCanvasView(frame: .zero)))
            try expect(!MainMenu(title: "x").performKeyEquivalent(with: plain))
        }
        t("Shortcut editor model filters, assigns and resolves conflicts") {
            let model = ShortcutEditorModel(store: ShortcutStore(defaults: testDefaults()))
            model.query = "rotate"
            try expect(model.rows.allSatisfy { $0.title.lowercased().contains("rotate") } && !model.rows.isEmpty)
            model.query = "⌘O"
            try expect(model.rows.contains { $0.id == "file.open" })
            model.query = ""
            try expectEqual(model.rows.count, CommandCatalog.all.count)
            let open = CommandCatalog.descriptor(id: "file.open")!
            try expectEqual(model.assign(KeyShortcut("s", .command), to: open), .conflict(["file.save"]))
            try expectEqual(model.assign(KeyShortcut("s", .command), to: open, force: true), .assigned)
            try expectEqual(model.shortcutText(CommandCatalog.descriptor(id: "file.save")!), "")
            try expect(model.conflicts(for: open).isEmpty)
            model.store.reset(id: "file.save")
            try expectEqual(model.conflicts(for: open).map(\.id), ["file.save"], "a reset to the default can clash")
        }
        t("Shortcut editor view lists commands and edits shortcuts") {
            let model = ShortcutEditorModel(store: ShortcutStore(defaults: testDefaults()))
            let vc = ShortcutEditorViewController(model: model)
            _ = vc.view
            try expectEqual(vc.numberOfRows(in: vc.table), CommandCatalog.all.count)
            let row = model.rows.firstIndex { $0.id == "file.open" }!
            try expectEqual(vc.cellText(column: "shortcut", row: row), "⌘O")
            try expectEqual(vc.cellText(column: "group", row: row), "File")
            try expect(vc.tableView(vc.table, viewFor: nil, row: row) is NSTableCellView)
            vc.table.selectRowIndexes([row], byExtendingSelection: false)
            vc.record(nil)
            try expect(vc.cellText(column: "shortcut", row: row).contains("Type"))
            vc.recorded(keyEvent("j", .command))
            try expectEqual(model.shortcutText(model.rows[row]), "⌘J")
            try expect(vc.cellText(column: "command", row: row).hasSuffix("•"))
            vc.apply(KeyShortcut("s", .command), to: model.rows[row])
            try expectEqual(model.shortcutText(model.rows[row]), "⌘S", "confirm override answers yes")
            let shortcutColumn = vc.table.tableColumns.first { $0.identifier.rawValue == "shortcut" }
            try expect((vc.tableView(vc.table, viewFor: shortcutColumn, row: row) as? NSTableCellView)?.textField != nil, "no warning without a conflict")
            model.store.reset(id: "file.save")
            let save = model.rows.firstIndex { $0.id == "file.save" }!
            let warned = vc.tableView(vc.table, viewFor: shortcutColumn, row: save)?.subviews.first as? NSStackView
            try expect(warned?.arrangedSubviews.last?.toolTip?.contains(model.rows[row].title) == true, "warning names the other command")
            vc.table.selectRowIndexes([row], byExtendingSelection: false)
            vc.clearShortcut(nil)
            try expectEqual(model.shortcutText(model.rows[row]), "")
            vc.table.selectRowIndexes([row], byExtendingSelection: false)
            vc.resetShortcut(nil)
            try expectEqual(model.shortcutText(model.rows[row]), "⌘O")
            vc.resetAll(nil)
            vc.search.stringValue = "zoom in"
            vc.controlTextDidChange(Notification(name: .init("x")))
            try expect(vc.numberOfRows(in: vc.table) >= 1)
            vc.table.deselectAll(nil)
            vc.record(nil)
            try expect(vc.recordingRow == nil)
            _ = ShortcutEditorWindowController()
        }
    }
}
