import AppKit
import CoreImage
import Foundation

public enum IconRenderer {
    /// Base artwork: a custom image if chosen, otherwise the target's Finder icon.
    public static func baseIcon(for spec: ShortcutSpec) -> NSImage {
        if !spec.customIconPath.isEmpty {
            let path = (spec.customIconPath as NSString).expandingTildeInPath
            if let img = NSImage(contentsOfFile: path) { return img }
            return NSWorkspace.shared.icon(forFile: path)
        }
        if !spec.targetPath.isEmpty, FileManager.default.fileExists(atPath: spec.targetPath) {
            return NSWorkspace.shared.icon(forFile: spec.targetPath)
        }
        let fallback: String
        switch spec.kind {
        case .app: fallback = "/System/Applications/Utilities/Terminal.app"
        case .file: fallback = "/System/Library/CoreServices/Finder.app"
        case .command: fallback = "/System/Applications/Utilities/Terminal.app"
        }
        return NSWorkspace.shared.icon(forFile: fallback)
    }

    /// Final icon (base + tint + tag) as a bitmap of `size` x `size` pixels.
    public static func render(_ spec: ShortcutSpec, size: Int, base: NSImage? = nil) -> CGImage? {
        let base = base ?? baseIcon(for: spec)
        guard let ctx = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        let rect = CGRect(x: 0, y: 0, width: size, height: size)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        if let tint = spec.tint, let plain = ctx.makeImage() {
            ctx.clear(rect)
            ctx.draw(tinted(plain, tint), in: rect)
        }
        if !spec.label.text.trimmingCharacters(in: .whitespaces).isEmpty {
            TagGeometry(spec.label).draw(spec.label, in: ctx, rect: rect)
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    public static func renderImage(_ spec: ShortcutSpec, size: Int, base: NSImage? = nil) -> NSImage {
        guard let cg = render(spec, size: size, base: base) else { return NSImage() }
        return NSImage(cgImage: cg, size: NSSize(width: size, height: size))
    }

    private static let ciContext = CIContext()

    /// Repaints the icon in one colour, keeping its light and shadow.
    static func tinted(_ image: CGImage, _ color: RGBA) -> CGImage {
        let source = CIImage(cgImage: image), extent = source.extent
        let c = color.nsColor
        let paint = NSColor(colorSpace: .sRGB, hue: c.hueComponent, saturation: c.saturationComponent, brightness: 0.85, alpha: 1)
        guard let ciColor = CIColor(color: paint) else { return image }
        let toned = CIImage(color: ciColor).cropped(to: extent)
            .applyingFilter("CIColorBlendMode", parameters: ["inputBackgroundImage": source])
            // The blend only takes hue and saturation: gamma makes dark colours dark and light ones light.
            .applyingFilter("CIGammaAdjust", parameters: ["inputPower": pow(2, (0.75 - c.brightnessComponent) / 0.3)])
        // The translucent drop shadow around the artwork keeps its own colour.
        let artwork = source
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 2.5),
                                                          "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: -1)])
            .applyingFilter("CIColorClamp")
        let result = toned.applyingFilter("CIBlendWithAlphaMask", parameters: ["inputBackgroundImage": source, "inputMaskImage": artwork])
        return ciContext.createCGImage(result, from: extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) ?? image
    }

    // MARK: - ICNS

    /// Builds an .icns file from PNG renditions (supported since macOS 10.7).
    public static func icnsData(for spec: ShortcutSpec) throws -> Data {
        let base = baseIcon(for: spec)
        let types: [(String, Int)] = [
            ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
            ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512),
        ]
        var cache: [Int: Data] = [:]
        var chunks: [(String, Data)] = []
        for (type, size) in types {
            if cache[size] == nil {
                guard let cg = render(spec, size: size, base: base),
                      let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
                else { throw BuildError.iconRenderFailed }
                cache[size] = png
            }
            chunks.append((type, cache[size]!))
        }
        return icns(chunks)
    }

    static func icns(_ chunks: [(String, Data)]) -> Data {
        var body = Data()
        for (type, data) in chunks {
            body.append(Data(type.utf8))
            body.append(bigEndian(UInt32(data.count + 8)))
            body.append(data)
        }
        var out = Data("icns".utf8)
        out.append(bigEndian(UInt32(body.count + 8)))
        out.append(body)
        return out
    }

    static func bigEndian(_ v: UInt32) -> Data {
        withUnsafeBytes(of: v.bigEndian) { Data($0) }
    }
}

extension RGBA {
    public var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    public init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .black
        self.init(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
    }
}
