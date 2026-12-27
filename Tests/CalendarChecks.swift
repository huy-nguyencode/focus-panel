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
        let noon = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 12))!
        let today = CalendarTimeline.day(containing: noon, calendar: calendar)
        let height = CalendarTimeline.dayHeight(today)
        func meeting(_ title: String, _ start: Double, _ end: Double) -> CalendarItem {
            CalendarItem(id: title, title: title, start: noon.addingTimeInterval(start * 60), end: noon.addingTimeInterval(end * 60),
                         allDay: false, red: 1, green: 0, blue: 0)
        }
        func opening(_ events: [CalendarItem], now: Date) -> Double {
            CalendarTimeline.openingOffset(now: now, day: today, placements:
                CalendarTimeline.placements(events, start: today.start, height: height, window: today.duration))
        }
        let nowLine = CalendarTimeline.currentTimeOffset(noon, day: today)
        precondition(opening([], now: noon) == nowLine - 7, "A free moment opens at the current time")
        precondition(opening([meeting("Later", 60, 90)], now: noon) == nowLine - 7)
        let running = opening([meeting("Standup", -30, 30)], now: noon)
        precondition(running <= nowLine - CalendarTimeline.hourHeight / 2 && nowLine - running < CalendarTimeline.viewportHeight, "A running meeting's title and the time line are both visible")
        let backToBack = CalendarTimeline.placements([meeting("First", 0, 30), meeting("Second", 30, 60)],
                                                     start: today.start, height: height, window: today.duration)
        precondition(backToBack.allSatisfy { $0.columns == 1 }, "Back-to-back half-hour meetings stack in one column")
        precondition(opening([meeting("Workshop", -300, 60)], now: noon) == nowLine - 7, "A distant start must not push the time line out of view")
        for minutes in stride(from: 0.0, through: today.duration / 60, by: 1) {
            let now = today.start.addingTimeInterval(minutes * 60)
            let current = CalendarTimeline.currentTimeOffset(now, day: today)
            let scroll = min(opening([], now: now), height - CalendarTimeline.viewportHeight)
            let top = CalendarTimeline.emptyMessageTop(now: now, day: today, messageHeight: 72)
            precondition(top >= scroll && top + 72 <= scroll + CalendarTimeline.viewportHeight, "The empty-day message is visible at any time")
            precondition(top > current || top + 72 < current, "The time line must not cross the message")
        }
        func headline(_ events: [CalendarItem], loaded: Bool = true) -> CalendarTimeline.Headline {
            CalendarTimeline.headline(events: events, now: noon, loaded: loaded)
        }
        precondition(headline([], loaded: false).title == "Loading…", "Never claim an open day before events load")
        precondition(headline([]).title == "Open day" && headline([]).eventID == nil)
        let current = headline([meeting("Workshop", -300, 60), meeting("Standup", -30, 30)])
        precondition(current.title == "Standup" && current.eventID == "Standup" && current.detail.hasPrefix("Now") && current.detail.hasSuffix("1 more now"))
        let next = headline([meeting("Next", 10, 30), meeting("Later", 90, 120)])
        precondition(next.title == "Next" && next.detail.hasPrefix("In 10 min"))
        precondition(headline([meeting("Later", 90, 120)]).detail.hasPrefix("Next · "))
        precondition(headline([meeting("Done", -60, -30)]).title == "Clear rest of day")
        print("Calendar checks passed: opening position, empty-day message, headline, today boundaries, DST, current-time position; rolling window, ongoing/overlapping events, clipping, short events, all-day separation and midnight.")
    }
}
