import AppKit

/// A node of the folder tree: a section header (no URL) or a folder whose subfolders load lazily.
public final class FolderNode {
    public let title: String
    public let url: URL?
    private var loaded: [FolderNode]?
    private let fixedChildren: [FolderNode]?

    public init(title: String, url: URL?, children: [FolderNode]? = nil) {
        self.title = title
        self.url = url
        fixedChildren = children
    }

    public var isHeader: Bool { url == nil }
    var depth: Int { url?.pathComponents.count ?? 0 }

    public var children: [FolderNode] {
        if let fixed = fixedChildren { return fixed }
        if let loaded = loaded { return loaded }
        let list = url.map(FolderNode.subfolders) ?? []
        loaded = list
        return list
    }

    public func reload() {
        loaded = nil
    }

    /// Visible, non-package subfolders in natural order. Symbolic links are not followed.
    static func subfolders(of url: URL) -> [FolderNode] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return items.filter(isPlainFolder)
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { FolderNode(title: $0.lastPathComponent, url: $0) }
    }

    static func isPlainFolder(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
        return v?.isDirectory == true && v?.isPackage != true && v?.isSymbolicLink != true
    }

    /// Favorites (home, desktop, pictures, downloads, documents) and mounted volumes.
    public static func roots() -> [FolderNode] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let favorites = ["", "Desktop", "Pictures", "Downloads", "Documents"].map { name -> FolderNode in
            let url = name.isEmpty ? home : home.appendingPathComponent(name)
            return FolderNode(title: name.isEmpty ? home.lastPathComponent : name, url: url)
        }
        let volumes = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [])
            .map { FolderNode(title: FileManager.default.displayName(atPath: $0.path), url: $0) }
        return [FolderNode(title: "Favorites", url: nil, children: favorites), FolderNode(title: "Locations", url: nil, children: volumes)]
    }
}

/// Outline view data source for the folder tree.
public final class FolderTreeController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    public let outline = NSOutlineView()
    public private(set) var roots: [FolderNode]
    public var onSelect: ((URL) -> Void)?
    /// True while the tree selects a folder programmatically, so `onSelect` only reports user clicks.
    var isRevealing = false

    public init(roots: [FolderNode] = FolderNode.roots()) {
        self.roots = roots
        super.init()
        let column = NSTableColumn(identifier: .init("folder"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.dataSource = self
        outline.delegate = self
        outline.reloadData()
        roots.forEach { outline.expandItem($0) }
    }

    func node(_ item: Any?) -> FolderNode? { item as? FolderNode }

    public func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        node(item)?.children.count ?? roots.count
    }

    public func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        node(item)?.children[index] ?? roots[index]
    }

    public func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        node(item).map { $0.isHeader || !$0.children.isEmpty } ?? false
    }

    public func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        node(item)?.isHeader ?? false
    }

    public func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        !(node(item)?.isHeader ?? true)
    }

    public func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let node = self.node(item)
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: node?.title ?? "")
        label.lineBreakMode = .byTruncatingMiddle
        let icon = NSImageView(image: NSImage(systemSymbolName: node?.isHeader == true ? "star" : "folder", accessibilityDescription: nil) ?? NSImage())
        let stack = Controls.row([icon, label])
        stack.frame = NSRect(x: 0, y: 0, width: 200, height: 20)
        stack.autoresizingMask = [.width]
        cell.addSubview(stack)
        cell.textField = label
        return node?.isHeader == true ? label : cell
    }

    public func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isRevealing else { return }
        node(outline.item(atRow: outline.selectedRow))?.url.map { onSelect?($0) }
    }

    /// Expands the tree down to `url` (when it is below a root) and selects it.
    public func reveal(_ url: URL) {
        isRevealing = true
        defer { isRevealing = false }
        let path = url.standardizedFileURL.pathComponents
        var current = roots.flatMap(\.children).filter { FolderTreeController.contains($0, path) }.max { $0.depth < $1.depth }
        while let node = current, node.url?.standardizedFileURL.pathComponents != path {
            outline.expandItem(node)
            current = node.children.first { FolderTreeController.contains($0, path) }
        }
        select(current)
    }

    /// Whether `node`'s folder is `path` or one of its ancestors.
    static func contains(_ node: FolderNode, _ path: [String]) -> Bool {
        node.url.map { isPrefix($0, of: path) } ?? false
    }

    func select(_ node: FolderNode?) {
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        outline.selectRowIndexes([row], byExtendingSelection: false)
        outline.scrollRowToVisible(row)
    }

    static func isPrefix(_ url: URL, of path: [String]) -> Bool {
        let components = url.standardizedFileURL.pathComponents
        return path.starts(with: components)
    }
}
