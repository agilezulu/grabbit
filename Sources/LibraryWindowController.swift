import AppKit

/// Every image in the library, as a grid of thumbnails grouped by day.
/// Double-click (or Return) opens an image in the editor, bringing it into
/// the strip if it isn't there; right-click for Reveal in Finder and Delete.
final class LibraryWindowController: NSWindowController, NSWindowDelegate,
                                     NSCollectionViewDataSource, NSCollectionViewDelegate {

    private(set) static var shared: LibraryWindowController?

    static func show() {
        let controller = shared ?? LibraryWindowController()
        shared = controller
        controller.reload()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .grabbitLibraryWindowChanged, object: nil)
    }

    static func hide() {
        shared?.window?.performClose(nil)
    }

    /// Whether the Library window is on screen (the editor's Library button shows it).
    static var isOpen: Bool { shared?.window?.isVisible == true }

    private let collectionView = LibraryCollectionView()
    private let emptyLabel = NSTextField(labelWithString: "No images in the library yet.")
    let thumbnails = LibraryThumbnailLoader()
    private var days: [LibraryGrouping.Day] = []
    private var inEditor: Set<URL> = []

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Library"
        window.minSize = NSSize(width: 420, height: 300)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("GrabbitLibrary")
        if !window.setFrameUsingName("GrabbitLibrary") { window.center() }
        super.init(window: window)
        window.delegate = self
        buildUI()

        thumbnails.onLoaded = { [weak self] url, image in self?.show(image, for: url) }
        let nc = NotificationCenter.default
        nc.addObserver(forName: .grabbitLibraryChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.window?.isVisible == true else { return }
            self.reload()
        }
        nc.addObserver(forName: .grabbitThumbnailChanged, object: nil, queue: .main) { [weak self] note in
            guard let self, let url = note.object as? URL,
                  let thumb = note.userInfo?["thumbnail"] as? NSImage else { return }
            self.thumbnails.replace(thumb, for: url)
            self.show(thumb, for: url)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = LibraryItemView.size
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 14
        layout.sectionInset = NSEdgeInsets(top: 6, left: 18, bottom: 18, right: 18)
        layout.headerReferenceSize = NSSize(width: 0, height: 34)
        layout.sectionHeadersPinToVisibleBounds = true

        collectionView.collectionViewLayout = layout
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.backgroundColors = [.windowBackgroundColor]
        collectionView.register(LibraryGridItem.self, forItemWithIdentifier: LibraryGridItem.identifier)
        collectionView.register(LibraryHeaderView.self,
                                forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
                                withIdentifier: LibraryHeaderView.identifier)
        collectionView.onOpen   = { [weak self] in self?.openSelected() }
        collectionView.onDelete = { [weak self] in self?.deleteSelected() }
        collectionView.menuProvider = { [weak self] in self?.contextMenu() }

        let scroll = NSScrollView()
        scroll.documentView = collectionView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scroll)

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
    }

    // MARK: Data

    private func reload() {
        let entries = LibraryManager.shared.loadEntries()
        days = LibraryGrouping.byDay(entries)
        inEditor = EditorWindowController.shared?.stripURLs ?? []
        emptyLabel.isHidden = !entries.isEmpty
        let count = entries.count
        window?.subtitle = count == 1 ? "1 image" : "\(count) images"
        collectionView.reloadData()
    }

    private func entry(at path: IndexPath) -> LibraryEntry? {
        guard path.section < days.count, path.item < days[path.section].entries.count else { return nil }
        return days[path.section].entries[path.item]
    }

    private var selectedURLs: [URL] {
        collectionView.selectionIndexPaths.sorted().compactMap { entry(at: $0)?.libraryURL }
    }

    /// Puts a thumbnail that just arrived into the visible cells showing `url`.
    /// It uses `image` as given: asking the loader again could miss (its
    /// memory cache drops images whenever it likes) and start another load,
    /// whose arrival would bring us back here, round and round.
    private func show(_ image: NSImage, for url: URL) {
        for path in collectionView.indexPathsForVisibleItems() where entry(at: path)?.libraryURL == url {
            (collectionView.item(at: path) as? LibraryGridItem)?.thumbnail = image
        }
    }

    // MARK: Actions

    private func openSelected() {
        // Several: bring them all in, ending on the first (newest).
        for url in selectedURLs.reversed() { EditorWindowController.openLibraryImage(url) }
        inEditor = EditorWindowController.shared?.stripURLs ?? []
        for path in collectionView.indexPathsForVisibleItems() {
            if let e = entry(at: path) { (collectionView.item(at: path) as? LibraryGridItem)?.isInEditor = inEditor.contains(e.libraryURL) }
        }
    }

    private func revealSelected() {
        NSWorkspace.shared.activateFileViewerSelecting(selectedURLs)
    }

    private func deleteSelected() {
        let urls = selectedURLs
        guard !urls.isEmpty, let window else { return }
        let alert = NSAlert()
        alert.messageText = urls.count == 1 ? "Delete this image?" : "Delete \(urls.count) images?"
        alert.informativeText = urls.count == 1
            ? "The image and its annotations will be removed from the library and deleted from disk."
            : "These images and their annotations will be removed from the library and deleted from disk."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            EditorWindowController.shared?.forgetLibraryImages(urls)
            LibraryManager.shared.deleteImages(urls)   // reloads this window once done
        }
    }

    private func contextMenu() -> NSMenu? {
        let count = collectionView.selectionIndexPaths.count
        guard count > 0 else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
            let target = MenuAction(action)
            item.target = target
            item.representedObject = target   // keeps it alive
            menu.addItem(item)
        }
        add(count == 1 ? "Open in Editor" : "Open \(count) in Editor") { [weak self] in self?.openSelected() }
        add("Reveal in Finder") { [weak self] in self?.revealSelected() }
        menu.addItem(.separator())
        add(count == 1 ? "Delete…" : "Delete \(count) Images…") { [weak self] in self?.deleteSelected() }
        return menu
    }

    // MARK: NSCollectionViewDataSource

    func numberOfSections(in collectionView: NSCollectionView) -> Int { days.count }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        days[section].entries.count
    }

    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: LibraryGridItem.identifier, for: indexPath)
        guard let item = item as? LibraryGridItem, let e = entry(at: indexPath) else { return item }
        item.thumbnail = thumbnails.thumbnail(for: e.libraryURL)
        item.captured = DateFormatter.localizedString(from: e.capturedAt, dateStyle: .medium, timeStyle: .short)
        item.isInEditor = inEditor.contains(e.libraryURL)
        return item
    }

    func collectionView(_ collectionView: NSCollectionView,
                        viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                        at indexPath: IndexPath) -> NSView {
        let view = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: LibraryHeaderView.identifier,
                                                        for: indexPath)
        if let header = view as? LibraryHeaderView, indexPath.section < days.count {
            let day = days[indexPath.section]
            header.title = LibraryGrouping.title(for: day.start)
            header.count = day.entries.count
        }
        return view
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        // Posted after the window has gone, so `isOpen` reads false.
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .grabbitLibraryWindowChanged, object: nil)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // The strip may have changed while the window was in the background.
        let now = EditorWindowController.shared?.stripURLs ?? []
        if now != inEditor { inEditor = now; collectionView.reloadData() }
    }
}

// MARK: - Thumbnails

/// Thumbnails for the Library window: from `ThumbnailCache` when it has them,
/// else made and cached. Plain images are read small in the background;
/// images with a sidecar (annotations, border, shadow) are rendered on the
/// main thread, one per turn of the run loop.
final class LibraryThumbnailLoader {

    var onLoaded: ((URL, NSImage) -> Void)?

    /// Thumbnails at hand. An NSCache, so they go when memory is short; it may
    /// drop one at any moment, even right after it's put in.
    var memory = NSCache<NSURL, NSImage>()
    /// How many loads have started (one per image, unless its thumbnail was dropped).
    private(set) var loadsStarted = 0
    private var pending: Set<URL> = []
    private var toRender: [URL] = []
    private var rendering = false

    /// The thumbnail if it's at hand; otherwise nil, and `onLoaded` follows.
    func thumbnail(for url: URL) -> NSImage? {
        if let image = memory.object(forKey: url as NSURL) { return image }
        load(url)
        return nil
    }

    func replace(_ image: NSImage, for url: URL) {
        memory.setObject(image, forKey: url as NSURL)
    }

    private func load(_ url: URL) {
        guard pending.insert(url).inserted else { return }
        loadsStarted += 1
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if let cached = ThumbnailCache.shared.thumbnail(for: url) {
                DispatchQueue.main.async { self?.loaded(cached, for: url) }
                return
            }
            let sidecar = LibraryManager.shared.sidecarURL(for: url)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                DispatchQueue.main.async { self?.queueRender(url) }
                return
            }
            let madeAt = Date()
            guard let thumb = LibraryManager.thumbnail(at: url) else { return }
            if let cg = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                LibraryManager.shared.io.async { ThumbnailCache.shared.store(cg, for: url, madeAt: madeAt) }
            }
            DispatchQueue.main.async { self?.loaded(thumb, for: url) }
        }
    }

    private func loaded(_ image: NSImage, for url: URL) {
        pending.remove(url)
        memory.setObject(image, forKey: url as NSURL)
        onLoaded?(url, image)
    }

    private func queueRender(_ url: URL) {
        toRender.append(url)
        guard !rendering else { return }
        rendering = true
        renderNext()
    }

    private func renderNext() {
        // Newest requests first: those are what's on screen now.
        guard let url = toRender.popLast() else { rendering = false; return }
        let madeAt = Date()
        if let (doc, _) = EditorWindowController.loadLibraryDocument(url) {
            let thumb = LibraryManager.shared.makeThumbnail(doc.rendered())
            if let cg = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                LibraryManager.shared.io.async { ThumbnailCache.shared.store(cg, for: url, madeAt: madeAt) }
            }
            loaded(thumb, for: url)
        } else {
            pending.remove(url)
        }
        DispatchQueue.main.async { [weak self] in self?.renderNext() }
    }
}

// MARK: - Views

/// The grid: double-click or Return opens, Delete deletes, right-click shows
/// a menu for the clicked image (selecting it first if it wasn't).
final class LibraryCollectionView: NSCollectionView {
    var onOpen: (() -> Void)?
    var onDelete: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        let p = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, indexPathForItem(at: p) != nil { onOpen?() }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: onOpen?()                       // Return, Enter
        case 51, 117: onDelete?()                    // Delete, Forward Delete
        default: super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        guard let path = indexPathForItem(at: p) else { return nil }
        if !selectionIndexPaths.contains(path) {
            deselectAll(nil)
            selectItems(at: [path], scrollPosition: [])
        }
        return menuProvider?()
    }
}

final class LibraryGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("LibraryGridItem")

    private var itemView: LibraryItemView { view as! LibraryItemView }

    override func loadView() { view = LibraryItemView() }

    var thumbnail: NSImage? {
        get { itemView.imageView.image }
        set { itemView.imageView.image = newValue }
    }
    /// When it was captured: shown as the tile's tooltip.
    var captured: String? {
        get { itemView.toolTip }
        set { itemView.toolTip = newValue }
    }
    var isInEditor: Bool {
        get { itemView.isInEditor }
        set { itemView.isInEditor = newValue }
    }
    override var isSelected: Bool {
        didSet { itemView.isSelected = isSelected }
    }
}

/// A tile: the thumbnail, and for images in the editor's strip a dark grey
/// border with a bookmark at the top right. Selected tiles have the accent
/// border instead (the bookmark stays).
final class LibraryItemView: NSView {
    static let size = NSSize(width: 184, height: 140)

    /// Dark grey, a lighter one in dark mode.
    private static let inEditorColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.7, alpha: 1) : NSColor(white: 0.35, alpha: 1)
    }

    let imageView = NSImageView()
    private let bookmark = NSImageView()

    var isSelected = false { didSet { needsDisplay = true } }
    var isInEditor = false {
        didSet { bookmark.isHidden = !isInEditor; needsDisplay = true }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        // The tile's size wins over the image's own (a tall image mustn't push
        // anything out).
        imageView.setContentCompressionResistancePriority(.fittingSizeCompression, for: .vertical)
        imageView.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)

        bookmark.image = NSImage(systemSymbolName: "bookmark.fill", accessibilityDescription: "In the editor")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        bookmark.contentTintColor = Self.inEditorColor
        bookmark.toolTip = "In the editor"
        bookmark.isHidden = true
        bookmark.translatesAutoresizingMaskIntoConstraints = false

        addSubview(imageView); addSubview(bookmark)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            bookmark.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            bookmark.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        path.lineWidth = 2
        if isSelected {
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            path.stroke()
        } else {
            NSColor.quaternaryLabelColor.withAlphaComponent(0.12).setFill()
            path.fill()
            if isInEditor {
                Self.inEditorColor.setStroke()
                path.stroke()
            }
        }
    }
}

final class LibraryHeaderView: NSView, NSCollectionViewElement {
    static let identifier = NSUserInterfaceItemIdentifier("LibraryHeader")

    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    var title: String {
        get { titleLabel.stringValue }
        set { titleLabel.stringValue = newValue }
    }
    var count: Int = 0 {
        didSet { countLabel.stringValue = count == 1 ? "1 image" : "\(count) images" }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.95).cgColor
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        for l in [titleLabel, countLabel] { l.translatesAutoresizingMaskIntoConstraints = false; addSubview(l) }
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 8),
            countLabel.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.95).cgColor
    }
}

/// A menu item target that runs a closure.
private final class MenuAction: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run() { action() }
}
