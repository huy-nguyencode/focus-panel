import Foundation

@main struct CalendarChecks {
    static func main() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func event(_ id: String, _ start: Double, _ end: Double, allDay: Bool = false) -> CalendarItem {
            CalendarItem(id: id, title: id, start: now.addingTimeInterval(start), end: now.addingTimeInterval(end),
                         allDay: allDay, red: 1, green: 0.3, blue: 0.3)
        }
        let items = [event("ongoing", -1800, 1800), event("overlap", 0, 3600),
                     event("later", 7200, 14400), event("past", -3600, 0),
                     event("outside", 10800, 14400), event("all-day", -3600, 86400, allDay: true)]
        let layout = CalendarTimeline.placements(items, start: now, height: 204)
        precondition(Set(layout.map(\.id)) == ["ongoing", "overlap", "later"], "Only timed events intersecting the next three hours belong on the grid")
        let first = layout.first { $0.id == "ongoing" }!
        let overlap = layout.first { $0.id == "overlap" }!
        precondition(first.top == 0 && first.columns == 2 && overlap.columns == 2 && first.column != overlap.column,
                     "Ongoing and overlapping events need separate lanes")
        let later = layout.first { $0.id == "later" }!
        precondition(later.columns == 1 && abs(later.top + later.height - 204) < 0.001, "Long events clip to the end of the window")
        let tiny = CalendarTimeline.placements([event("a", 10700, 10710), event("b", 10720, 10730)], start: now, height: 204)
        precondition(tiny.allSatisfy { $0.height >= 26 && $0.top + $0.height <= 204 }, "Short events stay readable and inside the grid")
        precondition(tiny[0].column != tiny[1].column, "Minimum-size blocks must not collide visually")
        precondition(CalendarTimeline.placements([], start: now, height: 204).isEmpty)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 23))!
        let nextDay = CalendarItem(id: "next-day", title: "Next day", start: midnight.addingTimeInterval(7200), end: midnight.addingTimeInterval(9000), allDay: false, red: 1, green: 0, blue: 0)
        precondition(CalendarTimeline.placements([nextDay], start: midnight, height: 204).count == 1, "The rolling window must cross midnight")
        for (month, date, hours) in [(3, 8, 23), (11, 1, 25), (11, 16, 24)] {
            let noon = calendar.date(from: DateComponents(year: 2026, month: month, day: date, hour: 12))!
            let day = CalendarTimeline.day(containing: noon, calendar: calendar)
            precondition(day.duration == Double(hours) * 3600, "Today respects local daylight-saving boundaries")
            let tomorrow = CalendarItem(id: "tomorrow", title: "Tomorrow", start: day.end, end: day.end.addingTimeInterval(3600), allDay: false, red: 1, green: 1, blue: 1)
            precondition(CalendarTimeline.placements([tomorrow], start: day.start, height: CalendarTimeline.dayHeight(day), window: day.duration).isEmpty, "Tomorrow must be excluded")
            let offset = CalendarTimeline.currentTimeOffset(noon, day: day)
            precondition(offset > 0 && offset < CalendarTimeline.dayHeight(day))
            precondition(CalendarTimeline.currentTimeOffset(day.start, day: day) == 0)
            precondition(CalendarTimeline.currentTimeOffset(day.end, day: day) == CalendarTimeline.dayHeight(day))
        }
        print("Calendar checks passed: today boundaries, DST, current-time position; rolling window, ongoing/overlapping events, clipping, short events, all-day separation and midnight.")
    }
}
