import SwiftUI

@main struct PanelLayoutChecks {
    static func main() {
        precondition(PanelLayout.listHeight(rows: 0) == 138 && PanelLayout.listHeight(rows: 2) == 138, "Short lists keep the compact height")
        precondition(PanelLayout.listHeight(rows: 5) == 212)
        precondition(PanelLayout.listHeight(rows: 30) == 280, "Long lists stop at the maximum")
        for rows in 0...30 {
            let height = PanelLayout.listHeight(rows: rows)
            precondition(PanelLayout.listScrolls(rows: rows, in: height) == (rows > 6), "Only lists past the maximum scroll")
        }
        print("Panel layout checks passed: list growth, limits and scrolling.")
    }
}
