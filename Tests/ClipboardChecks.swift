import AppKit

@main struct ClipboardChecks {
    @MainActor static func main() {
        var store = ClipboardStore()
        let exact = "  first line\nsecond line\t "
        store.record(exact)
        precondition(store.entries.first?.text == exact, "Whitespace must be preserved")
        store.record("second")
        store.record(exact)
        precondition(store.entries.count == 2 && store.entries.first?.text == exact, "Repeated copies move to front without duplicates")
        for marker in ClipboardStore.excludedTypes {
            store.record("private \(marker)", types: [marker])
        }
        precondition(store.entries.count == 2, "Special clipboard markers must be excluded")
        store.record(String(repeating: "x", count: ClipboardStore.maximumBytes + 1))
        precondition(store.entries.count == 2, "Oversized content must be excluded")
        let longText = String(repeating: "é", count: 5_000)
        store.record(longText)
        precondition(store.entries.first?.preview.count == 512 && store.entries.first?.text == longText,
                     "Preview is bounded without truncating the copied text")
        store.record(String(repeating: "é", count: ClipboardStore.maximumBytes / 2 + 1))
        precondition(store.entries.first?.text == longText, "Limit measures UTF-8 bytes, not characters")
        for index in 0..<40 { store.record("entry \(index)") }
        precondition(store.entries.count == 30 && store.entries.first?.text == "entry 39" && store.entries.last?.text == "entry 10", "History must evict oldest entries")
        let kept = store.entries.last!
        store.togglePin(kept.id)
        precondition(store.entries.first?.id == kept.id && store.entries[1].text == "entry 39", "Pinned copies move to the top")
        for index in 40..<80 { store.record("entry \(index)") }
        precondition(store.entries.count == 30 && store.entries.first?.id == kept.id, "Pinned copies are never evicted")
        store.record(kept.text)
        precondition(store.entries.first?.text == kept.text && store.entries.first?.pinned == true, "Copying a pinned text again keeps the pin")
        let beforeClear = store.entries
        store.clearUnpinned()
        precondition(store.entries.map(\.text) == [kept.text], "Clear keeps pinned copies")
        store.record("after clear"); store.record("entry 79")
        store.restore(beforeClear.filter { !$0.pinned })
        precondition(store.entries.count == 30 && store.entries.prefix(4).map(\.text) == [kept.text, "entry 79", "after clear", "entry 78"],
                     "Undo keeps newer copies first, without duplicates")
        for entry in store.entries { if !entry.pinned { store.togglePin(entry.id) } }
        precondition(store.entries.filter(\.pinned).count == ClipboardStore.pinLimit && !store.canPin, "Pins are bounded")
        precondition(ClipboardEntry(id: UUID(), text: "\n\n  two\n words ", date: Date()).line == "two words")
        store.clear()
        precondition(store.entries.isEmpty)

        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("existing clipboard", forType: .string)
        let controller = ClipboardController(pasteboard: board)
        controller.poll()
        precondition(controller.entries.isEmpty, "Automatic capture starts with future copies")
        board.clearContents(); board.setString(exact, forType: .string)
        controller.poll()
        precondition(controller.entries.first?.text == exact, "New text must be captured")
        let entry = controller.entries[0]
        board.clearContents(); board.setString("secret", forType: .string)
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        controller.poll()
        precondition(controller.entries.count == 1, "Concealed pasteboard content must not enter history")
        let ordinary = NSPasteboardItem()
        ordinary.setString("ordinary", forType: .string)
        let concealed = NSPasteboardItem()
        concealed.setString("private", forType: .string)
        concealed.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        board.clearContents()
        precondition(board.writeObjects([ordinary, concealed]))
        controller.poll()
        precondition(controller.entries.map(\.id) == [entry.id], "A marker on any item excludes the whole copy")
        controller.copy(entry)
        precondition(board.string(forType: .string) == exact, "Copy-back must preserve exact text")
        controller.poll()
        precondition(controller.entries.count == 1, "Copy-back must not duplicate itself")
        controller.query = "second LINE"
        precondition(controller.filtered.count == 1, "Search must ignore case")
        controller.clear()
        precondition(controller.filtered.isEmpty, "Clearing history must also release the cached search results")
        precondition(controller.entries.isEmpty && board.string(forType: .string) == exact, "Clear must leave the system pasteboard intact")
        board.clearContents(); board.setString("next automatic copy", forType: .string)
        controller.poll()
        precondition(controller.entries.first?.text == "next automatic copy", "Automatic capture must continue after clearing history")
        controller.clear()
        precondition(controller.entries.isEmpty && controller.canUndoClear)
        controller.undoClear()
        precondition(controller.entries.first?.text == "next automatic copy" && !controller.canUndoClear, "Undo restores cleared copies once")
        print("Clipboard checks passed: pins, undo, bounded history, private markers, exact copy-back, automatic capture, search, and clear. Used an isolated test pasteboard.")
    }
}
