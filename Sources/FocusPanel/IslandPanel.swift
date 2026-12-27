import AppKit

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Set only by a click in a text field or by typing. AppKit can focus a field
    // by itself when the panel becomes key, which must not hold the panel open.
    private var textEngaged = false
    var textEntryEnded: (() -> Void)?
    var isEditingText: Bool { textEngaged && isKeyWindow && firstResponder is NSTextView }

    override func sendEvent(_ event: NSEvent) {
        let wasEditing = isEditingText
        super.sendEvent(event)
        switch event.type {
        case .leftMouseDown: textEngaged = hitsTextField(event)
        case .keyDown: textEngaged = event.keyCode != 53 && firstResponder is NSTextView // 53 = Escape
        default: return
        }
        if wasEditing && !isEditingText { textEntryEnded?() }
    }

    override func resignKey() {
        super.resignKey()
        guard textEngaged else { return }
        textEngaged = false
        textEntryEnded?()
    }

    private func hitsTextField(_ event: NSEvent) -> Bool {
        guard let content = contentView else { return false }
        let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        var view = content.hitTest(point)
        while let current = view {
            if current is NSTextField || current is NSTextView { return true }
            view = current.superview
        }
        return false
    }
}
