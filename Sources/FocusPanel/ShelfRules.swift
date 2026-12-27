import Foundation

enum ShelfRules {
    static let limit = 20
    // Twice the limit is enough to skip every possible duplicate and still
    // detect an overflow, while keeping a huge drop bounded.
    static let maximumDropLoads = limit * 2

    static func adding(_ urls: [URL], to files: [URL]) -> (files: [URL], overflowed: Bool) {
        var result = files
        for url in urls where url.isFileURL && !result.contains(url) {
            if result.count >= limit { return (result, true) }
            result.append(url)
        }
        return (result, false)
    }
}
