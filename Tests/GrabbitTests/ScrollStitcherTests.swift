import CoreGraphics
import Foundation
import Testing
@testable import GrabbitCore

/// Stitching a scrolling capture from frames of a made-up page.
@Suite("Scrolling capture")
struct ScrollStitcherTests {

    private let width = 40

    /// One row of pixels (RGBA).
    private typealias Row = [UInt8]

    /// A long page: mostly rows that differ, with blank bands (like the white
    /// space between paragraphs) where many rows are the same.
    private func pageRow(_ y: Int) -> Row {
        if (y / 25) % 4 == 3 { return Row(repeating: 255, count: width * 4) }
        return makeRow { x in (y % 251, (y * 7 + x) % 256, y / 251 * 50 + 10) }
    }
    private func headerRow(_ i: Int) -> Row {
        makeRow { x in (200, i * 10 % 256, x * 3) }
    }
    private func footerRow(_ i: Int) -> Row {
        makeRow { x in (10, 220, (i * 13 + x) % 256) }
    }
    /// An opaque row whose pixel at `x` has the colour `rgb(x)` (each 0–255).
    private func makeRow(_ rgb: (Int) -> (Int, Int, Int)) -> Row {
        var row = Row()
        row.reserveCapacity(width * 4)
        for x in 0..<width {
            let (r, g, b) = rgb(x)
            row.append(UInt8(r))
            row.append(UInt8(g))
            row.append(UInt8(b))
            row.append(255)
        }
        return row
    }

    /// The frame shown when the page is scrolled down by `s` rows.
    private func frame(_ s: Int, height: Int = 120, header: Int = 0, footer: Int = 0) -> [Row] {
        (0..<header).map(headerRow)
            + (0..<(height - header - footer)).map { pageRow(s + $0) }
            + (0..<footer).map(footerRow)
    }

    /// What the stitched image should be after scrolling down to `s`.
    private func expected(_ s: Int, height: Int = 120, header: Int = 0, footer: Int = 0) -> [Row] {
        (0..<header).map(headerRow)
            + (0..<(s + height - header - footer)).map(pageRow)
            + (0..<footer).map(footerRow)
    }

    private func image(_ rows: [Row]) -> CGImage {
        let data = Data(rows.flatMap { $0 })
        return CGImage(width: width, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: data as CFData)!, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)!
    }

    private func rows(of image: CGImage) -> [Row] {
        var px = [UInt8](repeating: 0, count: image.width * image.height * 4)
        px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: image.width, height: image.height,
                                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let bpr = image.width * 4
        return (0..<image.height).map { Array(px[($0 * bpr)..<(($0 + 1) * bpr)]) }
    }

    private func stitch(_ offsets: [Int], header: Int = 0, footer: Int = 0) -> (ScrollStitcher, [ScrollStitcher.Step]) {
        let s = ScrollStitcher()
        let steps = offsets.map { s.add(image(frame($0, header: header, footer: footer))) }
        return (s, steps)
    }

    // MARK: -

    @Test func oneFrameIsJustThatFrame() throws {
        let (s, steps) = stitch([0])
        #expect(steps == [.first])
        #expect(rows(of: try #require(s.result())) == frame(0))
    }

    @Test func scrollingDownAddsWhatComesIntoView() throws {
        let (s, steps) = stitch([0, 30, 75, 140, 200])
        #expect(steps == [.first, .added(rows: 30), .added(rows: 45), .added(rows: 65), .added(rows: 60)])
        let out = try #require(s.result())
        #expect(out.height == 320)
        #expect(rows(of: out) == expected(200))
    }

    @Test func aFixedHeaderAndFooterAppearOnce() throws {
        let (s, steps) = stitch([0, 20, 55, 90, 160], header: 14, footer: 9)
        #expect(steps.allSatisfy { if case .noMatch = $0 { false } else { true } })
        #expect(rows(of: try #require(s.result())) == expected(160, header: 14, footer: 9))
    }

    @Test func standingStillAndScrollingBackAreIgnored() throws {
        let (s, steps) = stitch([0, 40, 40, 10, 60, 100], header: 10)
        #expect(steps[2] == .unchanged)
        #expect(steps[3] == .backwards)
        #expect(steps[4] == .added(rows: 20), "matched against the frame at 40, not 10")
        #expect(rows(of: try #require(s.result())) == expected(100, header: 10))
    }

    @Test func aFrameThatMovedTooFarIsSkippedUntilOneOverlapsAgain() throws {
        // 120-row frames: from 0 to 200 nothing overlaps.
        let (s, steps) = stitch([0, 200, 90, 150])
        #expect(steps[1] == .noMatch)
        #expect(steps[2] == .added(rows: 90))
        #expect(rows(of: try #require(s.result())) == expected(150))
    }

    @Test func itStopsAtTheMaximumHeight() {
        let s = ScrollStitcher(maxHeight: 200)
        s.add(image(frame(0)))
        #expect(s.add(image(frame(60))) == .added(rows: 60))
        #expect(s.add(image(frame(100))) == .full)
        #expect(s.height == 180)
    }

    @Test func aPageDrawnSlightlyDifferentlyEachTimeStillJoins() throws {
        // Browsers draw the page again as it scrolls: here and there a pixel
        // comes back a few levels off (anti-aliasing, gradients).
        func redrawn(_ rows: [Row], seed: UInt64) -> [Row] {
            var state = seed &* 0x9E3779B97F4A7C15 | 1
            return rows.map { row in
                var row = row
                for i in row.indices where i % 4 != 3 {
                    state ^= state << 13; state ^= state >> 7; state ^= state << 17
                    guard state % 4 == 0 else { continue }       // about a quarter of them
                    let change = Int(state >> 8 % 7) - 3            // -3...3
                    row[i] = UInt8(max(0, min(255, Int(row[i]) + change)))
                }
                return row
            }
        }
        let s = ScrollStitcher()
        let offsets = [0, 30, 75, 140, 140]
        let steps = offsets.enumerated().map { i, o in
            s.add(image(redrawn(frame(o, header: 12, footer: 6), seed: UInt64(i + 1))))
        }
        #expect(steps == [.first, .added(rows: 30), .added(rows: 45), .added(rows: 65), .unchanged])
        let out = try #require(s.result())
        #expect(out.height == expected(140, header: 12, footer: 6).count)
    }

    // MARK: A sidebar beside the page

    private let sidebarWidth = 12
    private let sidebarBackground: [UInt8] = [235, 235, 235, 255]

    /// A sidebar's row `y`: menu items (some detail) every 30 rows, its
    /// background colour between them.
    private func sidebarRow(_ y: Int) -> Row {
        if y % 30 >= 8 { return Array([[UInt8]](repeating: sidebarBackground, count: sidebarWidth).joined()) }
        return Array((0..<sidebarWidth).map { x in [UInt8(40 + x * 9), 60, UInt8(90 + y % 30 * 5), 255] }.joined())
    }

    /// The page scrolled down by `s` rows beside a sidebar scrolled by `side`.
    private func frameWithSidebar(_ s: Int, side: Int, height: Int = 120) -> [Row] {
        (0..<height).map { sidebarRow(side + $0) + pageRow(s + $0)[(sidebarWidth * 4)...] }
    }

    /// The page down to `s`, with the sidebar as the first frame showed it and
    /// its background below.
    private func expectedWithSidebar(_ s: Int, height: Int = 120) -> [Row] {
        (0..<(s + height)).map { y in
            (y < height ? sidebarRow(y) : Array([[UInt8]](repeating: sidebarBackground, count: sidebarWidth).joined()))
                + pageRow(y)[(sidebarWidth * 4)...]
        }
    }

    @Test func aSidebarThatStaysPutAppearsOnce() throws {
        let s = ScrollStitcher()
        let steps = [0, 30, 75, 140].map { s.add(image(frameWithSidebar($0, side: 0))) }
        #expect(steps == [.first, .added(rows: 30), .added(rows: 45), .added(rows: 65)])
        #expect(rows(of: try #require(s.result())) == expectedWithSidebar(140))
    }

    @Test func aSidebarThatDriftsWhileThePageScrollsIsLeftOut() throws {
        // The window scrolls a little and the page inside it a lot more.
        let s = ScrollStitcher()
        let steps = [0, 30, 75, 140].map { s.add(image(frameWithSidebar($0, side: $0 / 3))) }
        #expect(steps == [.first, .added(rows: 30), .added(rows: 45), .added(rows: 65)])
        #expect(rows(of: try #require(s.result())) == expectedWithSidebar(140))
    }

    @Test func theScrollBarEdgeIsLeftOutOfTheMatch() throws {
        // A "scroll bar" in the last 4 columns that moves with every frame.
        func withBar(_ rows: [Row], at y: Int) -> [Row] {
            rows.enumerated().map { i, r in
                var r = r
                let on = abs(i - y) < 10
                for x in (width - 4)..<width { r[x * 4] = on ? 90 : 240; r[x * 4 + 1] = 90; r[x * 4 + 2] = 90 }
                return r
            }
        }
        let s = ScrollStitcher(ignoreRight: 4)
        #expect(s.add(image(withBar(frame(0), at: 10))) == .first)
        #expect(s.add(image(withBar(frame(50), at: 40))) == .added(rows: 50))
        #expect(s.add(image(withBar(frame(90), at: 70))) == .added(rows: 40))
    }
}
