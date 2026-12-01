import AppKit

/// Tool windows (settings, batch, duplicates…) that Esc closes like a popup.
public protocol ClosesOnEscape: AnyObject {}

/// A view controller that needs Esc itself for a while (e.g. while recording a shortcut).
public protocol HandlesEscape: AnyObject {
    var handlesEscape: Bool { get }
}

/// Esc dismisses the frontmost popup: an alert, a sheet, a modal panel or a tool window.
/// A popup's own Esc button (Cancel) wins; viewer and browser windows keep their own Esc behaviour.
public enum EscapeKey {
    enum Kind: Equatable {
        case modal, sheet, tool
    }

    public static func install() -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { handle($0, in: NSApp.keyWindow) }
    }

    /// Returns nil when Esc dismissed `window`, otherwise the event for normal handling.
    static func handle(_ event: NSEvent, in window: NSWindow?) -> NSEvent? {
        guard isPlainEscape(event), let window = window, let kind = kind(of: window), !wantsEscape(window) else { return event }
        if !window.performKeyEquivalent(with: event) { dismiss(window, kind) }
        return nil
    }

    static func isPlainEscape(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    }

    static func kind(of window: NSWindow) -> Kind? {
        if NSApp.modalWindow === window { return .modal }
        if window.sheetParent != nil { return .sheet }
        return window.windowController is ClosesOnEscape ? .tool : nil
    }

    static func wantsEscape(_ window: NSWindow) -> Bool {
        (window.contentViewController as? HandlesEscape)?.handlesEscape ?? false
    }

    /// Cancels like a Cancel button would: modal alerts and panels return `.cancel`, sheets end with `.cancel`.
    static func dismiss(_ window: NSWindow, _ kind: Kind) {
        switch kind {
        case .modal: NSApp.stopModal(withCode: .cancel)
        case .sheet: window.sheetParent?.endSheet(window, returnCode: .cancel)
        case .tool: window.performClose(nil)
        }
    }
}

extension PreferencesWindowController: ClosesOnEscape {}
extension ShortcutEditorWindowController: ClosesOnEscape {}
extension DuplicateFinderWindowController: ClosesOnEscape {}
extension BatchWindowController: ClosesOnEscape {}
extension MetadataPanelController: ClosesOnEscape {}
extension ScanWindowController: ClosesOnEscape {}

extension ShortcutEditorViewController: HandlesEscape {
    /// While recording, Esc cancels the recording instead of closing the editor.
    public var handlesEscape: Bool { recordingRow != nil }
}
