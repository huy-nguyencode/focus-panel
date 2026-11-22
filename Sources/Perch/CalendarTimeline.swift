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
    static func dayHeight(_ day: DateInterval) -> Double { day.duration / 3600 * 68 }
    static func currentTimeOffset(_ now: Date, day: DateInterval) -> Double {
        min(day.duration, max(0, now.timeIntervalSince(day.start))) / 3600 * 68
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
