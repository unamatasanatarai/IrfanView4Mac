import AppKit

/// File > Thumbnails: folder tree on the left, thumbnail grid on the right, with filter, sort, size and tags.
public final class ThumbnailBrowserWindowController: NSWindowController, NSWindowDelegate, NSCollectionViewDataSource,
    NSCollectionViewDelegate, NSMenuItemValidation, NSSearchFieldDelegate {
    let prefs: Preferences
    let tags: TagStore
    let cache: ThumbnailCache
    public internal(set) var model = BrowserModel()
    public private(set) var items: [FileEntry] = []
    public let tree: FolderTreeController
    public let grid = ThumbnailCollectionView()
    let topBar = BrowserTopBar()
    let statusLabel = NSTextField(labelWithString: "")
    let undo = UndoManager()
    lazy var fileActions: FileActions = makeFileActions()
    /// Opens files in a viewer (set by the app delegate).
    public var onOpen: (([URL]) -> Void)?
    /// Starts a batch job with files (set by the app delegate).
    public var onBatch: (([URL]) -> Void)?
    var activeDialog: AnyObject?
    /// The user's selection, kept while filters hide some of it so it comes back when they are cleared.
    var rememberedSelection: [URL] = []
    /// Watches the shown folder so changes on disk (saves, renames, other apps) refresh the grid.
    var watcher: FolderWatcher?

    public init(prefs: Preferences = .shared, tags: TagStore = .shared, cache: ThumbnailCache = .shared, roots: [FolderNode] = FolderNode.roots()) {
        self.prefs = prefs
        self.tags = tags
        self.cache = cache
        tree = FolderTreeController(roots: roots)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Thumbnails"
        super.init(window: window)
        configure(window)
        NotificationCenter.default.addObserver(self, selector: #selector(tagsChanged), name: TagStore.didChange, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ window: NSWindow) {
        window.delegate = self
        window.minSize = NSSize(width: 600, height: 400)
        window.contentView = makeContent()
        window.setContentSize(NSSize(width: 1100, height: 720))
        window.center()
        window.setFrameAutosaveName("ThumbnailsWindow")
        tree.onSelect = { [weak self] url in self?.show(folder: url, select: nil, revealInTree: false) }
        configureGrid()
        configureTopBar()
    }

    func makeContent() -> NSView {
        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        let treeScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 230, height: 700))
        treeScroll.documentView = tree.outline
        treeScroll.hasVerticalScroller = true
        let gridScroll = NSScrollView()
        gridScroll.documentView = grid
        gridScroll.hasVerticalScroller = true
        split.addArrangedSubview(treeScroll)
        split.addArrangedSubview(BrowserPaneView(top: topBar, content: gridScroll, status: statusLabel))
        split.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        return split
    }

    func configureGrid() {
        let layout = NSCollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.register(ThumbnailItem.self, forItemWithIdentifier: ThumbnailItem.identifier)
        grid.dataSource = self
        grid.delegate = self
        grid.backgroundColors = [.controlBackgroundColor]
        grid.onOpen = { [weak self] in self?.openSelected() }
        grid.menuProvider = { [weak self] in self?.contextMenu() }
        applyThumbnailSize()
    }

    func configureTopBar() {
        ActionTarget.attach(to: topBar.refresh) { [weak self] _ in self?.forceRefresh() }
        topBar.filter.delegate = self
        topBar.sort.removeAllItems()
        topBar.sort.addItems(withTitles: FileSortOrder.allCases.map(\.displayName))
        ActionTarget.attach(to: topBar.sort) { [weak self] in self?.sortChanged(($0 as? NSPopUpButton)?.indexOfSelectedItem ?? 0) }
        topBar.size.doubleValue = prefs.value(PrefKeys.thumbnailSize)
        ActionTarget.attach(to: topBar.size) { [weak self] in self?.sizeChanged($0.doubleValue) }
        ActionTarget.attach(to: topBar.tagged) { [weak self] in self?.taggedOnlyChanged(($0 as? NSButton)?.state == .on) }
    }

    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        undo
    }

    func makeFileActions() -> FileActions {
        let actions = FileActions(prefs: prefs, window: window, undoManager: undo)
        actions.onChange = { [weak self] in self?.refresh() }
        return actions
    }

    // MARK: Loading

    /// Shows a folder, optionally selecting a file and revealing the folder in the tree.
    public func show(folder: URL, select: URL?, revealInTree: Bool = true) {
        showWindow(nil)
        model.load(folder: folder)
        watch(folder)
        prefs.set(folder.path, for: PrefKeys.browserLastFolder)
        reload(selecting: select.map { [$0] } ?? [])
        if revealInTree { tree.reveal(folder) }
    }

    func watch(_ folder: URL?) {
        guard watcher?.folder != folder else { return }
        watcher = folder.map { FolderWatcher(folder: $0) { [weak self] in self?.refresh() } }
    }

    /// Re-reads the folder whenever the window comes to the front (catches changes made while it was hidden).
    public func windowDidBecomeKey(_ notification: Notification) {
        refresh()
    }

    public func windowWillClose(_ notification: Notification) {
        watch(nil)
    }

    /// Refresh button: forgets the cached thumbnails of the shown files and re-reads the folder.
    @objc public func forceRefresh() {
        cache.invalidate(items.map(\.url), maxPixel: thumbnailPixels)
        refresh()
    }

    /// Re-reads the current folder, keeping the selection where possible.
    @objc public func refresh() {
        guard let folder = model.folder else { return reload(selecting: selectedURLs) }
        let selection = selectedURLs
        model.load(folder: folder)
        reload(selecting: selection)
    }

    func showSearchResults(_ results: [FileEntry], title: String) {
        watch(nil)
        model.showResults(results, title: title)
        reload(selecting: [])
    }

    func reload(selecting urls: [URL]) {
        rememberedSelection = urls
        applyItems()
    }

    /// Re-applies filter/sort/tags without forgetting the remembered selection.
    func reapply() {
        applyItems()
    }

    func applyItems() {
        let urls = rememberedSelection
        items = model.items(tags: tags)
        grid.reloadData()
        grid.layoutSubtreeIfNeeded()
        let wanted = Set(urls.map(\.canonical))
        let paths = items.indices.filter { wanted.contains(items[$0].url.canonical) }.map { IndexPath(item: $0, section: 0) }
        grid.selectionIndexPaths = Set(paths)
        paths.first.map { grid.scrollToItems(at: [$0], scrollPosition: .centeredVertically) }
        updateStatus()
    }

    func updateStatus() {
        window?.title = "Thumbnails – \(model.title)"
        topBar.path.stringValue = model.title
        statusLabel.stringValue = BrowserModel.summary(items: items, selected: selectedEntries)
    }

    public var selectedEntries: [FileEntry] {
        grid.selectionIndexPaths.map(\.item).sorted().filter { $0 < items.count }.map { items[$0] }
    }

    public var selectedURLs: [URL] { selectedEntries.map(\.url) }

    // MARK: Top bar

    public func controlTextDidChange(_ obj: Notification) {
        model.filter = topBar.filter.stringValue
        reapply()
    }

    func sortChanged(_ index: Int) {
        model.sort = FileSortOrder.allCases[index]
        reapply()
    }

    func sizeChanged(_ value: Double) {
        prefs.set(value, for: PrefKeys.thumbnailSize)
        applyThumbnailSize()
        reapply()
    }

    func taggedOnlyChanged(_ on: Bool) {
        model.taggedOnly = on
        reapply()
    }

    @objc func tagsChanged() {
        reapply()
    }

    var thumbnailSide: CGFloat { CGFloat(prefs.value(PrefKeys.thumbnailSize)) }
    var thumbnailPixels: Int { Int(thumbnailSide * 2) }

    func applyThumbnailSize() {
        let labels: CGFloat = prefs.value(PrefKeys.showThumbnailLabels) ? 20 : 0
        (grid.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize = NSSize(width: thumbnailSide + 8, height: thumbnailSide + 8 + labels)
    }

    // MARK: Collection view

    public func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    public func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: ThumbnailItem.identifier, for: indexPath)
        let url = items[indexPath.item].url
        (item as? ThumbnailItem).map { configure($0, url: url) }
        return item
    }

    func configure(_ item: ThumbnailItem, url: URL) {
        item.configure(url: url, tagged: tags.isTagged(url), showLabel: prefs.value(PrefKeys.showThumbnailLabels))
        cache.thumbnail(for: url, maxPixel: thumbnailPixels) { [weak item] image in item?.setThumbnail(image, for: url) }
    }

    public func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        (item as? ThumbnailItem)?.url.map { cache.cancel($0, maxPixel: thumbnailPixels) }
    }

    public func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        selectionChanged()
    }

    public func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        selectionChanged()
    }

    func selectionChanged() {
        rememberedSelection = selectedURLs
        updateStatus()
        openOnSelectIfEnabled()
        guard MetadataPanelController.shared.window?.isVisible == true, let url = selectedURLs.first else { return }
        MetadataPanelController.shared.update(info: try? ImageDecoder.info(for: url))
    }

    /// "Select to open": a single selected image opens in the viewer while the grid keeps the keyboard focus,
    /// so clicking or arrowing through thumbnails previews each one.
    func openOnSelectIfEnabled() {
        let urls = selectedURLs
        guard prefs.value(PrefKeys.openOnSelect), urls.count == 1 else { return }
        onOpen?(urls)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(grid)
    }

    // MARK: Validation

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let name = item.action.map(NSStringFromSelector) ?? ""
        return BrowserValidation.enabled(name, hasSelection: !selectedURLs.isEmpty, hasFolder: model.folder != nil, hasItems: !items.isEmpty)
    }
}

enum BrowserValidation {
    static let needsSelection: Set<String> = [
        "openSelectedImages:", "renameFile:", "moveFileTo:", "copyFileTo:", "moveToTrash:", "revealInFinder:",
        "copyFilePath:", "toggleTag:", "copy:", "showImageInfo:", "showMetadata:", "editMetadata:"
    ]
    static let needsFolder: Set<String> = ["newFolder:", "paste:", "reloadImage:"]

    static func enabled(_ name: String, hasSelection: Bool, hasFolder: Bool, hasItems: Bool) -> Bool {
        if needsSelection.contains(name) { return hasSelection }
        if needsFolder.contains(name) { return hasFolder }
        let needsItems: Set<String> = ["startSlideshow:", "showBatchConversion:", "printImages:"]
        return needsItems.contains(name) ? hasItems : true
    }
}

/// Path, filter field, sort menu, size slider and "tagged only" switch above the grid (frame layout).
final class BrowserTopBar: NSView {
    let path = NSTextField(labelWithString: "")
    let filter = TextInput.style(NSSearchField())
    let sort = NSPopUpButton()
    let size = NSSlider(value: 160, minValue: 64, maxValue: 400, target: nil, action: nil)
    let tagged = NSButton(checkboxWithTitle: "Tagged only", target: nil, action: nil)
    let refresh = NSButton(title: "Refresh", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        path.lineBreakMode = .byTruncatingHead
        path.textColor = .secondaryLabelColor
        filter.placeholderString = "Filter (e.g. *.jpg)"
        refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh")
        refresh.imagePosition = .imageLeading
        refresh.toolTip = "Re-read the folder and regenerate thumbnails (F5)"
        [path, filter, sort, size, tagged, refresh].forEach(addSubview)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let h = bounds.height, y = (h - 24) / 2
        var x = bounds.width - 8
        for (view, width) in [(refresh, 96.0), (tagged, 110.0), (size, 110.0), (sort, 190.0), (filter, 180.0)] as [(NSView, CGFloat)] {
            x -= width
            view.frame = NSRect(x: x, y: y, width: width, height: 24)
            x -= 8
        }
        path.frame = NSRect(x: 10, y: y + 4, width: max(0, x - 10), height: 16)
    }
}

/// Top bar, grid and status line stacked by frame.
final class BrowserPaneView: NSView {
    let top: NSView
    let content: NSView
    let status: NSView

    init(top: NSView, content: NSView, status: NSView) {
        self.top = top
        self.content = content
        self.status = status
        super.init(frame: NSRect(x: 0, y: 0, width: 860, height: 700))
        [top, content, status].forEach(addSubview)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        top.frame = NSRect(x: 0, y: h - 36, width: w, height: 36)
        status.frame = NSRect(x: 10, y: 3, width: w - 20, height: 16)
        content.frame = NSRect(x: 0, y: 22, width: w, height: max(0, h - 58))
    }
}
