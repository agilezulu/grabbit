import CoreGraphics

/// The zoom that fits a whole image in the editor, with room around it.
enum ZoomFit {

    /// The margin left on each side, in screen points: at least 48, more in a
    /// big window, so the image sits clear of the edges with room for the
    /// canvas handles.
    static func margin(for view: CGSize) -> CGFloat {
        max(48, min(view.width, view.height) * 0.06)
    }

    /// The magnification that shows all of `image` (in points at 100%) in a
    /// view of `view` points, leaving `margin(for:)` on each side. Never zooms
    /// in past 100%, and stays within `range`. Nil when there's no room.
    static func magnification(image: CGSize, in view: CGSize,
                              range: ClosedRange<CGFloat>) -> CGFloat? {
        let m = margin(for: view)
        let w = view.width - 2 * m, h = view.height - 2 * m
        guard image.width > 0, image.height > 0, w > 0, h > 0 else { return nil }
        let fit = min(1, min(w / image.width, h / image.height))
        return min(max(fit, range.lowerBound), range.upperBound)
    }
}
