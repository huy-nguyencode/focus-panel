import SwiftUI

enum PanelLayout {
    static let width: CGFloat = 380
    static let focusHeight: CGFloat = 92
    static let minimumListHeight: CGFloat = 138
    static let maximumListHeight: CGFloat = 280
    static let rowHeight: CGFloat = 32
    static let rowSpacing: CGFloat = 4
    static let listHeaderHeight: CGFloat = 28
    static let listHeaderSpacing: CGFloat = 8

    // Lists grow with their contents, then scroll once they reach the maximum.
    static func listHeight(rows: Int) -> CGFloat {
        min(maximumListHeight, max(minimumListHeight, idealHeight(rows: rows)))
    }
    static func listScrolls(rows: Int, in height: CGFloat) -> Bool { idealHeight(rows: rows) > height }
    private static func idealHeight(rows: Int) -> CGFloat {
        let count = CGFloat(max(0, rows))
        return listHeaderHeight + listHeaderSpacing + count * rowHeight + max(0, count - 1) * rowSpacing
    }
}

extension View {
    // Hint that a list continues below its visible edge.
    @ViewBuilder func fadingBottomEdge(_ active: Bool) -> some View {
        if active {
            mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 22)
                }
            }
        } else { self }
    }
}
