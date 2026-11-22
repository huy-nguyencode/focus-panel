import AppKit

@main struct ArtworkChecks {
    static func main() {
        autoreleasepool {
            let source = NSImage(size: NSSize(width: 2048, height: 1024), flipped: false) { bounds in
                NSColor.red.setFill()
                bounds.fill()
                return true
            }
            let image = ArtworkDecoder.decode(source)!
            precondition(image.width == 96 && image.height == 48, "NSImage fallback must retain only a Retina-sized thumbnail")
            precondition(image.bytesPerRow * image.height <= 96 * 96 * 4, "Decoded bitmap must remain bounded")
            let pixels = NSBitmapImageRep(cgImage: image)
            precondition(pixels.colorAt(x: 48, y: 24)!.redComponent > 0.9, "Direct thumbnail drawing preserves content")
            let encoded = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
            let decoded = ArtworkDecoder.decode(encoded)!
            precondition(decoded.width <= 96 && decoded.height <= 96)
            let descriptor = NSAppleEventDescriptor(descriptorType: 0x504e4766, data: encoded)
            precondition(ArtworkDecoder.decode(descriptor) != nil, "Apple-event image data remains supported")
            precondition(ArtworkDecoder.decode(Data()) == nil)
            precondition(ArtworkDecoder.decode(Data(repeating: 0, count: 10_000_000)) == nil)
            precondition(ArtworkDecoder.decode("invalid") == nil)
        }
        print("Artwork checks passed: bounded Retina bitmap, aspect ratio, pixel content, encoded data, descriptors and invalid input.")
    }
}
