import Foundation
import Testing
@testable import GrabbitCore

/// The editor's strip holds the latest images only.
@Suite("Editor strip", .serialized)
struct EditorStripTests {

    @Test func theOldestLeaveFromTheEnd() {
        #expect(EditorStrip.overflow(count: 30, limit: 30) == [])
        #expect(EditorStrip.overflow(count: 31, limit: 30) == [30])
        #expect(EditorStrip.overflow(count: 33, limit: 30) == [32, 31, 30], "highest first")
    }

    @Test func theImageBeingEditedStays() {
        // Editing the oldest image when a capture comes in: the next oldest goes.
        #expect(EditorStrip.overflow(count: 31, limit: 30, keeping: [30]) == [29])
        #expect(EditorStrip.overflow(count: 12, limit: 5, keeping: [9]) == [11, 10, 8, 7, 6, 5, 4])
    }

    @Test func theSettingHasADefaultAndLimits() {
        let lib = LibraryManager.shared
        let saved = UserDefaults.standard.object(forKey: Prefs.editorStripCount)
        defer { UserDefaults.standard.set(saved, forKey: Prefs.editorStripCount) }

        UserDefaults.standard.removeObject(forKey: Prefs.editorStripCount)
        #expect(lib.editorStripCount == 30)
        lib.editorStripCount = 1
        #expect(lib.editorStripCount == 5)
        lib.editorStripCount = 5000
        #expect(lib.editorStripCount == 200)
        lib.editorStripCount = 50
        #expect(lib.editorStripCount == 50)
    }
}
