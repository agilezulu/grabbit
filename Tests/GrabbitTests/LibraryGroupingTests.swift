import Foundation
import Testing
@testable import GrabbitCore

/// The Library window's day sections.
@Suite("Library window")
struct LibraryGroupingTests {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func entry(_ name: String, _ at: Date) -> LibraryEntry {
        LibraryEntry(id: UUID(), libraryURL: URL(fileURLWithPath: "/lib/\(name).png"), capturedAt: at,
                     thumbnailImage: nil)
    }

    @Test func imagesAreGroupedByDayNewestFirst() {
        let entries = [entry("a", date(6, 9)), entry("b", date(7, 23, 59)), entry("c", date(7, 0, 1)),
                       entry("d", date(1, 12))]
        let days = LibraryGrouping.byDay(entries, calendar: calendar)
        #expect(days.map(\.start) == [date(7, 0), date(6, 0), date(1, 0)])
        #expect(days.map { $0.entries.map(\.libraryURL.lastPathComponent) }
                == [["b.png", "c.png"], ["a.png"], ["d.png"]])
    }

    @Test func dayTitles() {
        let now = date(7, 15)
        let uk = Locale(identifier: "en_GB")
        #expect(LibraryGrouping.title(for: date(7, 0), now: now, calendar: calendar, locale: uk) == "Today")
        #expect(LibraryGrouping.title(for: date(6, 0), now: now, calendar: calendar, locale: uk) == "Yesterday")
        #expect(LibraryGrouping.title(for: date(1, 0), now: now, calendar: calendar, locale: uk)
                == "Tuesday, 1 December 2026")
    }
}
