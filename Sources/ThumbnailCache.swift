import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Thumbnails of library images, kept on disk so the editor doesn't have to
/// read or render every image again each time it opens.
///
/// They live in the user's Caches folder, not beside the images: they can be
/// thrown away at any time and are made again when needed. A thumbnail counts
/// only while it's newer than both its image and the image's `.grabbit`
/// sidecar, so any save that changes either makes it stale.
///
/// Every method is safe to call from any thread (files and ImageIO only).
final class ThumbnailCache {

    static let shared = ThumbnailCache(directory: FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Grabbit/Thumbnails", isDirectory: true))

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    /// The cached thumbnail for the library image at `imageURL`, or nil when
    /// there's none or it's older than the image or its sidecar.
    func thumbnail(for imageURL: URL) -> NSImage? {
        let file = fileURL(for: imageURL)
        guard let made = modified(file),
              let image = modified(imageURL), made >= image else { return nil }
        if let sidecar = modified(Self.sidecarURL(for: imageURL)), made < sidecar { return nil }
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    /// Keeps `thumbnail` for the library image at `imageURL`. `madeAt` is when
    /// it was made from the image and annotations: if either has been saved
    /// since, it shows something older and isn't kept. Run it on the library
    /// queue (`LibraryManager.io`), after the saves it should follow.
    func store(_ thumbnail: CGImage, for imageURL: URL, madeAt: Date) {
        if let image = modified(imageURL), image > madeAt { return }
        if let sidecar = modified(Self.sidecarURL(for: imageURL)), sidecar > madeAt { return }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, thumbnail, nil)
        guard CGImageDestinationFinalize(dest) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? (data as Data).write(to: fileURL(for: imageURL), options: .atomic)
    }

    /// Forgets the thumbnail of a library image (when it's deleted).
    func remove(for imageURL: URL) {
        try? FileManager.default.removeItem(at: fileURL(for: imageURL))
    }

    /// Deletes every thumbnail except those of `imageURLs` (the images in the
    /// library now), so thumbnails of deleted or moved images don't pile up.
    func prune(keeping imageURLs: [URL]) {
        let keep = Set(imageURLs.map { fileURL(for: $0).lastPathComponent })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in files where !keep.contains(name) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    // MARK: -

    /// One file per image, named from its full path (so two libraries with
    /// the same file names don't share thumbnails).
    func fileURL(for imageURL: URL) -> URL {
        var hash: UInt64 = 0xcbf29ce484222325   // FNV-1a
        for byte in imageURL.standardizedFileURL.path.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        let name = imageURL.deletingPathExtension().lastPathComponent
        return directory.appendingPathComponent("\(name)-\(String(hash, radix: 16)).png")
    }

    /// Same rule as `LibraryManager.sidecarURL(for:)`.
    private static func sidecarURL(for imageURL: URL) -> URL {
        imageURL.deletingPathExtension().appendingPathExtension("grabbit")
    }

    private func modified(_ url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }
}
