import AppKit
import ImageIO
import ScriptingBridge

// The cover is 48 points on a 2x Retina screen. Share one immutable, bounded
// bitmap with the UI instead of encoding PNG data and decoding a second copy.
enum ArtworkDecoder {
    static let pixelLimit = 96
    static func decode(_ value: Any?) -> CGImage? {
        autoreleasepool {
            let resolved = (value as? SBObject)?.get() ?? value
            if let image = resolved as? NSImage {
                guard image.size.width > 0, image.size.height > 0,
                      image.size.width.isFinite, image.size.height.isFinite else { return nil }
                let scale = min(1, CGFloat(pixelLimit) / max(image.size.width, image.size.height))
                let width = max(1, Int((image.size.width * scale).rounded()))
                let height = max(1, Int((image.size.height * scale).rounded()))
                guard let context = CGContext(data: nil, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
                // Draw directly into a thumbnail, avoiding a full-size TIFF copy.
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                image.draw(in: NSRect(x: 0, y: 0, width: width, height: height),
                           from: .zero, operation: .copy, fraction: 1)
                return context.makeImage()
            }
            let bytes: Data?
            if let data = resolved as? Data { bytes = data }
            else if let descriptor = resolved as? NSAppleEventDescriptor { bytes = descriptor.data }
            else { bytes = nil }
            guard let bytes, !bytes.isEmpty, bytes.count < 10_000_000,
                  let source = CGImageSourceCreateWithData(bytes as CFData,
                      [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            // Reject implausibly large raster dimensions before requesting decode.
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                  width.doubleValue > 0, height.doubleValue > 0,
                  width.doubleValue * height.doubleValue <= 40_000_000 else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        }
    }
}
