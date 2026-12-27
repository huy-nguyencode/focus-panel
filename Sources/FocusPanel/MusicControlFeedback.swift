import Foundation

// Music can acknowledge a setter before subsequent reads reflect the new value.
// Hold the user's latest choice through that lag, then reconcile if Music never
// accepts it. Command IDs prevent earlier completions from unlocking a newer tap.
struct MusicControlFeedback<Value: Equatable> {
    private struct Pending {
        let value: Value
        let commandID: Int
        var expiresAt: TimeInterval?
    }
    private var pending: Pending?
    static var confirmationWindow: TimeInterval { 5 }

    mutating func request(_ value: Value, commandID: Int) {
        pending = Pending(value: value, commandID: commandID)
    }

    mutating func completed(commandID: Int, succeeded: Bool, now: TimeInterval) {
        guard pending?.commandID == commandID else { return }
        if succeeded { pending?.expiresAt = now + Self.confirmationWindow }
        else { pending = nil }
    }

    mutating func reconcile(_ observed: Value, now: TimeInterval) -> Value {
        guard let pending else { return observed }
        if observed == pending.value {
            self.pending = nil
            return observed
        }
        if let expires = pending.expiresAt, now >= expires {
            self.pending = nil
            return observed
        }
        return pending.value
    }
}
