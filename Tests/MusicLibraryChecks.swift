import Foundation

@main struct MusicLibraryChecks {
    static func main() {
        var accepted = MusicLibraryConfirmation(writeError: nil, now: 100)
        precondition(accepted.resolve(false, now: 101).accepted, "An acknowledged add survives indexing lag")
        precondition(accepted.resolve(nil, now: 105).error == nil, "An empty response is not a write error")
        precondition(accepted.resolve(true, now: 110).accepted)
        precondition(!accepted.resolve(false, now: 120).accepted, "External removal remains authoritative")
        var delayed = MusicLibraryConfirmation(writeError: -1708, now: 100)
        precondition(delayed.resolve(false, now: 101).pending)
        precondition(delayed.resolve(true, now: 106).accepted, "Successful side effect overrides a misleading command error")
        precondition(delayed.resolve(true, now: 110).error == nil)
        var failed = MusicLibraryConfirmation(writeError: -1743, now: 100)
        precondition(failed.resolve(nil, now: 109).error == -1743, "Real failures are not silently accepted")
        var unconfirmed = MusicLibraryConfirmation(writeError: nil, now: 100)
        precondition(!unconfirmed.resolve(false, now: 131).accepted, "Acknowledgement grace is bounded")
        print("Music library checks passed: indexing lag, empty result, delayed success, actual failure, removal and expiry.")
    }
}
