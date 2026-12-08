import AppKit

// MARK: - Library management extension for EditorWindowController
//
// Handles the thumbnail strip, multi-document switching, and library persistence.
// Sync-to-document helpers (rewireOverlayState, syncSidebarToDocument, etc.) live
// in EditorWindowController.swift to keep access to private ivars.

extension EditorWindowController {

    // MARK: - Bootstrap

    /// Populates the strip from existing library images. For each PNG that has a
    /// .grabbit sidecar, annotations are restored and the thumbnail reflects them.
    /// loadEntries returns newest→oldest so appending produces newest-on-left order.
    ///
    /// Only the latest `editorStripCount` images are loaded; older ones stay
    /// in the library. The thumbnails come afterwards (`fillThumbnails`), so
    /// the editor opens at once however big the library is.
    func loadExistingLibraryItems(excluding excluded: Set<URL> = []) {
        let library = LibraryManager.shared.loadEntries(excluding: excluded)
        let entries = library.prefix(LibraryManager.shared.editorStripCount)
        var annotated = Set<URL>()
        for entry in entries {
            guard let (doc, hasAnnotations) = Self.loadLibraryDocument(entry.libraryURL) else { continue }
            if hasAnnotations { annotated.insert(entry.libraryURL) }

            addEntryToStrip(document: doc, entry: entry, prepend: false)
        }
        fillThumbnails(entries.map(\.libraryURL), annotated: annotated)
        let all = library.map(\.libraryURL) + excluded   // every image's, not just the strip's
        LibraryManager.shared.io.async { ThumbnailCache.shared.prune(keeping: all) }
    }

    /// Makes the strip's thumbnails after it's shown, newest first. Most come
    /// from `ThumbnailCache`. The rest are made and cached: plain images are
    /// read small off the main thread; images with annotations are rendered on
    /// the main thread (drawing needs it), one per turn of the run loop so the
    /// editor stays usable meanwhile.
    func fillThumbnails(_ urls: [URL], annotated: Set<URL>) {
        let cache = ThumbnailCache.shared
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var needsRender = [Bool](repeating: false, count: urls.count)
            needsRender.withUnsafeMutableBufferPointer { needsRender in
                // Several at once (decoding a PNG is most of the work).
                DispatchQueue.concurrentPerform(iterations: urls.count) { i in
                    let url = urls[i]
                    var thumb = cache.thumbnail(for: url)
                    if thumb == nil, !annotated.contains(url) {
                        let madeAt = Date()
                        thumb = LibraryManager.thumbnail(at: url)
                        if let cg = thumb?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                            LibraryManager.shared.io.async { cache.store(cg, for: url, madeAt: madeAt) }
                        }
                    }
                    if let thumb {
                        DispatchQueue.main.async { self?.setThumbnail(thumb, for: url, onlyIfMissing: true) }
                    } else {
                        needsRender[i] = annotated.contains(url)
                    }
                }
            }
            let toRender = urls.indices.filter { needsRender[$0] }.map { urls[$0] }
            DispatchQueue.main.async { self?.renderThumbnails(toRender) }
        }
    }

    /// Renders the thumbnails of `urls` (images with annotations), one per
    /// turn of the run loop, and caches them.
    private func renderThumbnails(_ urls: [URL], from i: Int = 0) {
        guard i < urls.count else { return }
        let url = urls[i]
        if let idx = libraryEntries.firstIndex(where: { $0.libraryURL == url }),
           idx < libraryDocuments.count, libraryEntries[idx].thumbnailImage == nil {
            let madeAt = Date()
            let thumb = LibraryManager.shared.makeThumbnail(libraryDocuments[idx].rendered())
            setThumbnail(thumb, for: url, onlyIfMissing: true)
            if let cg = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                LibraryManager.shared.io.async { ThumbnailCache.shared.store(cg, for: url, madeAt: madeAt) }
            }
        }
        DispatchQueue.main.async { [weak self] in self?.renderThumbnails(urls, from: i + 1) }
    }

    /// Shows `thumb` for the entry at `url`, if it's still in the strip. With
    /// `onlyIfMissing`, a thumbnail made meanwhile (after an edit) is kept.
    func setThumbnail(_ thumb: NSImage, for url: URL, onlyIfMissing: Bool = false) {
        guard let i = libraryEntries.firstIndex(where: { $0.libraryURL == url }),
              i < thumbCells.count else { return }
        if onlyIfMissing, libraryEntries[i].thumbnailImage != nil { return }
        libraryEntries[i].thumbnailImage = thumb
        thumbCells[i].thumbnail = thumb
        NotificationCenter.default.post(name: .grabbitThumbnailChanged, object: url, userInfo: ["thumbnail": thumb])
    }

    /// Adds a new capture (already saved to disk) to the left of the strip and
    /// switches to it, zoomed to fit (it's a new image, so the zoom you had on
    /// the previous one means nothing here).
    func addLibraryEntry(document: GrabbitDocument,
                         libraryURL: URL?,
                         capturedAt: Date = Date()) {
        let thumb = LibraryManager.shared.makeThumbnail(document.currentImage)
        let url   = libraryURL
                 ?? LibraryManager.shared.libraryURL
                       .appendingPathComponent(UUID().uuidString + ".png")
        let entry = LibraryEntry(id: UUID(), libraryURL: url,
                                 capturedAt: capturedAt, thumbnailImage: thumb)

        // Bump the current index since we're prepending at position 0.
        if currentLibraryIndex >= 0 { currentLibraryIndex += 1 }

        addEntryToStrip(document: document, entry: entry, prepend: true)
        switchToEntry(at: 0)
        scrollThumbStripToStart()
        trimStrip()
        NotificationCenter.default.post(name: .grabbitLibraryChanged, object: nil)
    }

    /// The images in the strip now.
    var stripURLs: Set<URL> { Set(libraryEntries.map(\.libraryURL)) }

    /// Shows the library image at `url` in the editor (opening it if needed):
    /// switches to it if it's in the strip, else brings it in at the left.
    static func openLibraryImage(_ url: URL) {
        if shared == nil { showEmpty() }
        guard let editor = shared else { return }
        editor.bringIntoStrip(url)
        editor.window?.makeKeyAndOrderFront(nil)
        activateApp()
    }

    func bringIntoStrip(_ url: URL) {
        if let i = libraryEntries.firstIndex(where: { $0.libraryURL == url }) {
            switchToEntry(at: i)
            return
        }
        guard let (doc, annotated) = Self.loadLibraryDocument(url) else { return }
        let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        let entry = LibraryEntry(id: UUID(), libraryURL: url, capturedAt: date, thumbnailImage: nil)
        if currentLibraryIndex >= 0 { currentLibraryIndex += 1 }
        addEntryToStrip(document: doc, entry: entry, prepend: true)
        switchToEntry(at: 0)
        scrollThumbStripToStart()
        fillThumbnails([url], annotated: annotated ? [url] : [])
        trimStrip()
    }

    /// Images deleted elsewhere (the Library window): out of the strip too.
    func forgetLibraryImages(_ urls: [URL]) {
        let gone = Set(urls)
        removeFromStrip(libraryEntries.indices.filter { gone.contains(libraryEntries[$0].libraryURL) })
    }

    /// A library image and its annotations as a document, and whether it has
    /// any annotations.
    static func loadLibraryDocument(_ url: URL) -> (GrabbitDocument, Bool)? {
        guard let img = NSImage(contentsOf: url) else { return nil }
        let doc = GrabbitDocument(image: img)
        if let data = LibraryManager.shared.loadSidecar(for: url) { doc.applyAnnotations(data) }
        let annotated = doc.arrows.count + doc.textAnnotations.count +
            doc.shapes.count + doc.blurRegions.count + doc.highlights.count +
            doc.spotlights.count + doc.stepBadges.count + doc.balloons.count > 0
        return (doc, annotated)
    }

    /// Takes the oldest images out of the strip while it holds more than
    /// `editorStripCount` (after a capture, or when the setting goes down).
    /// They're saved first and stay in the library; the one being edited stays.
    func trimStrip() {
        let drop = EditorStrip.overflow(count: libraryDocuments.count,
                                        limit: LibraryManager.shared.editorStripCount,
                                        keeping: [currentLibraryIndex])
        guard !drop.isEmpty else { return }
        for i in drop where i < libraryDocuments.count && i < thumbCells.count {
            persistEntry(at: i, thumbnail: true)   // only writes if it has changes
            let cell = thumbCells[i]
            thumbStack.removeArrangedSubview(cell)
            cell.removeFromSuperview()
            libraryDocuments.remove(at: i)
            libraryEntries.remove(at: i)
            thumbCells.remove(at: i)
            selectedIndices = Set(selectedIndices.compactMap { $0 == i ? nil : $0 > i ? $0 - 1 : $0 })
            if i < currentLibraryIndex { currentLibraryIndex -= 1 }
        }
        refreshThumbSelectionHighlights()
    }

    // MARK: - Switching

    /// Shows the library image at `index`, zoomed to fit the window.
    func switchToEntry(at index: Int) {
        guard index >= 0, index < libraryDocuments.count else { return }

        if currentLibraryIndex >= 0, currentLibraryIndex != index {
            stashCurrentEntry()
        }

        let incoming = libraryDocuments[index]

        // Nil callbacks on the outgoing document.
        if currentLibraryIndex >= 0,
           currentLibraryIndex < libraryDocuments.count,
           libraryDocuments[currentLibraryIndex] !== incoming {
            let outgoing = libraryDocuments[currentLibraryIndex]
            outgoing.onAnnotationsChanged = nil
            outgoing.onImageChanged       = nil
            outgoing.onEdited             = nil
        }

        // Wire callbacks on the incoming document.
        incoming.onEdited = { [weak self, weak incoming] in
            if let self, let incoming { self.scheduleAutosave(incoming) }
        }
        incoming.onAnnotationsChanged = { [weak self] in
            self?.annotationOverlay.needsDisplay = true
        }
        incoming.onImageChanged = { [weak self] in
            guard let self else { return }
            self.captureView.image = self.grabbitDocument.currentImage
            self.refreshBaseImage()
            self.refreshShadow()
            self.annotationOverlay.needsDisplay = true
            if self.grabbitDocument.hasImage { self.applyActiveState() }
            self.annotationOverlay.canvasDidChange()   // e.g. grown to fit a balloon being typed in
        }

        currentLibraryIndex        = index
        grabbitDocument            = incoming
        annotationOverlay.document = incoming

        // Cleanly exit any active tool.
        if !cropOverlay.isHidden { deactivateCropToolForSwitch() }
        annotationOverlay.finalizeEditing()
        syncToolbarStateForSwitch()

        // Sync overlay draw state and sidebar controls to the new document.
        rewireOverlayState(from: incoming)
        syncSidebarToDocument(incoming)

        updateThumbSelection(selectedIndex: index)

        refreshBaseImage()
        refreshShadow()
        if incoming.hasImage { applyActiveState() } else { applyEmptyState() }

        // Each image opens fitted to the window (the zoom of the last one
        // means nothing for an image of another size).
        hasAppliedInitialZoom = false
        DispatchQueue.main.async { [weak self] in self?.applyFitZoom() }
    }

    // MARK: - Saving (automatic)
    //
    // Library images save themselves; there's no "unsaved changes" state for
    // the user to manage. An image is written a moment after the last edit
    // (`scheduleAutosave`), when you switch away from it, on ⌘S, and on close
    // or quit (`saveAllEntries`). A save writes the annotation sidecar
    // (.grabbit JSON), plus the base PNG only when the image itself changed
    // (crop, resize), through LibraryManager's serial queue so saves of the
    // same image land in order.

    /// How long editing has to pause before an autosave.
    private static let autosaveDelay: TimeInterval = 1.0

    /// Called on every edit: saves the image once editing pauses. Doesn't
    /// finish text that's still being typed; it's saved once committed.
    func scheduleAutosave(_ doc: GrabbitDocument) {
        autosaveWork?.cancel()
        let work = DispatchWorkItem { [weak self, weak doc] in
            guard let self, let doc,
                  let index = self.libraryDocuments.firstIndex(where: { $0 === doc }) else { return }
            self.persistEntry(at: index, thumbnail: true)
        }
        autosaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.autosaveDelay, execute: work)
    }

    /// Saves the current image now (switching away, ⌘S), finishing any text
    /// being typed first.
    func stashCurrentEntry() {
        guard currentLibraryIndex >= 0 else { return }
        annotationOverlay.finalizeEditing()
        autosaveWork?.cancel()
        persistEntry(at: currentLibraryIndex, thumbnail: true)
    }

    /// Saves every image with changes and waits until they're on disk.
    /// Used on close and quit.
    func saveAllEntries() {
        annotationOverlay.finalizeEditing()
        autosaveWork?.cancel()
        for i in libraryDocuments.indices { persistEntry(at: i, thumbnail: false) }
        LibraryManager.shared.io.sync {}   // drain the queue
    }

    /// Writes entry `index` if it has changes since its last save. The
    /// snapshot is taken here on the main thread; the disk work runs on the
    /// library queue. With `thumbnail`, it also refreshes the strip thumbnail.
    func persistEntry(at index: Int, thumbnail: Bool) {
        guard index >= 0, index < libraryDocuments.count, index < libraryEntries.count else { return }
        let doc = libraryDocuments[index]
        guard let snapshot = doc.takeSaveSnapshot() else { return }
        let url = libraryEntries[index].libraryURL

        // CGImage is immutable and thread-safe; NSImage is not, so extract it here.
        var renderedCG: CGImage?, renderedSize = NSSize.zero
        if thumbnail {
            let rendered = doc.rendered(displayWidth: captureView.bounds.width)
            renderedCG = rendered.cgImage(forProposedRect: nil, context: nil, hints: nil)
            renderedSize = rendered.size
        }

        LibraryManager.shared.io.async { [weak self] in
            if let base = snapshot.newBaseImage { LibraryManager.shared.overwriteImage(base, at: url) }
            LibraryManager.shared.updateSidecar(for: url, data: snapshot.annotations)
            guard let thumb = renderedCG.map({
                LibraryManager.shared.makeThumbnailCG($0, originalSize: renderedSize)
            }) else { return }
            if let cg = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                ThumbnailCache.shared.store(cg, for: url, madeAt: Date())
            }
            DispatchQueue.main.async { [weak self] in
                // Looked up again: the strip may have changed meanwhile.
                self?.setThumbnail(thumb, for: url)
            }
        }
    }

    // MARK: - Strip helpers

    func addEntryToStrip(document: GrabbitDocument, entry: LibraryEntry, prepend: Bool) {
        let footerH = thumbStripHeightConstraint?.constant ?? 110
        let cell = LibraryThumbCell(index: 0, entry: entry, footerHeight: footerH)

        // Dynamic index lookup so prepend / reordering never breaks selection.
        cell.onSelect = { [weak self, weak cell] in
            guard let self, let cell,
                  let idx = self.thumbCells.firstIndex(where: { $0 === cell }) else { return }
            self.switchToEntry(at: idx)
        }
        cell.onCmdSelect = { [weak self, weak cell] in
            guard let self, let cell,
                  let idx = self.thumbCells.firstIndex(where: { $0 === cell }) else { return }
            self.toggleSelection(at: idx)
        }
        cell.onDuplicate = { [weak self, weak cell] in
            guard let self, let cell,
                  let idx = self.thumbCells.firstIndex(where: { $0 === cell }) else { return }
            self.duplicateEntry(at: idx)
        }
        cell.onDelete = { [weak self, weak cell] in
            guard let self, let cell,
                  let idx = self.thumbCells.firstIndex(where: { $0 === cell }) else { return }
            self.deleteEntry(at: idx)
        }
        cell.onRevealInFinder = { [weak self, weak cell] in
            guard let self, let cell,
                  let idx = self.thumbCells.firstIndex(where: { $0 === cell }) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([self.libraryEntries[idx].libraryURL])
        }
        cell.onDeleteSelected = { [weak self] in
            self?.deleteSelectedEntries()
        }
        cell.multiSelectionCountIfActive = { [weak self, weak cell] in
            guard let self, let cell,
                  let idx = self.thumbCells.firstIndex(where: { $0 === cell }) else { return nil }
            guard self.selectedIndices.count > 1,
                  self.selectedIndices.contains(idx) else { return nil }
            return self.selectedIndices.count
        }

        if prepend {
            libraryDocuments.insert(document, at: 0)
            libraryEntries.insert(entry, at: 0)
            thumbCells.insert(cell, at: 0)
            thumbStack.insertArrangedSubview(cell, at: 0)
        } else {
            libraryDocuments.append(document)
            libraryEntries.append(entry)
            thumbCells.append(cell)
            thumbStack.addArrangedSubview(cell)
        }
    }

    func updateThumbSelection(selectedIndex: Int) {
        selectedIndices = [selectedIndex]
        refreshThumbSelectionHighlights()
    }

    /// Syncs each cell's `isSelected` visual to `selectedIndices`.
    func refreshThumbSelectionHighlights() {
        for (i, cell) in thumbCells.enumerated() {
            cell.isSelected = selectedIndices.contains(i)
        }
    }

    /// Cmd-click handler: toggles membership of `index` in the multi-select set.
    /// - Single → single (different): switches to the new entry.
    /// - Single → multi (size ≥ 2): shows the "N selected" message.
    /// - Multi → single: switches the editor to the remaining entry.
    /// - Empty result: no-op so the user always sees something selected.
    func toggleSelection(at index: Int) {
        guard index >= 0, index < libraryDocuments.count else { return }

        // Seed multi-select from the current single selection if needed.
        if selectedIndices.isEmpty, currentLibraryIndex >= 0 {
            selectedIndices = [currentLibraryIndex]
        }

        var next = selectedIndices
        if next.contains(index) { next.remove(index) } else { next.insert(index) }

        if next.isEmpty { return }   // never let cmd-click drop to zero

        selectedIndices = next

        if next.count == 1, let only = next.first {
            // Back to a single selection — restore full editor.
            if currentLibraryIndex != only {
                switchToEntry(at: only)
            } else {
                refreshThumbSelectionHighlights()
                if grabbitDocument.hasImage {
                    refreshBaseImage()
                    refreshShadow()
                    applyActiveState()
                }
            }
        } else {
            // Multiple selected — show the message and disable editing.
            annotationOverlay.finalizeEditing()
            applyMultiSelectState(count: next.count)
            refreshThumbSelectionHighlights()
        }
    }

    func scrollThumbStripToStart() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let first = self.thumbCells.first else { return }
            let frame = first.convert(first.bounds, to: self.thumbScroll.contentView)
            self.thumbScroll.contentView.scrollToVisible(frame)
        }
    }

    func scrollThumbStripToEnd() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let last = self.thumbCells.last else { return }
            let frame = last.convert(last.bounds, to: self.thumbScroll.contentView)
            self.thumbScroll.contentView.scrollToVisible(frame)
        }
    }

    // MARK: - Context menu actions

    func duplicateEntry(at index: Int) {
        guard index >= 0,
              index < libraryDocuments.count,
              index < libraryEntries.count else { return }

        if index == currentLibraryIndex { annotationOverlay.finalizeEditing() }

        let doc     = libraryDocuments[index]
        let docData = doc.encodeAnnotations(capturedAt: Date())

        // CGImage is immutable and thread-safe. Wrapping it in a new NSImage gives the
        // background thread its own object that doesn't share state with the displayed image.
        let src = doc.currentImage
        guard let cgImg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let baseImage = NSImage(cgImage: cgImg, size: src.size)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let newURL = LibraryManager.shared.saveCapture(baseImage) else { return }
            LibraryManager.shared.updateSidecar(for: newURL, data: docData)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let newDoc = GrabbitDocument(image: baseImage)
                newDoc.applyAnnotations(docData)
                self.addLibraryEntry(document: newDoc, libraryURL: newURL, capturedAt: Date())
            }
        }
    }

    /// Bulk delete: removes every entry in `selectedIndices` after a single
    /// confirmation. Iterates highest-index-first so each removal doesn't shift
    /// the remaining slots.
    func deleteSelectedEntries() {
        let indices = selectedIndices.sorted(by: >)
        guard indices.count > 1 else {
            if let only = indices.first { deleteEntry(at: only) }
            return
        }

        let alert = NSAlert()
        alert.messageText = "Delete \(indices.count) images?"
        alert.informativeText = "These images and their annotations will be removed from the library and deleted from disk."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let urlsToRemove = indices.compactMap { idx -> URL? in
            guard idx >= 0, idx < libraryEntries.count else { return nil }
            return libraryEntries[idx].libraryURL
        }
        LibraryManager.shared.deleteImages(urlsToRemove)
        removeFromStrip(indices)
    }

    /// Takes the entries at `indices` out of the strip (not off the disk),
    /// switching to a neighbour if the one being edited goes.
    func removeFromStrip(_ indices: [Int]) {
        let indices = Set(indices).filter { $0 >= 0 && $0 < thumbCells.count && $0 < libraryDocuments.count }
            .sorted(by: >)
        guard let pivot = indices.last else { return }   // the smallest, to pick a neighbour
        let activeWasRemoved = indices.contains(currentLibraryIndex)

        for idx in indices {
            let cell = thumbCells[idx]
            thumbStack.removeArrangedSubview(cell)
            cell.removeFromSuperview()
            libraryDocuments.remove(at: idx)
            libraryEntries.remove(at: idx)
            thumbCells.remove(at: idx)
        }
        selectedIndices = Set(selectedIndices.compactMap { i in
            indices.contains(i) ? nil : i - indices.filter { $0 < i }.count
        })

        if libraryDocuments.isEmpty {
            currentLibraryIndex = -1
            selectedIndices.removeAll()
            applyEmptyState()
            return
        }

        if activeWasRemoved {
            currentLibraryIndex = -1
            switchToEntry(at: min(pivot, libraryDocuments.count - 1))
        } else {
            // Active entry survived — shift its index down by the number of
            // removed slots that preceded it.
            currentLibraryIndex -= indices.filter { $0 < currentLibraryIndex }.count
            updateThumbSelection(selectedIndex: currentLibraryIndex)
            refreshThumbSelectionHighlights()
            if grabbitDocument.hasImage {
                refreshBaseImage()
                refreshShadow()
                applyActiveState()
            }
        }
    }

    func deleteEntry(at index: Int) {
        guard index >= 0,
              index < libraryDocuments.count,
              index < libraryEntries.count,
              index < thumbCells.count else { return }

        let alert = NSAlert()
        alert.messageText = "Delete this image?"
        alert.informativeText = "The image and its annotations will be removed from the library and deleted from disk."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let entry = libraryEntries[index]
        let cell  = thumbCells[index]

        LibraryManager.shared.deleteImages([entry.libraryURL])

        thumbStack.removeArrangedSubview(cell)
        cell.removeFromSuperview()

        libraryDocuments.remove(at: index)
        libraryEntries.remove(at: index)
        thumbCells.remove(at: index)

        // Remap multi-select indices around the removed slot.
        selectedIndices = Set(selectedIndices.compactMap { i in
            if i == index { return nil }
            return i > index ? i - 1 : i
        })

        if libraryDocuments.isEmpty {
            currentLibraryIndex = -1
            selectedIndices.removeAll()
            applyEmptyState()
        } else if index == currentLibraryIndex {
            // Deleted the active entry; switch to the nearest remaining one.
            currentLibraryIndex = -1
            switchToEntry(at: min(index, libraryDocuments.count - 1))
        } else if index < currentLibraryIndex {
            currentLibraryIndex -= 1
            refreshThumbSelectionHighlights()
        } else {
            refreshThumbSelectionHighlights()
        }
    }
}
