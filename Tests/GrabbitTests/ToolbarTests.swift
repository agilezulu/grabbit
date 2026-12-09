import AppKit
import Testing
@testable import GrabbitCore

/// The editor's tool buttons keep their places when one is selected.
@MainActor @Suite("Toolbar")
struct ToolbarTests {

    @Test func selectingAToolDoesntWidenItsButton() {
        // "Selection" is wider than the smallest a button can be, so its
        // label turning semibold when selected used to widen it, nudging the
        // buttons after it along.
        let selection = makeToolButton("Selection", symbol: "rectangle.dashed")
        let shape = makeToolButton("Shape", symbol: "square.on.circle")
        let bar = OverflowToolbar(buttons: [selection, shape])
        let off = bar.fullWidth
        selection.state = .on
        #expect(bar.fullWidth == off)
        selection.state = .off
        shape.state = .on
        #expect(bar.fullWidth == off)
    }
}
