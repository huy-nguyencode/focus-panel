import Foundation

// A successful Apple event is an acknowledgement even if it has no result object.
// Allow library indexing to lag without reverting the checkmark. Actual event
// errors receive a short verification window, since the side effect may succeed.
struct MusicLibraryConfirmation {
    let writeError: Int?
    let started: TimeInterval
    private var confirmed = false
    init(writeError: Int?, now: TimeInterval) {
        self.writeError = writeError
        self.started = now
    }
    mutating func resolve(_ membership: Bool?, now: TimeInterval) -> (pending: Bool, accepted: Bool, error: Int?) {
        if membership == true { confirmed = true }
        if confirmed { return (false, membership != false, nil) }
        if writeError == nil { return (false, now - started < 30, nil) }
        if now - started < 8 { return (true, false, nil) }
        return (false, false, writeError)
    }
}
