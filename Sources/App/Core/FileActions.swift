import AppKit

/// File actions shared by the viewer and the thumbnail browser. Moves are undoable through `undoManager`.
/// `onChange` runs after the file system changed (including undo/redo) so the caller can refresh.
public final class FileActions {
    let prefs: Preferences
    weak var window: NSWindow?
    let undoManager: UndoManager
    public var onChange: (() -> Void)?
    /// Files the last Undo brought back (empty after a Redo), so the caller can show them.
    public private(set) var restored: [URL] = []

    public init(prefs: Preferences = .shared, window: NSWindow?, undoManager: UndoManager = UndoManager()) {
        self.prefs = prefs
        self.window = window
        self.undoManager = undoManager
    }

    // MARK: Trash

    /// Moves files to the Trash after the (optional) confirmation. Returns the moves performed.
    @discardableResult
    public func trash(_ urls: [URL]) -> [FileMove] {
        guard !urls.isEmpty, confirmTrash(urls) else { return [] }
        return perform("Move to Trash") { try FileOperations.trash(urls) }
    }

    func confirmTrash(_ urls: [URL]) -> Bool {
        guard prefs.value(PrefKeys.confirmDelete) else { return true }
        let what = urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "\(urls.count) files"
        return Dialogs.confirm("Move \(what) to the Trash?", info: "You can restore it from the Trash or with Undo.", ok: "Move to Trash")
    }

    // MARK: Rename

    @discardableResult
    public func rename(_ url: URL, to name: String) -> FileMove? {
        perform("Rename") { [try FileOperations.rename(url, to: name)] }.first
    }

    /// Asks for a new name (pre-filled with the current one).
    @discardableResult
    public func promptRename(_ url: URL) -> FileMove? {
        guard let name = TextPrompt.ask("Rename “\(url.lastPathComponent)” to:", defaultValue: url.lastPathComponent, in: window),
              name != url.lastPathComponent else { return nil }
        return rename(url, to: name)
    }

    // MARK: Copy and move

    @discardableResult
    public func move(_ urls: [URL], to folder: URL) -> [FileMove] {
        perform("Move") { try FileOperations.move(urls, to: folder) }
    }

    @discardableResult
    public func copy(_ urls: [URL], to folder: URL) -> [URL] {
        var copied: [URL] = []
        Dialogs.attempt(in: window) { copied = try FileOperations.copy(urls, to: folder) }
        onChange?()
        return copied
    }

    public func chooseAndMove(_ urls: [URL]) {
        OpenPanels.chooseFolder(prompt: "Move Here") { [weak self] folder in self?.move(urls, to: folder) }
    }

    public func chooseAndCopy(_ urls: [URL]) {
        OpenPanels.chooseFolder(prompt: "Copy Here") { [weak self] folder in self?.copy(urls, to: folder) }
    }

    // MARK: Undo plumbing

    /// Runs a move-producing operation, registers its undo and notifies the caller.
    func perform(_ name: String, _ work: () throws -> [FileMove]) -> [FileMove] {
        var moves: [FileMove] = []
        Dialogs.attempt(in: window) { moves = try work() }
        register(moves, name: name, undoing: true)
        onChange?()
        return moves
    }

    /// `undoing`: whether running the registered step is an Undo (true) or a Redo (false).
    func register(_ moves: [FileMove], name: String, undoing: Bool) {
        guard !moves.isEmpty else { return }
        undoManager.registerUndo(withTarget: self) { actions in
            actions.reverse(moves, name: name, undoing: undoing)
        }
        undoManager.setActionName(name)
    }

    /// Undo: move files back, and register the redo (the same moves again).
    func reverse(_ moves: [FileMove], name: String, undoing: Bool) {
        Dialogs.attempt(in: window) { try FileOperations.undo(moves) }
        restored = undoing ? moves.map(\.from) : []
        let redo = moves.map { FileMove(from: $0.to, to: $0.from) }
        register(redo, name: name, undoing: !undoing)
        onChange?()
    }
}
