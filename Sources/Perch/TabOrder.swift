import Foundation

enum IslandTab: Int, CaseIterable {
    case home = 4, focus = 0, shelf = 1, music = 2, clipboard = 3, camera = 5

    var title: String {
        switch self {
        case .home: return "Home"
        case .focus: return "Focus"
        case .shelf: return "Shelf"
        case .music: return "Music"
        case .clipboard: return "Clipboard"
        case .camera: return "Mirror"
        }
    }
}

enum TabOrder {
    static var defaults: [Int] { IslandTab.allCases.map(\.rawValue) }

    static func normalized(_ saved: [Int]) -> [Int] {
        var result: [Int] = []
        for id in saved + defaults where IslandTab(rawValue: id) != nil && !result.contains(id) {
            result.append(id)
        }
        return result
    }

    static func moving(_ id: Int, to destination: Int, in order: [Int]) -> [Int] {
        var result = normalized(order)
        guard let source = result.firstIndex(of: id) else { return result }
        result.remove(at: source)
        result.insert(id, at: min(result.count, max(0, destination)))
        return result
    }

    static func destination(initialIndex: Int, translation: Double) -> Int {
        guard translation.isFinite else { return initialIndex }
        // Icons are 26 points wide, with a 4-point gap. Clamp before integer
        // conversion, including when the pointer travels far outside the strip.
        let steps = max(-Double(defaults.count), min(Double(defaults.count), (translation / 30).rounded()))
        return min(defaults.count - 1, max(0, initialIndex + Int(steps)))
    }
}
