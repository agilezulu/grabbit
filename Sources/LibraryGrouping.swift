import Foundation

/// The Library window's sections: one per day, newest first.
enum LibraryGrouping {

    struct Day {
        let start: Date             // the day's first moment
        let entries: [LibraryEntry] // newest first
    }

    /// `entries` (newest first) grouped by the day they were captured.
    static func byDay(_ entries: [LibraryEntry], calendar: Calendar = .current) -> [Day] {
        var days: [Day] = []
        for entry in entries.sorted(by: { $0.capturedAt > $1.capturedAt }) {
            let start = calendar.startOfDay(for: entry.capturedAt)
            if let last = days.last, last.start == start {
                days[days.count - 1] = Day(start: start, entries: last.entries + [entry])
            } else {
                days.append(Day(start: start, entries: [entry]))
            }
        }
        return days
    }

    /// "Today", "Yesterday", or the date in full, as the locale writes it ("Tuesday, 1 December 2026").
    static func title(for day: Date, now: Date = Date(), calendar: Calendar = .current,
                      locale: Locale = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: y) {
            return "Yesterday"
        }
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = locale
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("EEEEdMMMMyyyy")
        return f.string(from: day)
    }
}
