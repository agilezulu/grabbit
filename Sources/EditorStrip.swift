/// Which images leave the editor's strip when it holds more than it should.
enum EditorStrip {

    /// Indices to take out of a strip of `count` images (newest first) so it
    /// holds at most `limit`: the oldest, from the end, but never one in
    /// `keeping` (the image being edited). Highest first, so removing them in
    /// order doesn't shift the ones still to go.
    static func overflow(count: Int, limit: Int, keeping: Set<Int> = []) -> [Int] {
        var extra = count - limit
        var drop: [Int] = []
        var i = count - 1
        while extra > 0, i >= 0 {
            if !keeping.contains(i) { drop.append(i); extra -= 1 }
            i -= 1
        }
        return drop
    }
}
