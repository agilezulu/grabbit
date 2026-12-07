import CoreGraphics
import Testing
@testable import GrabbitCore

/// Fitting an image in the editor when it's selected.
@Suite("Zoom to fit")
struct ZoomFitTests {

    private let range: ClosedRange<CGFloat> = 0.1...8

    @Test func aBigImageFitsWithAMarginAllRound() throws {
        let view = CGSize(width: 1000, height: 800)
        let m = ZoomFit.margin(for: view)
        #expect(m == 48)
        let mag = try #require(ZoomFit.magnification(image: CGSize(width: 3000, height: 1000), in: view, range: range))
        #expect(abs(mag - (1000 - 2 * m) / 3000) < 1e-9, "the width fits, with the margin each side")
        #expect(1000 * mag <= 800 - 2 * m)
    }

    @Test func theMarginGrowsWithTheWindow() {
        #expect(ZoomFit.margin(for: CGSize(width: 2400, height: 1500)) == 90)
    }

    @Test func aSmallImageIsShownAtFullSize() {
        #expect(ZoomFit.magnification(image: CGSize(width: 200, height: 100),
                                      in: CGSize(width: 1000, height: 800), range: range) == 1)
    }

    @Test func aHugeImageStopsAtTheSmallestZoom() {
        #expect(ZoomFit.magnification(image: CGSize(width: 1600, height: 30_000),
                                      in: CGSize(width: 1000, height: 800), range: range) == 0.1)
    }

    @Test func noRoomNoZoom() {
        #expect(ZoomFit.magnification(image: CGSize(width: 100, height: 100),
                                      in: CGSize(width: 80, height: 80), range: range) == nil)
    }
}
