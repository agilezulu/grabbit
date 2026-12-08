import CoreGraphics
import Foundation

/// Joins frames of a scrolling area, taken while the user scrolls down, into
/// one tall image.
///
/// Each new frame is compared with the last one it accepted. First, which
/// columns changed at all: a sidebar or panel beside the scrolling part stays
/// put, and is left out of the matching. Then, over the columns that did
/// change, rows that stay put (a toolbar, a cookie bar) are the fixed header
/// and footer, and the rest has moved up by some number of pixels: the offset
/// where the rows differ least. Only what scrolled into view is added, so the
/// header appears once at the top and the footer once at the bottom; columns
/// that never moved show what the first frame showed, and their background
/// below it.
///
/// Rows are compared with a little tolerance: browsers draw a page again as
/// it scrolls, and the same line comes back a few levels lighter or darker
/// here and there (anti-aliasing, gradients), so exact matching finds nothing.
/// Each row is summed in blocks across its width, which evens that out; the
/// offset with the smallest difference wins, so a near miss one row off loses
/// to the right one.
///
/// Frames that don't fit (unchanged, scrolled back up, or moved so far that
/// nothing overlaps) are skipped; the next frame is compared with the last
/// good one again, so scrolling back down to where it was picks up again.
final class ScrollStitcher {

    enum Step: Equatable {
        case first              // the first frame
        case added(rows: Int)   // scrolled down; this many new rows
        case unchanged          // nothing moved
        case backwards          // scrolled up: ignored until it's back
        case noMatch            // too far, too fast, or something changed
        case full               // the image has reached `maxHeight`
    }

    let maxHeight: Int
    /// Columns at the right edge left out of the matching (where an overlay
    /// scroll bar appears while scrolling).
    let ignoreRight: Int
    /// The fewest overlapping rows a match needs.
    let minOverlap: Int

    private(set) var width = 0
    private(set) var frameHeight = 0
    private var colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Frames are RGBA, top row first.
    private var first: [UInt8] = []
    /// The last accepted frame and where its top row is in the result.
    private var ref: [UInt8]?
    private var refTop = 0
    /// The result so far: rows 0..<rows. The rest of the last frame (from
    /// `rows - refTop` down) is added by `result()`.
    private var out: [UInt8] = []
    private var rows = 0
    private var lastStep = 0
    /// For each column, in how many added frames it didn't move with the page
    /// (stayed put, or drifted by some other amount), and in how many it did.
    /// A sidebar mostly doesn't (one that's sticky moves with it a little
    /// first); columns that show the same either way (blank space) don't count.
    private var apartFromPage: [Int] = []
    private var movedWithPage: [Int] = []
    /// The fixed band at the bottom when the last frame was added.
    private var footer = 0

    init(maxHeight: Int = 30_000, ignoreRight: Int = 0, minOverlap: Int = 8) {
        self.maxHeight = maxHeight
        self.ignoreRight = ignoreRight
        self.minOverlap = minOverlap
    }

    /// How tall the image would be if it ended now.
    var height: Int { ref == nil ? 0 : max(rows, refTop + frameHeight) }

    private var matchWidth: Int { max(1, width - ignoreRight) }

    // MARK: Adding frames

    @discardableResult
    func add(_ image: CGImage) -> Step {
        if ref == nil {
            width = image.width; frameHeight = image.height
            if let cs = image.colorSpace, cs.model == .rgb { colorSpace = cs }
        }
        guard image.width == width, image.height == frameHeight,
              let frame = render(image) else { return .noMatch }
        guard let ref else {
            self.ref = frame; first = frame; refTop = 0
            return .first
        }
        let h = frameHeight

        // Only the columns that changed tell where the page went.
        let moving = movingColumns(ref, frame)
        let columns = moving.indices.filter { moving[$0] }
        if columns.isEmpty { return .unchanged }
        let a = Signature(ref, width: width, height: h, columns: columns)
        let b = Signature(frame, width: width, height: h, columns: columns)

        // Fixed bands: rows that are the same, in the same place, in both.
        var top = 0
        while top < h, a.same(top, b, top) { top += 1 }
        if top == h { return .unchanged }
        var bottom = 0
        while bottom < h - top, a.same(h - 1 - bottom, b, h - 1 - bottom) { bottom += 1 }
        let zone = top..<(h - bottom)

        let guesses = roughOffsets(from: a, to: b, in: zone)
        var found = bestOffset(from: a, to: b, in: zone, among: guesses.prefix(6))
        if found == nil {
            // Parts moving by different amounts (a sidebar drifting a little
            // while the page scrolls more): keep the columns that moved by a
            // likely distance, and try again with those alone. Guesses come
            // from all of them and from each quarter of them on its own (one
            // that's all page guesses well), and need a good overlap: over a
            // few rows, any columns can seem to have moved together.
            let quarters = (0..<4).map { q in Array(columns[(q * columns.count / 4)..<((q + 1) * columns.count / 4)]) }
            var tried = Set<Int>()
            outer: for part in [columns] + quarters where !part.isEmpty {
                let guessesHere = part == columns ? guesses : roughOffsets(
                    from: Signature(ref, width: width, height: h, columns: part),
                    to: Signature(frame, width: width, height: h, columns: part), in: zone)
                for guess in guessesHere.lazy.filter({ zone.count - abs($0) >= zone.count / 4 }).prefix(3)
                where tried.insert(guess).inserted {
                    let page = columnsMoved(by: guess, from: ref, to: frame, in: zone, among: columns)
                    guard page.count * 3 >= columns.count else { continue }
                    found = bestOffset(from: Signature(ref, width: width, height: h, columns: page),
                                       to: Signature(frame, width: width, height: h, columns: page),
                                       in: zone, among: [guess])
                    if found != nil { break outer }
                }
            }
        }
        guard let d = found else { return .noMatch }
        if d < 0 { return .backwards }
        if refTop + d + h > maxHeight { return .full }

        // What the last frame showed that's now behind the new one's header
        // (on the first match: the header itself and what's below it)...
        let before = height
        let newTop = refTop + d
        append(ref, from: rows - refTop, to: min(d + top, h - bottom))
        // ...then what scrolled into view.
        append(frame, from: max(top, rows - newTop), to: h - bottom)

        countStillColumns(ref, frame, offset: d, rows: (zone.lowerBound + 0)..<(zone.upperBound - d))
        footer = bottom
        self.ref = frame; refTop = newTop; lastStep = d
        return .added(rows: height - before)
    }

    /// Which columns differ between `a` and `b` (in more than one pixel, by
    /// more than a redraw would make them).
    private func movingColumns(_ a: [UInt8], _ b: [UInt8]) -> [Bool] {
        var changed = [Int](repeating: 0, count: width)
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                for y in 0..<frameHeight {
                    let row = y * width * 4
                    for x in 0..<matchWidth {
                        let p = row + x * 4
                        let diff = abs(Int(pa[p]) - Int(pb[p])) + abs(Int(pa[p + 1]) - Int(pb[p + 1]))
                                 + abs(Int(pa[p + 2]) - Int(pb[p + 2]))
                        if diff > 48 { changed[x] += 1 }
                    }
                }
            }
        }
        return changed.map { $0 >= 2 }
    }

    /// For each column, whether over `rows` of `b` it's the same as `a`
    /// `offset` rows further down (moved with the page), or not (stayed put,
    /// or moved some other way); unless it's the same both ways (blank).
    private func countStillColumns(_ a: [UInt8], _ b: [UInt8], offset d: Int, rows: Range<Int>) {
        if apartFromPage.isEmpty {
            apartFromPage = [Int](repeating: 0, count: width)
            movedWithPage = [Int](repeating: 0, count: width)
        }
        var differsInPlace = [Int](repeating: 0, count: width)
        var differsMoved = [Int](repeating: 0, count: width)
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                func differ(_ p: Int, _ q: Int) -> Bool {
                    abs(Int(pa[p]) - Int(pb[q])) + abs(Int(pa[p + 1]) - Int(pb[q + 1]))
                        + abs(Int(pa[p + 2]) - Int(pb[q + 2])) > 48
                }
                // Every column, the scroll-bar edge too: its thumb doesn't move
                // with the page, and is cleaned up like a sidebar.
                for y in rows {
                    let rb = y * width * 4, same = rb, moved = (y + d) * width * 4
                    for x in 0..<width {
                        if differ(same + x * 4, rb + x * 4) { differsInPlace[x] += 1 }
                        if differ(moved + x * 4, rb + x * 4) { differsMoved[x] += 1 }
                    }
                }
            }
        }
        for x in 0..<width {
            let inPlace = differsInPlace[x] < 2, moved = differsMoved[x] < 2
            if !moved { apartFromPage[x] += 1 }
            if moved && !inPlace { movedWithPage[x] += 1 }
        }
    }

    /// The columns among `columns` whose pixels in `zone` moved up by `d`
    /// rows from `a` to `b` (all but a pixel or two, or one row in fifty).
    private func columnsMoved(by d: Int, from a: [UInt8], to b: [UInt8], in zone: Range<Int>,
                              among columns: [Int]) -> [Int] {
        let rows = d > 0 ? zone.lowerBound..<(zone.upperBound - d) : (zone.lowerBound - d)..<zone.upperBound
        guard !rows.isEmpty else { return [] }
        var differs = [Int](repeating: 0, count: width)
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                for y in rows {
                    let rb = y * width * 4, ra = (y + d) * width * 4
                    for x in columns {
                        let p = ra + x * 4, q = rb + x * 4
                        if abs(Int(pa[p]) - Int(pb[q])) + abs(Int(pa[p + 1]) - Int(pb[q + 1]))
                            + abs(Int(pa[p + 2]) - Int(pb[q + 2])) > 48 { differs[x] += 1 }
                    }
                }
            }
        }
        let allowed = max(2, rows.count / 50)
        return columns.filter { differs[$0] <= allowed }
    }

    /// Every offset `zone` could have moved by from `a` to `b`, roughly: how
    /// far apart the row sums are on rows with some detail (every third row).
    /// Likeliest first; `bestOffset` looks at them properly.
    private func roughOffsets(from a: Signature, to b: Signature, in zone: Range<Int>) -> [Int] {
        let reach = zone.count - minOverlap
        guard reach > 0 else { return [] }
        var rough: [(d: Int, err: Int64)] = []
        for d in -reach...reach where d != 0 {
            let rows = d > 0 ? zone.lowerBound..<(zone.upperBound - d) : (zone.lowerBound - d)..<zone.upperBound
            var err: Int64 = 0, n = 0
            for y in stride(from: rows.lowerBound, to: rows.upperBound, by: 3) where a.varied[y + d] {
                err += Int64(abs(b.sums[y] - a.sums[y + d])); n += 1
            }
            if n * 3 >= minOverlap { rough.append((d, err / Int64(n))) }
        }
        return rough.sorted { $0.err < $1.err }.map(\.d)
    }

    /// Which of `guesses` (or one row either side) `zone` moved up by from `a`
    /// to `b` (negative: down), or nil when none fits. Nearly every row of the
    /// overlap must be the same, within the tolerance (a row or two may differ:
    /// one lit up under the pointer, say), with enough detailed rows to be
    /// sure; the one that differs least wins (on a tie, the one nearest the
    /// last step).
    private func bestOffset<C: Collection>(from a: Signature, to b: Signature, in zone: Range<Int>,
                                           among guesses: C) -> Int? where C.Element == Int {
        let reach = zone.count - minOverlap
        var candidates = Set<Int>()
        for g in guesses { candidates.formUnion([g - 1, g, g + 1]) }
        candidates.remove(0)
        var best: (d: Int, err: Int64)?
        for d in candidates where abs(d) <= reach {
            let rows = d > 0 ? zone.lowerBound..<(zone.upperBound - d) : (zone.lowerBound - d)..<zone.upperBound
            var same = 0, detailed = 0
            var err: Int64 = 0
            for y in rows {
                let dist = a.distance(y + d, b, y)
                if dist <= a.tolerance { same += 1 }
                if a.varied[y + d] { detailed += 1; err += Int64(dist) }
            }
            guard detailed >= minOverlap, same * 100 >= rows.count * 90 else { continue }
            let mean = err / Int64(detailed)
            if let b = best, mean > b.err || (mean == b.err && abs(d - lastStep) >= abs(b.d - lastStep)) { continue }
            best = (d, mean)
        }
        return best?.d
    }

    // MARK: Result

    /// The stitched image: everything added so far plus the rest of the last
    /// frame (its footer).
    func result() -> CGImage? {
        guard let ref else { return nil }
        let bpr = width * 4
        var pixels = out
        let start = max(0, rows - refTop)
        if start < frameHeight {
            pixels.append(contentsOf: ref[(start * bpr)..<(frameHeight * bpr)])
        }
        let total = pixels.count / bpr
        fillStillColumns(&pixels, height: total)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: total, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bpr, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Columns that mostly stayed put (a sidebar) were taken from different frames
    /// at different heights, so they're a jumble: they show what the first
    /// frame showed instead, and below that the colour each column has most.
    /// The footer, from the last frame, is left alone.
    private func fillStillColumns(_ pixels: inout [UInt8], height total: Int) {
        let columns = apartFromPage.indices.filter { apartFromPage[$0] > movedWithPage[$0] }
        guard !columns.isEmpty else { return }
        let h = frameHeight, bpr = width * 4
        let firstEnd = min(h - footer, total - footer)
        pixels.withUnsafeMutableBufferPointer { out in
            first.withUnsafeBufferPointer { src in
                for x in columns {
                    var counts: [UInt32: Int] = [:]
                    for y in 0..<(h - footer) {
                        let p = y * bpr + x * 4
                        let key = UInt32(src[p]) << 24 | UInt32(src[p + 1]) << 16 | UInt32(src[p + 2]) << 8 | UInt32(src[p + 3])
                        counts[key, default: 0] += 1
                    }
                    let common = counts.max { $0.value < $1.value }?.key ?? 0
                    for y in 0..<(total - footer) {
                        let p = y * bpr + x * 4
                        if y < firstEnd {
                            for c in 0..<4 { out[p + c] = src[p + c] }
                        } else {
                            out[p] = UInt8(common >> 24); out[p + 1] = UInt8(common >> 16 & 0xFF)
                            out[p + 2] = UInt8(common >> 8 & 0xFF); out[p + 3] = UInt8(common & 0xFF)
                        }
                    }
                }
            }
        }
    }

    // MARK: Pixels

    /// Adds frame rows `from..<to` to the result (nothing when `to <= from`).
    private func append(_ f: [UInt8], from: Int, to: Int) {
        let from = max(0, from), to = min(frameHeight, to)
        guard from < to else { return }
        let bpr = width * 4
        out.append(contentsOf: f[(from * bpr)..<(to * bpr)])
        rows += to - from
    }

    /// The frame's pixels (RGBA, top row first).
    private func render(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        let space = (image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? colorSpace
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ok = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? pixels : nil
    }
}

/// A frame's rows, as compared: each row's chosen columns summed (R+G+B) in
/// up to 32 blocks, the whole row's sum, and whether it has any detail.
private struct Signature {
    let blockCount: Int
    let blocks: [Int32]
    let sums: [Int32]
    let varied: [Bool]
    /// How far apart two rows' block sums may be and still count as the same
    /// row: 1.5 levels per colour value on average.
    let tolerance: Int32

    init(_ pixels: [UInt8], width: Int, height: Int, columns: [Int]) {
        let n = columns.count, k = min(32, n)
        var blocks = [Int32](repeating: 0, count: height * k)
        var sums = [Int32](repeating: 0, count: height)
        var varied = [Bool](repeating: false, count: height)
        pixels.withUnsafeBufferPointer { px in
            for y in 0..<height {
                let row = y * width * 4
                var total: Int32 = 0
                var lo = Int32.max, hi = Int32.min
                for i in 0..<k {
                    let c0 = i * n / k, c1 = (i + 1) * n / k
                    var sum: Int32 = 0
                    for c in c0..<c1 {
                        let p = row + columns[c] * 4
                        sum += Int32(px[p]) + Int32(px[p + 1]) + Int32(px[p + 2])
                    }
                    blocks[y * k + i] = sum
                    total += sum
                    // Compared per pixel, so blocks of different widths agree.
                    let perPixel = sum * 16 / Int32(max(1, c1 - c0))
                    lo = min(lo, perPixel); hi = max(hi, perPixel)
                }
                sums[y] = total
                varied[y] = hi - lo > 16 * 12   // more than 4 levels per colour value
            }
        }
        self.blockCount = k
        self.blocks = blocks
        self.sums = sums
        self.varied = varied
        self.tolerance = Int32(n * 3 * 3 / 2)
    }

    /// How different row `ya` here is from row `yb` of `b` (0: the same).
    func distance(_ ya: Int, _ b: Signature, _ yb: Int) -> Int32 {
        let k = blockCount, ra = ya * k, rb = yb * k
        var total: Int32 = 0
        for i in 0..<k { total += abs(blocks[ra + i] - b.blocks[rb + i]) }
        return total
    }

    func same(_ ya: Int, _ b: Signature, _ yb: Int) -> Bool {
        distance(ya, b, yb) <= tolerance
    }
}
