import AppKit

/// Responders that accept plain (no Command/Control) key shortcuts such as arrows and single letters.
/// Text fields, lists and grids do not, so typing into them never triggers viewer commands.
public protocol PlainShortcutHost: AnyObject {}

/// Main menu that ignores plain-key equivalents unless the key window's first responder is a `PlainShortcutHost`.
public final class MainMenu: NSMenu {
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard MainMenu.allowsKeyEquivalent(event, firstResponder: (event.window ?? NSApp.keyWindow)?.firstResponder) else { return false }
        return super.performKeyEquivalent(with: event)
    }

    static func allowsKeyEquivalent(_ event: NSEvent, firstResponder: NSResponder?) -> Bool {
        let commandLike = !event.modifierFlags.intersection([.command, .control]).isEmpty
        return commandLike || firstResponder is PlainShortcutHost
    }
}

public enum MenuBuilder {
    public static func buildMainMenu(catalog: [CommandDescriptor] = CommandCatalog.all,
                                     shortcuts: ShortcutStore = .shared,
                                     recentMenuDelegate: NSMenuDelegate? = nil) -> MainMenu {
        let main = MainMenu(title: "Main")
        for group in MenuGroup.allCases {
            let menu = buildGroupMenu(group, catalog: catalog, shortcuts: shortcuts)
            let item = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        attachRecentMenu(in: main, delegate: recentMenuDelegate)
        return main
    }

    static func buildGroupMenu(_ group: MenuGroup, catalog: [CommandDescriptor], shortcuts: ShortcutStore) -> NSMenu {
        let menu = NSMenu(title: group.title)
        for command in catalog where command.group == group {
            let target = command.submenu.map { submenu(named: $0, in: menu) } ?? menu
            addSeparatorIfNeeded(command, to: target)
            target.addItem(makeItem(command, shortcut: shortcuts.shortcut(for: command)))
        }
        return menu
    }

    public static func makeItem(_ command: CommandDescriptor, shortcut: KeyShortcut?) -> NSMenuItem {
        let item = NSMenuItem(title: command.title, action: command.action, keyEquivalent: shortcut?.key ?? "")
        item.keyEquivalentModifierMask = shortcut?.flags ?? []
        item.identifier = NSUserInterfaceItemIdentifier(command.id)
        item.tag = command.tag
        return item
    }

    static func addSeparatorIfNeeded(_ command: CommandDescriptor, to menu: NSMenu) {
        guard command.separatorBefore, menu.numberOfItems > 0 else { return }
        menu.addItem(.separator())
    }

    static func submenu(named name: String, in menu: NSMenu) -> NSMenu {
        if let existing = menu.item(withTitle: name)?.submenu { return existing }
        let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
        item.submenu = NSMenu(title: name)
        menu.addItem(item)
        return item.submenu!
    }

    static func attachRecentMenu(in main: NSMenu, delegate: NSMenuDelegate?) {
        guard let item = findItem(id: CommandCatalog.openRecentID, in: main) else { return }
        item.action = nil
        item.submenu = NSMenu(title: item.title)
        item.submenu?.delegate = delegate
    }

    public static func findItem(id: String, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.identifier?.rawValue == id { return item }
            if let found = item.submenu.flatMap({ findItem(id: id, in: $0) }) { return found }
        }
        return nil
    }
}
