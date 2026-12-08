import AppKit
import Testing
@testable import GrabbitCore

/// Library thumbnails kept on disk: used while they're newer than the image
/// and its sidecar, made again once either is saved.
@Suite("Thumbnail cache")
struct ThumbnailCacheTests {

    /// A library folder with one image (and optionally its sidecar), and a
    /// cache in a folder of its own.
    private struct Setup {
        let library = makeTempDirectory()
        let cache = ThumbnailCache(directory: makeTempDirectory().appendingPathComponent("Thumbnails"))
        var image: URL { library.appendingPathComponent("shot.png") }
        var sidecar: URL { library.appendingPathComponent("shot.grabbit") }

        init(sidecar withSidecar: Bool = false) throws {
            #expect(LibraryManager.shared.overwriteImage(solidImage(width: 40, height: 20), at: image))
            if withSidecar { try Data("{}".utf8).write(to: sidecar) }
        }

        func touch(_ url: URL, _ date: Date) throws {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
    }

    private let thumb = solidImage(width: 30, height: 15, RGBA(200, 0, 0))

    @Test func aStoredThumbnailComesBack() throws {
        let s = try Setup(sidecar: true)
        #expect(s.cache.thumbnail(for: s.image) == nil, "nothing cached yet")
        s.cache.store(thumb, for: s.image, madeAt: Date())
        #expect(s.cache.thumbnail(for: s.image)?.size == NSSize(width: 30, height: 15))
    }

    @Test func savingTheAnnotationsOrTheImageMakesItStale() throws {
        let s = try Setup(sidecar: true)
        s.cache.store(thumb, for: s.image, madeAt: Date())
        try s.touch(s.sidecar, Date(timeIntervalSinceNow: 60))
        #expect(s.cache.thumbnail(for: s.image) == nil, "annotations saved since")

        s.cache.store(thumb, for: s.image, madeAt: Date(timeIntervalSinceNow: 120))
        try s.touch(s.cache.fileURL(for: s.image), Date(timeIntervalSinceNow: 120))
        #expect(s.cache.thumbnail(for: s.image) != nil)
        try s.touch(s.image, Date(timeIntervalSinceNow: 180))
        #expect(s.cache.thumbnail(for: s.image) == nil, "image saved since (a crop, a cut)")
    }

    @Test func aThumbnailMadeBeforeTheLastSaveIsntKept() throws {
        // Made, then the user edited and the sidecar was saved, then the old
        // thumbnail got to the disk: it would show the image as it was.
        let s = try Setup(sidecar: true)
        s.cache.store(thumb, for: s.image, madeAt: Date(timeIntervalSinceNow: -60))
        #expect(s.cache.thumbnail(for: s.image) == nil)
        #expect(!FileManager.default.fileExists(atPath: s.cache.fileURL(for: s.image).path))
    }

    @Test func removeAndPrune() throws {
        let s = try Setup()
        let other = s.library.appendingPathComponent("other.png")
        #expect(LibraryManager.shared.overwriteImage(solidImage(width: 8, height: 8), at: other))
        s.cache.store(thumb, for: s.image, madeAt: Date())
        s.cache.store(thumb, for: other, madeAt: Date())

        s.cache.remove(for: s.image)
        #expect(s.cache.thumbnail(for: s.image) == nil)

        s.cache.store(thumb, for: s.image, madeAt: Date())
        s.cache.prune(keeping: [other])
        #expect(s.cache.thumbnail(for: s.image) == nil, "no longer in the library")
        #expect(s.cache.thumbnail(for: other) != nil)
    }

    @Test func imagesWithTheSameNameInTwoLibrariesDontShare() {
        let cache = ThumbnailCache(directory: makeTempDirectory())
        let a = URL(fileURLWithPath: "/one/shot.png"), b = URL(fileURLWithPath: "/two/shot.png")
        #expect(cache.fileURL(for: a) != cache.fileURL(for: b))
    }
}
