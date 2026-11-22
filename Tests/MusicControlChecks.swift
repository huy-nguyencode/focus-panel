import Foundation

@main struct MusicControlChecks {
    static func main() {
        var control = MusicControlFeedback<Bool>()
        control.request(true, commandID: 1)
        precondition(control.reconcile(false, now: 100) == true, "An in-flight tap must survive stale reads")
        control.completed(commandID: 1, succeeded: true, now: 100)
        precondition(control.reconcile(false, now: 101) == true, "Acknowledgement can precede Music's state change")
        precondition(control.reconcile(true, now: 102) == true, "Authoritative matching state confirms the tap")
        precondition(control.reconcile(false, now: 103) == false, "External Music changes must sync after confirmation")

        control.request(true, commandID: 2)
        control.request(false, commandID: 3)
        control.completed(commandID: 2, succeeded: false, now: 200)
        precondition(control.reconcile(true, now: 210) == false, "Earlier completion cannot release the latest tap")
        control.completed(commandID: 3, succeeded: true, now: 210)
        precondition(control.reconcile(true, now: 214) == false)
        precondition(control.reconcile(true, now: 216) == true, "Unaccepted commands eventually reconcile")

        control.request(false, commandID: 4)
        control.completed(commandID: 4, succeeded: false, now: 300)
        precondition(control.reconcile(true, now: 300) == true, "Failed commands release the optimistic value")

        var repeatControl = MusicControlFeedback<Int>()
        repeatControl.request(1, commandID: 1)
        repeatControl.request(2, commandID: 2)
        repeatControl.completed(commandID: 1, succeeded: true, now: 400)
        precondition(repeatControl.reconcile(1, now: 410) == 2, "Rapid repeat cycling preserves the latest mode")
        repeatControl.completed(commandID: 2, succeeded: true, now: 410)
        precondition(repeatControl.reconcile(0, now: 411) == 2)
        precondition(repeatControl.reconcile(2, now: 412) == 2)
        print("Music control checks passed: delayed confirmation, rapid taps, stale completion, failure and timeout recovery.")
    }
}
