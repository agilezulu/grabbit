import AppKit
import Testing
@testable import GrabbitCore

/// The Library window's thumbnails: shown once they arrive, and loaded once,
/// even when the memory cache drops them straight away (as it may when
/// memory is short).
@MainActor @Suite("Library window", .serialized)
struct LibraryWindowTests {

    /// An NSCache that keeps nothing: the worst a real one can do.
    private final class ForgetfulCache: NSCache<NSURL, NSImage> {
        override func setObject(_ obj: NSImage, forKey key: NSURL) {}
    }

    private func visibleItems() -> [LibraryGridItem] {
        guard let view = LibraryWindowController.shared?.window?.contentView else { return [] }
        func find(_ v: NSView) -> NSCollectionView? {
            if let c = v as? NSCollectionView { return c }
            return v.subviews.lazy.compactMap(find).first
        }
        return find(view)?.visibleItems().compactMap { $0 as? LibraryGridItem } ?? []
    }

    @Test func thumbnailsArriveOnceEvenWhenTheMemoryCacheForgetsThem() async throws {
        _ = NSApplication.shared
        let lib = LibraryManager.shared
        let dir = makeTempDirectory()
        let saved = UserDefaults.standard.string(forKey: Prefs.libraryPath)
        lib.libraryPath = dir.path
        let urls = (0..<3).map { dir.appendingPathComponent("shot-\($0).png") }
        defer {
            LibraryWindowController.hide()
            for url in urls { ThumbnailCache.shared.remove(for: url) }
            if let saved { lib.libraryPath = saved } else { UserDefaults.standard.removeObject(forKey: Prefs.libraryPath) }
            try? FileManager.default.removeItem(at: dir)
        }
        for url in urls { #expect(lib.overwriteImage(solidImage(width: 400, height: 300, RGBA(200, 0, 0)), at: url)) }

        LibraryWindowController.show()
        let loader = try #require(LibraryWindowController.shared?.thumbnails)
        loader.memory = ForgetfulCache()

        func wait(_ seconds: Double, until done: () -> Bool = { false }) async throws {
            let end = Date(timeIntervalSinceNow: seconds)
            while Date() < end, !done() { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        try await wait(5) { visibleItems().count == 3 && visibleItems().allSatisfy { $0.thumbnail != nil } }
        #expect(visibleItems().count == 3)
        #expect(visibleItems().allSatisfy { $0.thumbnail != nil }, "every thumbnail shows")

        let loads = loader.loadsStarted
        try await wait(0.5)
        #expect(loader.loadsStarted == loads, "nothing goes on loading once they're shown")
        #expect(loads <= 2 * urls.count)
    }
}
