import SwiftUI

// Neutral chrome stays visually continuous with the physical camera cutout.
enum IslandPalette {
    static let accent = Color(white: 0.96)
    static let text = Color(white: 0.94)
    static let secondary = Color(white: 0.68)
    static let silver = Color(white: 0.66)
    static let inset = Color(white: 0.075)
}

// Fixed sizes fit the notch panel's compact layouts.
enum IslandType {
    static let countdown = Font.system(size: 32, weight: .regular).monospacedDigit()
    static let date = Font.system(size: 20, weight: .medium)
    static let title = Font.system(size: 14, weight: .semibold)
    static let body = Font.system(size: 12)
    static let action = Font.system(size: 11, weight: .semibold)
    static let caption = Font.system(size: 11)
    static let time = Font.system(size: 10, weight: .medium).monospacedDigit()
}
