import Cocoa

enum EscapeTests {
    static func esc(_ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    }

    static func window() -> NSWindow {
        NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    }

    static func run(_ t: TestRunner) {
        t("Esc closes tool windows but leaves viewers, other keys and shortcut recording alone") {
            let duplicates = DuplicateFinderWindowController(prefs: Preferences(defaults: testDefaults()))
            duplicates.showWindow(nil)
            try expect(EscapeKey.handle(esc(), in: duplicates.window) == nil)
            try expect(!(duplicates.window?.isVisible ?? true), "Esc closed the tool window")
            let plain = window()
            plain.orderFront(nil)
            try expect(EscapeKey.handle(esc(), in: plain) != nil, "a main window keeps its own Esc handling")
            try expect(EscapeKey.handle(esc(), in: nil) != nil)
            try expect(EscapeKey.handle(esc(.command), in: duplicates.window) != nil, "⌘Esc is not Esc")
            try expect(EscapeKey.handle(AppDelegateTests.key("q", []), in: duplicates.window) != nil)
            let editor = ShortcutEditorWindowController()
            let content = editor.window?.contentViewController as! ShortcutEditorViewController
            content.recordingRow = 0
            try expect(EscapeKey.handle(esc(), in: editor.window) != nil, "recording a shortcut takes Esc itself")
            content.recordingRow = nil
            try expect(EscapeKey.handle(esc(), in: editor.window) == nil)
            plain.orderOut(nil)
        }
        t("Esc cancels sheets, presses a popup's own Cancel button and stops modal alerts") {
            let parent = window()
            parent.orderFront(nil)
            let sheet = window()
            var returned: NSApplication.ModalResponse?
            parent.beginSheet(sheet) { returned = $0 }
            waitUntil { sheet.sheetParent != nil }
            try expectEqual(EscapeKey.kind(of: sheet), .sheet)
            try expect(EscapeKey.handle(esc(), in: sheet) == nil)
            waitUntil { returned != nil }
            try expectEqual(returned, .cancel)

            var cancelled = false
            let form = FormDialog(title: "Form", rows: [])
            form.onCancel = { cancelled = true }
            form.present(in: parent)
            let formSheet = form.view.window!
            waitUntil { formSheet.sheetParent != nil }
            try expect(EscapeKey.handle(esc(), in: formSheet) == nil)
            try expect(cancelled, "the dialog's own Cancel button ran")

            let alert = NSAlert()
            alert.messageText = "Only an OK button"
            RunLoop.main.perform(inModes: [.modalPanel]) {
                _ = EscapeKey.handle(esc(), in: NSApp.modalWindow)
            }
            try expectEqual(alert.runModal(), .cancel)
            parent.orderOut(nil)
        }
        t("Revealing and opening files go through hooks, so tests never open Finder") {
            let before = (TestMain.revealed.count, TestMain.opened.count)
            let url = URL(fileURLWithPath: NSTemporaryDirectory())
            FileOperations.reveal([url])
            FileOperations.openInDefaultApp(url)
            try expectEqual(TestMain.revealed.count, before.0 + 1)
            try expectEqual(TestMain.opened.count, before.1 + 1)
        }
    }
}
