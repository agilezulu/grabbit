import AppKit
import Testing
@testable import GrabbitCore

/// Growing and cropping the canvas: the image gets bigger or smaller, and
/// every annotation stays on the same spot of the picture.
@MainActor
@Suite("Canvas")
struct CanvasTests {

    private func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-9 }
    private func close(_ a: CGPoint, _ b: CGPoint) -> Bool { close(a.x, b.x) && close(a.y, b.y) }
    private func close(_ a: CGRect, _ b: CGRect) -> Bool {
        close(a.origin, b.origin) && close(a.width, b.width) && close(a.height, b.height)
    }
    private func layer(_ rect: CGRect) -> ImageLayer {
        ImageLayer(rect: rect, image: solidImage(width: 40, height: 20, RGBA(0, 0, 0)))
    }
    private func base(_ doc: GrabbitDocument) throws -> CGImage {
        try #require(doc.takeSaveSnapshot()?.newBaseImage)
    }

    @Test func droppingASelectionPastTheEdgeGrowsTheCanvas() throws {
        let doc = makeDocument(width: 200, height: 100)
        action(doc) { doc.addArrow(arrow(from: CGPoint(x: 0.1, y: 0.2), to: CGPoint(x: 0.6, y: 0.7))) }
        action(doc) { doc.addImageLayer(layer(CGRect(x: 0.9, y: 0.4, width: 0.2, height: 0.2))) }

        #expect(doc.currentImage.size == CGSize(width: 220, height: 100))
        #expect(close(doc.imageLayers[0].rect, CGRect(x: 180.0 / 220, y: 0.4, width: 40.0 / 220, height: 0.2)))
        #expect(close(doc.arrows[0].start, CGPoint(x: 20.0 / 220, y: 0.2)), "the arrow stays put")

        let img = try base(doc)
        #expect(img.width == 220 && img.height == 100)
        #expect(pixel(img, x: 10, y: 10) == Quadrants.topLeft, "the image keeps its place")
        #expect(pixel(img, x: 210, y: 50).a == 0, "the new area is transparent")
    }

    @Test func movingASelectionUpAndLeftGrowsTheCanvasThatWay() throws {
        let doc = makeDocument(width: 200, height: 100)
        let l = layer(CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2))
        action(doc) { doc.addImageLayer(l) }
        #expect(doc.currentImage.size == CGSize(width: 200, height: 100), "inside: no change")

        // Past the left edge and the top.
        action(doc) { doc.updateImageLayer(id: l.id, rect: CGRect(x: -0.1, y: 0.9, width: 0.2, height: 0.2)) }
        #expect(doc.currentImage.size == CGSize(width: 220, height: 110))
        #expect(close(doc.imageLayers[0].rect, CGRect(x: 0, y: 90.0 / 110, width: 40.0 / 220, height: 20.0 / 110)))

        let img = try base(doc)
        #expect(pixel(img, x: 5, y: 5).a == 0)
        #expect(pixel(img, x: 30, y: 20) == Quadrants.topLeft, "the image moved right and down by the growth")
        #expect(pixel(img, x: 219, y: 109) == Quadrants.bottomRight)
    }

    @Test func pastingLayersPastTheEdgeGrowsTheCanvas() {
        let doc = makeDocument(width: 200, height: 100)
        var clip = AnnotationClipboard()
        clip.layers = [layer(CGRect(x: 0.8, y: 0.1, width: 0.2, height: 0.2))]
        action(doc) { doc.paste(clip, offset: CGVector(dx: 0.1, dy: 0)) }
        #expect(doc.currentImage.size == CGSize(width: 220, height: 100))
    }

    private func balloon(_ rect: CGRect, tail: CGPoint) -> Balloon {
        Balloon(rect: rect, shapeType: .roundedRectangle, tails: [tail], text: "", fontName: "Helvetica",
                fontSize: 16, textColor: .black, borderWeight: 2, borderColor: .red, fillColor: .white, opacity: 1)
    }

    @Test func aBalloonPastTheTopGrowsTheCanvas() {
        // The reported case: a balloon above the picture, its tails on it.
        let doc = makeDocument(width: 200, height: 100)
        let b = balloon(CGRect(x: 0.4, y: 0.9, width: 0.2, height: 0.3), tail: CGPoint(x: 0.3, y: 0.5))
        action(doc) { doc.addBalloon(b) }
        #expect(doc.currentImage.size == CGSize(width: 200, height: 120))
        #expect(close(doc.balloons[0].rect, CGRect(x: 0.4, y: 90.0 / 120, width: 0.2, height: 30.0 / 120)))
        #expect(close(doc.balloons[0].tails[0], CGPoint(x: 0.3, y: 50.0 / 120)), "the tail stays put")

        // Moving it further out grows it again; undo puts it back.
        action(doc) { doc.updateBalloon(id: b.id, rect: CGRect(x: -0.1, y: 0.75, width: 0.2, height: 0.25)) }
        #expect(doc.currentImage.size == CGSize(width: 220, height: 120))
        doc.undoManager?.undo()
        #expect(doc.currentImage.size == CGSize(width: 200, height: 120))
    }

    @Test func aBalloonTailPastTheEdgeGrowsTheCanvas() {
        let doc = makeDocument(width: 200, height: 100)
        action(doc) { doc.addBalloon(balloon(CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2),
                                             tail: CGPoint(x: 0.5, y: -0.1))) }
        #expect(doc.currentImage.size == CGSize(width: 200, height: 110))
    }

    @Test func shapesAndArrowsPastTheEdgeGrowTheCanvas() {
        let doc = makeDocument(width: 200, height: 100)
        let s = Shape(rect: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), shapeType: .rectangle,
                      borderWeight: 2, borderColor: .red, fillColor: .clear)
        action(doc) { doc.addShape(s) }
        #expect(doc.currentImage.size == CGSize(width: 200, height: 100), "inside: no change")
        action(doc) { doc.updateShape(id: s.id, rect: CGRect(x: 0.9, y: 0.4, width: 0.2, height: 0.2)) }
        #expect(doc.currentImage.size == CGSize(width: 220, height: 100))

        action(doc) { doc.addArrow(arrow(from: CGPoint(x: 0.5, y: 0.5), to: CGPoint(x: 0.5, y: 1.2))) }
        #expect(doc.currentImage.size == CGSize(width: 220, height: 120))
    }

    @Test func textAndStepsDontGrowTheCanvas() {
        // Their size is in points, not on the picture, so text or a step near
        // an edge mustn't grow it.
        let doc = makeDocument(width: 200, height: 100)
        action(doc) {
            doc.addTextAnnotation(TextAnnotation(position: CGPoint(x: 0.95, y: 0.95), content: "Hello",
                                                 fontName: "Helvetica", fontSize: 18, fontColor: .white,
                                                 outlineColor: .black, outlineWeight: 2))
            doc.addStepBadge(StepBadge(center: CGPoint(x: 0.99, y: 0.01), number: 1, diameter: 40,
                                       fillColor: .systemBlue, textColor: .white))
        }
        #expect(doc.currentImage.size == CGSize(width: 200, height: 100))
    }

    @Test func pastingAShapePastTheEdgeGrowsTheCanvas() {
        let doc = makeDocument(width: 200, height: 100)
        var clip = AnnotationClipboard()
        clip.shapes = [Shape(rect: CGRect(x: 0.8, y: 0.1, width: 0.2, height: 0.2), shapeType: .rectangle,
                             borderWeight: 2, borderColor: .red, fillColor: .clear)]
        action(doc) { doc.paste(clip, offset: CGVector(dx: 0.1, dy: 0)) }
        #expect(doc.currentImage.size == CGSize(width: 220, height: 100))
    }

    @Test func undoAndRedoOfAGrowingDrop() {
        let doc = makeDocument(width: 200, height: 100)
        action(doc) { doc.addImageLayer(layer(CGRect(x: 0.9, y: 0.4, width: 0.2, height: 0.2))) }

        doc.undoManager?.undo()
        #expect(doc.currentImage.size == CGSize(width: 200, height: 100))
        #expect(doc.imageLayers.isEmpty, "the drop and the growth undo together")

        doc.undoManager?.redo()
        #expect(doc.currentImage.size == CGSize(width: 220, height: 100), "grown once, not twice")
        #expect(close(doc.imageLayers[0].rect, CGRect(x: 180.0 / 220, y: 0.4, width: 40.0 / 220, height: 0.2)))
    }

    @Test func croppingKeepsAnnotationsOnThePicture() throws {
        // The crop tool used to swap the image and leave annotations where
        // they were, so they jumped to another part of the picture.
        let doc = makeDocument(width: 200, height: 100)
        action(doc) { doc.addArrow(arrow(from: CGPoint(x: 0.6, y: 0.7), to: CGPoint(x: 0.9, y: 0.9))) }
        action(doc) { doc.setCanvas(shownRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1), actionName: "Crop") }

        #expect(doc.currentImage.size == CGSize(width: 100, height: 100))
        #expect(close(doc.arrows[0].start, CGPoint(x: 0.2, y: 0.7)))
        #expect(close(doc.arrows[0].end, CGPoint(x: 0.8, y: 0.9)))
        #expect(pixel(try base(doc), x: 10, y: 10) == Quadrants.topRight)
    }

    @Test func draggingTheLeftEdgeOutAddsSpaceOnTheLeft() throws {
        let doc = makeDocument(width: 200, height: 100)
        action(doc) { doc.setCanvas(shownRect: CGRect(x: -0.25, y: 0, width: 1.25, height: 1)) }
        let img = try base(doc)
        #expect(img.width == 250 && img.height == 100)
        #expect(pixel(img, x: 10, y: 10).a == 0)
        #expect(pixel(img, x: 60, y: 10) == Quadrants.topLeft)
    }

    @Test func theBorderStaysTheSameWidth() {
        // Annotations are normalized to the image including its border.
        let doc = makeDocument(width: 200, height: 100)
        doc.borderEnabled = true; doc.borderWeight = 10     // shown: 220 × 120
        action(doc) { doc.addArrow(arrow(from: CGPoint(x: 0.5, y: 0.5), to: CGPoint(x: 0.6, y: 0.5))) }
        action(doc) { doc.setCanvas(shownRect: CGRect(x: 0, y: 0, width: 1.1, height: 1)) }

        #expect(doc.currentImage.size == CGSize(width: 222, height: 100), "the shown image grew by 22")
        // Shown x 110 is base x 100 before and after.
        #expect(close(doc.arrows[0].start, CGPoint(x: 110.0 / 242, y: 0.5)))
    }

    @Test func undoingACanvasChangeRestoresEverything() {
        let doc = makeDocument(width: 200, height: 100)
        let a = arrow()
        action(doc) { doc.addArrow(a) }
        action(doc) { doc.setCanvas(shownRect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)) }
        doc.undoManager?.undo()
        #expect(doc.currentImage.size == CGSize(width: 200, height: 100))
        #expect(doc.arrows[0].start == a.start && doc.arrows[0].end == a.end)
    }

    @Test func highDensityImagesKeepTheirPixels() throws {
        // An image whose size in points is half its pixels (a Retina file).
        let doc = GrabbitDocument(image: NSImage(cgImage: Quadrants.image(width: 400, height: 200),
                                                 size: NSSize(width: 200, height: 100)))
        doc.undoManager?.groupsByEvent = false
        action(doc) { doc.setCanvas(shownRect: CGRect(x: 0, y: 0, width: 1.1, height: 1)) }
        let cg = try #require(doc.currentImage.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(doc.currentImage.size == CGSize(width: 220, height: 100))
        #expect(cg.width == 440 && cg.height == 200)
    }
}
