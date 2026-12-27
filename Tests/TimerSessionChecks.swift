import Foundation

@main struct TimerSessionChecks {
    static func main() {
        precondition(TimerSession.progress(remaining: 300, length: 300) == 0, "+5m starts with an empty ring")
        precondition(TimerSession.progress(remaining: 150, length: 300) == 0.5)
        precondition(TimerSession.progress(remaining: 0, length: 300) == 1)
        precondition(TimerSession.progress(remaining: 600, length: 300) == 0)
        precondition(TimerSession.progress(remaining: 1, length: 0) == 0)
        let extended = TimerSession.restoredLength(300, durationMinutes: 2)
        precondition(TimerSession.restoredPause(290, length: extended) == 290, "Relaunch keeps extended time on a short timer")
        precondition(TimerSession.restoredLength(nil, durationMinutes: 15) == 900, "Older saved state uses the chosen duration")
        for bad in [Double.nan, .infinity, -1, 0, 1e9] {
            precondition(TimerSession.restoredLength(bad, durationMinutes: 15) == 900)
        }
        precondition(TimerSession.restoredPause(.nan, length: 900) == 900)
        precondition(TimerSession.restoredPause(5000, length: 900) == 900)
        print("Timer session checks passed: extended progress, relaunch restore and invalid saved values.")
    }
}
