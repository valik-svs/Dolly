// Draws the Dolly app icon: a sheep's face with a yellow "clone" ear tag.
// Usage: xcrun swift scripts/make-icon.swift <output.png> [size]
// scripts/build-icon.sh turns the PNG into Resources/AppIcon.icns.
// Coordinates follow the SVG design (1024 canvas, y pointing down).
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.png> [size]\n".utf8))
    exit(1)
}
let outURL = URL(fileURLWithPath: args[1])
let size = args.count >= 3 ? Int(args[2]) ?? 1024 : 1024
let S = CGFloat(size) / 1024

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Flip to y-down so the numbers match the SVG source.
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: S, y: -S)
ctx.interpolationQuality = .high
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func fillEllipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ color: CGColor, rotate deg: CGFloat = 0) {
    ctx.saveGState()
    ctx.translateBy(x: cx, y: cy)
    ctx.rotate(by: deg * .pi / 180)
    ctx.setFillColor(color)
    ctx.fillEllipse(in: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry))
    ctx.restoreGState()
}

func fillCircle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ color: CGColor) {
    fillEllipse(cx, cy, r, r, color)
}

// MARK: Tile (macOS icon grid: 824 pt squircle inside a 1024 canvas)

let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                  cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12 * S), blur: 32 * S, color: rgb(0x0B1A40, 0.3))
ctx.addPath(tile)
ctx.setFillColor(rgb(0xF5E6C4))
ctx.fillPath()
ctx.restoreGState()

fillEllipse(512, 820, 250, 26, rgb(0x000000, 0.08))

// MARK: Sheep face, centred at (512, 565), scale 1.15

ctx.saveGState()
ctx.translateBy(x: 512, y: 565)
ctx.scaleBy(x: 1.15, y: 1.15)

let dark = rgb(0x2B2B3A), pink = rgb(0xF2A7B4), white = rgb(0xFFFFFF), ink = rgb(0x14141F)
fillEllipse(-165, -10, 88, 36, dark, rotate: -18)
fillEllipse(-172, -8, 54, 15, pink, rotate: -18)
fillEllipse(165, -10, 88, 36, dark, rotate: 18)
fillEllipse(172, -8, 54, 15, pink, rotate: 18)
fillEllipse(0, 40, 118, 150, dark)
for (x, y, r) in [(-110, -95, 62), (-60, -150, 70), (0, -170, 74), (60, -150, 70), (110, -95, 62), (0, -95, 80)] as [(CGFloat, CGFloat, CGFloat)] {
    fillCircle(x, y, r, white)
}
fillCircle(-48, 32, 24, white); fillCircle(-44, 35, 13, ink)
fillCircle(48, 32, 24, white); fillCircle(52, 35, 13, ink)
fillEllipse(0, 140, 62, 44, rgb(0x3D3D52))
fillEllipse(-20, 134, 9, 6, ink)
fillEllipse(20, 134, 9, 6, ink)

// Ear tag "clone", hanging from the right ear.
ctx.translateBy(x: 228, y: 30)
ctx.rotate(by: 14 * .pi / 180)
ctx.translateBy(x: -228, y: -30)
let tag = CGPath(roundedRect: CGRect(x: 174, y: 22, width: 108, height: 66), cornerWidth: 14, cornerHeight: 14, transform: nil)
ctx.addPath(tag); ctx.setFillColor(rgb(0xFFC53D)); ctx.fillPath()
ctx.addPath(tag); ctx.setStrokeColor(rgb(0xB87D00)); ctx.setLineWidth(4); ctx.strokePath()
fillCircle(228, 36, 6, rgb(0xB87D00))
let font = NSFont.systemFont(ofSize: 26, weight: .heavy)
let label = NSAttributedString(string: "clone", attributes: [.font: font, .foregroundColor: NSColor(cgColor: dark)!])
let w = label.size().width
label.draw(at: CGPoint(x: 228 - w / 2, y: 77 - font.ascender))
ctx.restoreGState()

// MARK: Output

let image = ctx.makeImage()!
try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: outURL)
print(outURL.path)
