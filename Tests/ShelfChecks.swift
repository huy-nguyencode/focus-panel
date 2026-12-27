import Foundation

@main struct ShelfChecks {
    static func main() {
        func urls(_ range: Range<Int>) -> [URL] { range.map { URL(fileURLWithPath: "/tmp/file-\($0)") } }
        let full = ShelfRules.adding(urls(0..<20), to: [])
        precondition(full.files.count == 20 && !full.overflowed)
        let extra = ShelfRules.adding(urls(20..<21), to: full.files)
        precondition(extra.files == full.files && extra.overflowed, "A full shelf reports the ignored file")
        precondition(!ShelfRules.adding(urls(0..<3), to: full.files).overflowed, "Files already on the shelf are not an overflow")
        let partial = ShelfRules.adding(urls(17..<23), to: urls(0..<18))
        precondition(partial.files == urls(0..<20) && partial.overflowed, "Duplicates do not use up free places")
        precondition(ShelfRules.adding([URL(string: "https://example.com")!], to: []).files.isEmpty)
        print("Shelf checks passed: limit, overflow reporting, duplicates and non-file URLs.")
    }
}
