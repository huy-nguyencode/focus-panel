import Foundation

@main struct TabOrderChecks {
    static func main() {
        precondition(TabOrder.normalized([]) == [4, 0, 1, 2, 3, 5])
        precondition(TabOrder.normalized([2, 2, 99, 4]) == [2, 4, 0, 1, 3, 5], "Missing/new tabs append without losing saved order")
        let reordered = TabOrder.moving(2, to: 1, in: TabOrder.defaults)
        precondition(reordered == [4, 2, 0, 1, 3, 5], "Music should move directly after Home")
        precondition(TabOrder.moving(2, to: 0, in: reordered) == [2, 4, 0, 1, 3, 5])
        precondition(TabOrder.moving(2, to: 4, in: reordered) == [4, 0, 1, 3, 2, 5])
        precondition(TabOrder.destination(initialIndex: 3, translation: -60) == 1)
        precondition(TabOrder.destination(initialIndex: 3, translation: -10_000) == 0)
        precondition(TabOrder.destination(initialIndex: 0, translation: 10_000) == 5)
        precondition(TabOrder.destination(initialIndex: 2, translation: .nan) == 2)
        let suite = "local.personal.tab-order-checks." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(reordered, forKey: "viewOrder")
        precondition(TabOrder.normalized(preferences.array(forKey: "viewOrder") as? [Int] ?? []) == reordered,
                     "Order must round-trip through preferences independently of the selected tab")
        print("Tab-order checks passed: reorder in both directions, bounds, invalid preferences and persistence.")
    }
}
