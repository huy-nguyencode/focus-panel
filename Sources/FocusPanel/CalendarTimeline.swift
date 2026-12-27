import Foundation

struct CalendarItem: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let red: Double
    let green: Double
    let blue: Double
    var location = ""
    var calendarName = ""
}

struct CalendarPlacement: Identifiable {
    let event: CalendarItem
    let top: Double
    let height: Double
    let column: Int
    var columns: Int
    var id: String { event.id }
}

enum CalendarTimeline {
    static let window: TimeInterval = 3 * 60 * 60
    static func day(containing date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: .day, for: date)!
    }
    // Keep a half hour taller than the 26-point minimum block, so back-to-back
    // half-hour meetings stack instead of splitting into columns.
    static let hourHeight = 54.0
    static func dayHeight(_ day: DateInterval) -> Double { day.duration / 3600 * hourHeight }
    static func currentTimeOffset(_ now: Date, day: DateInterval) -> Double {
        min(day.duration, max(0, now.timeIntervalSince(day.start))) / 3600 * hourHeight
    }

    static let viewportHeight = 184.0

    // Open at the current time, or earlier when that brings the title of a
    // meeting already in progress into view alongside the current-time line.
    static func openingOffset(now: Date, day: DateInterval, placements: [CalendarPlacement]) -> Double {
        let current = currentTimeOffset(now, day: day)
        let line = max(0, min(dayHeight(day) - 14, current - 7))
        let ongoing = placements.filter {
            $0.event.start <= now && $0.event.end > now && current - $0.top <= viewportHeight - 40
        }.map(\.top).min()
        return min(line, ongoing.map { max(0, $0 - 4) } ?? line)
    }

    // Keep the empty-day message beside the current-time line, never across it.
    static func emptyMessageTop(now: Date, day: DateInterval, messageHeight: Double) -> Double {
        let current = currentTimeOffset(now, day: day)
        let below = current + 24
        return below + messageHeight <= dayHeight(day) ? below : max(0, current - 16 - messageHeight)
    }

    struct Headline: Equatable {
        let title: String
        var detail = ""
        var eventID: String?
    }

    // The meeting that matters most right now: the latest to start, or the next.
    static func headline(events: [CalendarItem], now: Date, loaded: Bool) -> Headline {
        guard loaded else { return Headline(title: "Loading…") }
        func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
        let timed = events.filter { !$0.allDay }.sorted { $0.start < $1.start }
        let ongoing = timed.filter { $0.start <= now && $0.end > now }
        if let current = ongoing.last {
            let others = ongoing.count > 1 ? " · \(ongoing.count - 1) more now" : ""
            return Headline(title: current.title, detail: "Now · until " + clock(current.end) + others, eventID: current.id)
        }
        if let next = timed.first(where: { $0.start > now }) {
            let minutes = max(1, Int(ceil(next.start.timeIntervalSince(now) / 60)))
            return Headline(title: next.title, detail: (minutes <= 55 ? "In \(minutes) min · " : "Next · ") + clock(next.start), eventID: next.id)
        }
        return timed.isEmpty ? Headline(title: "Open day", detail: "No meetings today")
            : Headline(title: "Clear rest of day", detail: "No more meetings today")
    }

    static func placements(_ events: [CalendarItem], start: Date, height: Double, window: TimeInterval = CalendarTimeline.window) -> [CalendarPlacement] {
        let end = start.addingTimeInterval(window)
        let candidates = events.filter { !$0.allDay && $0.end > start && $0.start < end && $0.end > $0.start }
            .sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        var result: [CalendarPlacement] = []
        var laneEnds: [Double] = []
        var group: [Int] = []
        var groupEnd = -Double.infinity
        func finishGroup() {
            for index in group { result[index].columns = laneEnds.count }
        }
        for event in candidates {
            let rawTop = max(0, event.start.timeIntervalSince(start)) / window * height
            let bottom = min(window, event.end.timeIntervalSince(start)) / window * height
            let top = min(max(0, height - 26), rawTop)
            let blockHeight = min(height - top, max(26, bottom - top))
            if top >= groupEnd {
                finishGroup()
                laneEnds = []; group = []; groupEnd = -Double.infinity
            }
            let lane = laneEnds.firstIndex(where: { $0 <= top }) ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(top + blockHeight) }
            else { laneEnds[lane] = top + blockHeight }
            group.append(result.count)
            groupEnd = max(groupEnd, top + blockHeight)
            result.append(CalendarPlacement(event: event, top: top, height: blockHeight, column: lane, columns: 1))
        }
        finishGroup()
        return result
    }
}
