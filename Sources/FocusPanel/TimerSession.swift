import Foundation

// The running session's length can differ from the chosen duration after "+5m".
enum TimerSession {
    static func progress(remaining: TimeInterval, length: TimeInterval) -> Double {
        guard remaining.isFinite, length.isFinite, length > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / length))
    }

    static func restoredLength(_ saved: TimeInterval?, durationMinutes: Int) -> TimeInterval {
        guard let saved, saved.isFinite, saved > 0, saved <= 1440 * 60 else { return Double(durationMinutes * 60) }
        return saved
    }

    static func restoredPause(_ saved: TimeInterval, length: TimeInterval) -> TimeInterval {
        saved.isFinite ? min(length, max(0, saved)) : length
    }
}
