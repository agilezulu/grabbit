import AppKit
import Testing
@testable import GrabbitCore

/// Drawing a balloon by dragging out from what it points at, and moving its
/// body while the tails stay put.
@MainActor
@Suite("Balloons")
struct BalloonTests {

    private let size = CGSize(width: 140, height: 64)

    @Test func aShortDragIsAClick() {
        #expect(BalloonGeometry.dragOutBody(tip: .zero, cursor: CGPoint(x: 5, y: 5), size: size) == nil)
    }

    @Test func theBodyGoesWhereTheDragEnds() throws {
        let body = try #require(BalloonGeometry.dragOutBody(tip: .zero, cursor: CGPoint(x: 300, y: 40), size: size))
        #expect(body.midX == 300 && body.midY == 40)
        #expect(body.size == size)
    }

    @Test(arguments: [CGPoint(x: 30, y: 0), CGPoint(x: 0, y: -20), CGPoint(x: -25, y: 25)])
    func aShortDragStillLeavesATail(cursor: CGPoint) throws {
        // Centred on the pointer, the body would cover the tip: it's pushed
        // along the drag until the tip is clear of it.
        let body = try #require(BalloonGeometry.dragOutBody(tip: .zero, cursor: cursor, size: size))
        #expect(!body.insetBy(dx: -15, dy: -15).contains(CGPoint.zero))
        // Still in the direction of the drag.
        #expect((body.midX - 0) * cursor.x >= 0 && (body.midY - 0) * cursor.y >= 0)
    }

    @Test func movingTheBodyLeavesTheTailsWhereTheyPoint() {
        let doc = makeDocument()
        let tails = [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.2)]
        let b = Balloon(rect: CGRect(x: 0.4, y: 0.5, width: 0.3, height: 0.2), shapeType: .roundedRectangle,
                        tails: tails, text: "Hi", fontName: "Helvetica", fontSize: 20,
                        textColor: .black, borderWeight: 2, borderColor: .black, fillColor: .white,
                        opacity: 1)
        action(doc) { doc.addBalloon(b) }
        action(doc) {
            doc.updateBalloon(id: b.id, rect: CGRect(x: 0.1, y: 0.6, width: 0.3, height: 0.2),
                              actionName: "Move Balloon")
        }
        #expect(doc.balloons[0].rect.origin == CGPoint(x: 0.1, y: 0.6))
        #expect(doc.balloons[0].tails == tails)

        doc.undoManager?.undo()
        #expect(doc.balloons[0].rect.origin == CGPoint(x: 0.4, y: 0.5))
    }

    // MARK: Growing with the text

    private func balloon(_ shape: ShapeType = .roundedRectangle, rotation: CGFloat = 0) -> Balloon {
        Balloon(rect: .zero, shapeType: shape, tails: [], text: "", fontName: "Helvetica", fontSize: 24,
                textColor: .black, borderWeight: 2, borderColor: .red, fillColor: .white, opacity: 1,
                rotation: rotation)
    }
    private let body = CGRect(x: 100, y: 300, width: 220, height: 100)
    private let fourLines = "[] 1 Platinum\n[] 17 Gold\n[] 12 Silver\n[] 18 Bronze"

    @Test(arguments: [ShapeType.rectangle, .roundedRectangle, .circle])
    func theBodyGrowsToHoldEveryLine(shape: ShapeType) {
        let b = balloon(shape)
        let grown = BalloonGeometry.fittedBody(body, for: b, text: fourLines, scale: 1)
        #expect(grown.height > body.height)
        let font = BalloonGeometry.font(for: b, scale: 1)
        let area = BalloonGeometry.textArea(body: grown, shapeType: shape, borderWeight: 2, fontSize: 24)
        #expect(BalloonGeometry.textDrawRect(fourLines, font: font, in: area).height <= area.height)
    }

    @Test func itGrowsDownwardsKeepingItsTopAndWidth() {
        let grown = BalloonGeometry.fittedBody(body, for: balloon(), text: fourLines, scale: 1)
        #expect(grown.maxY == body.maxY, "lines already typed stay where they are")
        #expect(grown.minX == body.minX && grown.width == body.width, "the text wraps, the width stays")
    }

    @Test func aBalloonWithRoomToSpareKeepsItsSize() {
        #expect(BalloonGeometry.fittedBody(body, for: balloon(), text: "Hi", scale: 1) == body)
        #expect(BalloonGeometry.fittedBody(body, for: balloon(), text: "", scale: 1) == body)
    }

    @Test func pressingReturnMakesRoomForTheNextLine() {
        let b = balloon()
        let typed = BalloonGeometry.fittedBody(body, for: b, text: fourLines, scale: 1)
        let next = BalloonGeometry.fittedBody(body, for: b, text: fourLines + "\n", scale: 1)
        #expect(next.height > typed.height, "the caret's empty line counts")
    }

    @Test func aTurnedBalloonKeepsItsTopEdgeWhereItWas() {
        let turn: CGFloat = .pi / 6
        let grown = BalloonGeometry.fittedBody(body, for: balloon(rotation: turn), text: fourLines, scale: 1)
        func topMiddle(_ r: CGRect) -> CGPoint {
            Rotation.rotate(CGPoint(x: r.midX, y: r.maxY), by: turn, about: CGPoint(x: r.midX, y: r.midY))
        }
        #expect(grown.height > body.height)
        #expect(abs(topMiddle(grown).x - topMiddle(body).x) < 0.001)
        #expect(abs(topMiddle(grown).y - topMiddle(body).y) < 0.001)
    }

    // MARK: Never smaller than its text

    private func textHolder() -> Balloon { var b = balloon(); b.text = fourLines; return b }

    @Test func draggingTheBottomUpStopsAtTheLastLine() {
        let b = textHolder()
        let need = BalloonGeometry.minimumHeight(width: 220, for: b, text: fourLines, scale: 1)
        let dragged = AnnotationOverlay.resized(CGRect(x: 100, y: 300, width: 220, height: 200),
                                                handle: .bottom, to: CGPoint(x: 0, y: 480), square: false)
        let held = BalloonGeometry.holdingText(dragged, for: b, keepingTop: true, scale: 1)
        #expect(held.maxY == 500, "the top stays")
        #expect(held.height == need)
    }

    @Test func draggingTheTopDownStopsAtTheLastLine() {
        let b = textHolder()
        let need = BalloonGeometry.minimumHeight(width: 220, for: b, text: fourLines, scale: 1)
        let dragged = AnnotationOverlay.resized(CGRect(x: 100, y: 300, width: 220, height: 200),
                                                handle: .top, to: CGPoint(x: 0, y: 310), square: false)
        let held = BalloonGeometry.holdingText(dragged, for: b, keepingTop: false, scale: 1)
        #expect(held.minY == 300, "the bottom stays")
        #expect(held.height == need)
    }

    @Test func draggingPastTheOppositeEdgeStillLeavesRoomForTheText() {
        let b = textHolder()
        let dragged = AnnotationOverlay.resized(CGRect(x: 100, y: 300, width: 220, height: 200),
                                                handle: .bottom, to: CGPoint(x: 0, y: 900), square: false)
        let held = BalloonGeometry.holdingText(dragged, for: b, keepingTop: true, scale: 1).standardized
        #expect(held.maxY == 500)
        #expect(held.height == BalloonGeometry.minimumHeight(width: 220, for: b, text: fourLines, scale: 1))
    }

    @Test func narrowingItMakesItTallerForTheExtraLines() {
        let b = textHolder()
        let start = CGRect(x: 100, y: 300, width: 300, height: 200)
        let dragged = AnnotationOverlay.resized(start, handle: .right, to: CGPoint(x: 180, y: 0), square: false)
        let held = BalloonGeometry.holdingText(dragged, for: b, keepingTop: true, scale: 1)
        #expect(held.width == 80)
        #expect(held.height > start.height, "the text wraps to more lines")
        #expect(held.maxY == start.maxY)
    }

    @Test func aResizeWithRoomToSpareIsLeftAlone() {
        let dragged = CGRect(x: 100, y: 250, width: 400, height: 250)
        #expect(BalloonGeometry.holdingText(dragged, for: textHolder(), keepingTop: true, scale: 1) == dragged)
    }

    @Test func aBiggerFontGrowsTheBalloonInOneUndoStep() throws {
        let doc = makeDocument()
        var b = textHolder(); b.rect = CGRect(x: 0.1, y: 0.4, width: 0.3, height: 0.25)
        action(doc) { doc.addBalloon(b) }
        let overlay = AnnotationOverlay()
        overlay.imageDisplayRectProvider = { CGRect(x: 0, y: 0, width: 1000, height: 800) }
        overlay.document = doc
        overlay.activeTool = .balloon
        overlay.pick(b.id)

        action(doc) { overlay.updateSelectedBalloon(fontSize: 48) }
        let grown = try #require(doc.balloons.first)
        #expect(grown.rect.height > b.rect.height)
        #expect(abs(grown.rect.maxY - b.rect.maxY) < 1e-9, "it grows downwards")

        doc.undoManager?.undo()
        #expect(doc.balloons.first?.rect == b.rect)
        #expect(doc.balloons.first?.fontSize == 24)
    }

    // MARK: Alignment

    @Test func alignmentSetsTheParagraphStyle() {
        let font = NSFont.systemFont(ofSize: 12)
        for a in BalloonTextAlignment.allCases {
            let para = BalloonGeometry.textAttributes(font: font, color: .black, alignment: a)[.paragraphStyle]
            #expect((para as? NSParagraphStyle)?.alignment == a.nsAlignment)
        }
    }

    @Test func changingTheAlignmentCanBeUndone() {
        let doc = makeDocument()
        var b = balloon(); b.rect = CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2)
        action(doc) { doc.addBalloon(b) }
        #expect(doc.balloons[0].alignment == .center)
        action(doc) { doc.updateBalloon(id: b.id, alignment: .left) }
        #expect(doc.balloons[0].alignment == .left)
        doc.undoManager?.undo()
        #expect(doc.balloons[0].alignment == .center)
    }
}
