import AppKit

/// File menu actions on the image shown in the viewer.
extension ViewerWindowController {
    func makeFileActions() -> FileActions {
        let actions = FileActions(prefs: prefs, window: window, undoManager: fileUndo)
        // After Undo of Move to Trash, show the file that came back.
        actions.onChange = { [weak self, unowned actions] in self?.refreshFolder(selecting: actions.restored.first) }
        return actions
    }

    @objc func moveToTrash(_ sender: Any?) {
        guard let url = navigator.current, confirmDiscardChanges() else { return }
        imageDocument = nil
        fileActions.trash([url])
    }

    @objc func renameFile(_ sender: Any?) {
        guard let url = navigator.current, confirmDiscardChanges(), let move = fileActions.promptRename(url) else { return }
        refreshFolder(selecting: move.to)
    }

    @objc func moveFileTo(_ sender: Any?) {
        guard let url = navigator.current else { return }
        fileActions.chooseAndMove([url])
    }

    @objc func copyFileTo(_ sender: Any?) {
        guard let url = navigator.current else { return }
        fileActions.chooseAndCopy([url])
    }

    @objc func revealInFinder(_ sender: Any?) {
        navigator.current.map { FileOperations.reveal([$0]) }
    }

    @objc func copyFilePath(_ sender: Any?) {
        navigator.current.map { FileOperations.copyPaths([$0]) }
    }

    @objc func toggleTag(_ sender: Any?) {
        navigator.current.map { TagStore.shared.toggle([$0]) }
        updateChrome()
    }

    /// Re-reads the folder after files changed: keeps the current file, selects `url`, or shows the nearest one.
    func refreshFolder(selecting url: URL?) {
        guard let folder = (url ?? navigator.current)?.deletingLastPathComponent() else { return }
        let oldIndex = navigator.index ?? 0
        navigator.reload(scan(folder))
        url.map { navigator.select($0) }
        if navigator.index == nil, !navigator.isEmpty { navigator.move(.index(min(oldIndex, navigator.count - 1)), wrap: false) }
        showCurrent()
    }
}
