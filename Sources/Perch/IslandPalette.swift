import AppKit
import SwiftUI

// Expressive accents that stay luminous and legible against the dark notch shell.
enum IslandPalette {
    static let accent = Color(white: 0.96)
    static let text = Color(white: 0.95)
    static let secondary = Color(white: 0.68)
    static let silver = Color(white: 0.68)
    static let inset = Color(white: 0.085)

    // Per-tab signature colors
    static let homeAccent = Color(red: 0.42, green: 0.76, blue: 1.0)
    static let focusAccent = Color(red: 1.0, green: 0.54, blue: 0.36)
    static let focusGlow = Color(red: 1.0, green: 0.78, blue: 0.42)
    static let shelfAccent = Color(red: 1.0, green: 0.78, blue: 0.35)
    static let musicAccent = Color(red: 1.0, green: 0.44, blue: 0.58)
    static let clipboardAccent = Color(red: 0.34, green: 0.88, blue: 0.68)
    static let cameraAccent = Color(red: 0.38, green: 0.84, blue: 0.96)

    // Semantic highlights
    static let favoriteGold = Color(red: 1.0, green: 0.80, blue: 0.28)
    static let successMint = Color(red: 0.36, green: 0.86, blue: 0.58)

    static func tabAccent(for tab: Int, musicTint: Color? = nil) -> Color {
        switch tab {
        case 4: return homeAccent
        case 0: return focusAccent
        case 1: return shelfAccent
        case 2: return musicTint ?? musicAccent
        case 3: return clipboardAccent
        case 5: return cameraAccent
        default: return accent
        }
    }
}

enum IslandHaptics {
    static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

// Fast 8x8 downsample to extract a luminous, vibrant accent color from album art.
enum ArtworkColorExtractor {
    static func dominantColor(from cgImage: CGImage) -> Color? {
        let size = 8
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let context = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        var bestScore = -1.0
        var bestR = 0.0, bestG = 0.0, bestB = 0.0
        var sumR = 0.0, sumG = 0.0, sumB = 0.0
        var count = 0.0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Double(pixels[i + 3]) / 255.0
            guard a > 0.2 else { continue }
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            sumR += r; sumG += g; sumB += b; count += 1

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            let val = maxC
            // Prefer colorful pixels that aren't near-black or washed-out white.
            let score = sat * 1.4 + (val > 0.2 && val < 0.92 ? 0.5 : 0.1) * val
            if score > bestScore {
                bestScore = score
                bestR = r; bestG = g; bestB = b
            }
        }

        guard count > 0 else { return nil }
        let useR = bestScore > 0.35 ? bestR : (sumR / count)
        let useG = bestScore > 0.35 ? bestG : (sumG / count)
        let useB = bestScore > 0.35 ? bestB : (sumB / count)

        // Lift brightness and saturation gently so the tint reads cleanly on dark glass.
        let nsColor = NSColor(calibratedRed: useR, green: useG, blue: useB, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, alpha: CGFloat = 0
        nsColor.getHue(&h, saturation: &s, brightness: &v, alpha: &alpha)
        let liftedS = min(0.88, max(0.38, s * 1.15))
        let liftedV = min(1.0, max(0.76, v * 1.15))
        return Color(hue: Double(h), saturation: Double(liftedS), brightness: Double(liftedV))
    }
}

// Fixed sizes fit the notch panel's compact layouts with friendly rounded typography.
enum IslandType {
    static let countdown = Font.system(size: 33, weight: .semibold, design: .rounded).monospacedDigit()
    static let date = Font.system(size: 19, weight: .semibold, design: .rounded)
    static let title = Font.system(size: 13.5, weight: .semibold, design: .rounded)
    static let body = Font.system(size: 11.5, design: .rounded)
    static let action = Font.system(size: 11, weight: .semibold, design: .rounded)
    static let caption = Font.system(size: 10.5, design: .rounded)
    static let time = Font.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit()
}
