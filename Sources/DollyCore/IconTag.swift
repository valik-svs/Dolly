import AppKit
import Foundation

/// Outline of the tag: an ear tag, a plain polygon or a circle.
public struct TagForm: Codable, Equatable, Sendable {
    /// `corners` value that means a circle; real polygons have 3...8 corners.
    public static let circle = 9

    /// Tab with a hole on top, like on a real livestock ear tag.
    public var ear = true
    public var corners = 4
    /// 0 = sharp corners, 100 = as round as the shape allows.
    public var rounding: Double = 25
    /// Percent.
    public var size: Double = 100
    /// Degrees, clockwise.
    public var rotation: Double = 0

    public init(ear: Bool = true, corners: Int = 4, rounding: Double = 25, size: Double = 100, rotation: Double = 0) {
        self.ear = ear; self.corners = corners; self.rounding = rounding; self.size = size; self.rotation = rotation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TagForm()
        ear = try c.decodeIfPresent(Bool.self, forKey: .ear) ?? d.ear
        corners = try c.decodeIfPresent(Int.self, forKey: .corners) ?? d.corners
        rounding = try c.decodeIfPresent(Double.self, forKey: .rounding) ?? d.rounding
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? d.size
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? d.rotation
    }
}

/// Tag drawn on top of the icon to tell clones apart.
public struct IconLabel: Codable, Equatable, Sendable {
    public static let homeX = 0.5, homeY = 0.74

    /// Empty = no tag.
    public var text = ""
    public var textColor = RGBA(0x1D1D1F)
    public var backgroundColor = RGBA(0xFFD60A)
    public var showBackground = true
    public var form = TagForm()
    /// Centre of the tag as a fraction of the icon artwork, from its top left corner.
    public var x = IconLabel.homeX
    public var y = IconLabel.homeY

    public init() {}

    private enum LegacyKeys: String, CodingKey { case fontSize, position }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let old = try decoder.container(keyedBy: LegacyKeys.self)
        let fontSize = try old.decodeIfPresent(Double.self, forKey: .fontSize)
        let position = try old.decodeIfPresent(String.self, forKey: .position)
        let isLegacy = !c.contains(.form) && (fontSize != nil || position != nil)
        let d = IconLabel()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? d.text
        textColor = try c.decodeIfPresent(RGBA.self, forKey: .textColor) ?? (isLegacy ? .white : d.textColor)
        backgroundColor = try c.decodeIfPresent(RGBA.self, forKey: .backgroundColor) ?? (isLegacy ? .red : d.backgroundColor)
        showBackground = try c.decodeIfPresent(Bool.self, forKey: .showBackground) ?? d.showBackground
        form = try c.decodeIfPresent(TagForm.self, forKey: .form) ?? d.form
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? d.x
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? d.y
        if isLegacy {
            // Before tags had shapes: a pill with a font size (points on a 128 pt icon) at one of three heights.
            let units = (fontSize ?? 22) * TagGeometry.plate / (128 * 0.8)
            form = TagForm(ear: false, corners: 4, rounding: 77, size: (units / TagGeometry.baseFont(text) * 100).rounded())
            let half = TagGeometry(self).size.height / 2 / TagGeometry.plate
            switch position {
            case "top": y = half
            case "center": y = 0.5
            default: y = 1 - half
            }
        }
    }
}

/// Measures and outlines a tag. Units: the icon artwork is `plate` wide, y grows down,
/// the origin is the middle of the body's top edge.
public struct TagGeometry {
    public static let plate = 136.0

    public let size: CGSize
    let body: CGPath
    let ear: CGPath?
    let earCenter: CGPoint
    let earRadius: Double
    let textCenter: CGPoint
    let fontSize: Double
    /// Middle of the whole tag, ear included.
    let center: CGPoint
    private let rotation: Double

    static func baseFont(_ text: String) -> Double { hasEmoji(text) ? 26 : 19 }

    static func hasEmoji(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x238C) }
    }

    /// Width of the text set in a font of size 1.
    static func textWidth(_ text: String) -> Double {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 100, weight: .bold)]).size().width / 100
    }

    public init(_ label: IconLabel) {
        let form = label.form, text = label.text.trimmingCharacters(in: .whitespaces)
        let corners = min(max(form.corners, 3), TagForm.circle)
        let k = min(max(form.size, 10), 400) / 100
        let em = max(Self.textWidth(text), 0.1), isBox = corners == 4

        // A box stretches with its text; other shapes keep their size and the text shrinks to fit.
        var font = Self.baseFont(text), height = isBox ? (Self.hasEmoji(text) ? 38.0 : 34) : 50, width = height
        if isBox {
            font = min(font, 92 / em)
            width = max(height, font * em + 14)
        } else {
            let room = [3: 0.46, 5: 0.66, 6: 0.74][corners] ?? 0.76
            font = min(font, height * room / em)
        }
        font *= k; height *= k; width *= k

        let body = CGMutablePath()
        // The ear's shoulders meet the body `flare` from its axis and `drop` below its top.
        var flare = (isBox ? 18.0 : 13) * k, drop = 0.0, top = 0.0, middle = height / 2
        if corners == TagForm.circle {
            let r = height / 2
            body.addEllipse(in: CGRect(x: -r, y: 0, width: height, height: height))
            drop = r - (r * r - flare * flare).squareRoot()
        } else {
            var points: [CGPoint]
            if isBox {
                let side: Double = width / 2
                points = [CGPoint(x: -side, y: height), CGPoint(x: -side, y: 0), CGPoint(x: side, y: 0), CGPoint(x: side, y: height)]
            } else {
                // Regular polygon standing on a flat edge.
                let r: Double = height / 2 * (corners == 3 ? 1.2 : 1.05)
                let half: Double = Double.pi / Double(corners)
                let angles: [Double] = (0..<corners).map { (i: Int) -> Double in Double.pi / 2 + Double(2 * i + 1) * half }
                let xs: [Double] = angles.map { r * cos($0) }
                let ys: [Double] = angles.map { r * sin($0) }
                middle = -(ys.min() ?? 0)
                points = zip(xs, ys).map { CGPoint(x: $0, y: $1 + middle) }
                height = (ys.max() ?? 0) + middle
                width = 2 * (xs.max() ?? 0)
            }
            let edge: Double = isBox ? min(width, height) : hypot(points[0].x - points[1].x, points[0].y - points[1].y)
            let inner: Double = Double.pi * (1 - 2 / Double(corners))
            let share: Double = min(max(form.rounding, 0), 100) / 100
            let cut: Double = edge / 2 * share * 0.999
            let last = points[corners - 1]
            body.move(to: CGPoint(x: (last.x + points[0].x) / 2, y: (last.y + points[0].y) / 2))
            for i in 0..<corners {
                body.addArc(tangent1End: points[i], tangent2End: points[(i + 1) % corners], radius: cut * tan(inner / 2))
            }
            body.closeSubpath()
            if corners % 2 == 1 { // apex on top
                drop = flare / tan(inner / 2)
                top = cut * cos(inner / 2) / 2
            } else {
                let flat: Double = (isBox ? width : edge) / 2 - cut
                flare = min(flare, max(8 * k, flat))
            }
        }

        let radius: Double = 7.5 * k
        let earY: Double = top - (isBox ? 8 : 5) * k
        if form.ear {
            let base = drop + 0.5, bend = min(base, 0)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: -flare, y: base))
            path.addQuadCurve(to: CGPoint(x: -radius, y: earY), control: CGPoint(x: -radius, y: bend))
            path.addArc(center: CGPoint(x: 0, y: earY), radius: radius, startAngle: .pi, endAngle: 0, clockwise: false)
            path.addQuadCurve(to: CGPoint(x: flare, y: base), control: CGPoint(x: radius, y: bend))
            path.closeSubpath()
            ear = path
        } else {
            ear = nil
        }
        let lift = form.ear ? radius - earY : 0
        self.body = body
        earCenter = CGPoint(x: 0, y: earY)
        earRadius = radius
        textCenter = CGPoint(x: 0, y: middle)
        fontSize = font
        size = CGSize(width: width, height: height + lift)
        center = CGPoint(x: 0, y: (height - lift) / 2)
        rotation = form.rotation * .pi / 180
    }

    /// Keeps the tag on the icon. It may stick out a little: macOS icons have empty margins.
    public func clamp(x: Double, y: Double) -> (x: Double, y: Double) {
        let c = abs(cos(rotation)), s = abs(sin(rotation)), overhang = 0.06
        func limit(_ v: Double, _ extent: Double) -> Double {
            let margin = min(0.5, extent / 2 / Self.plate - overhang)
            return max(margin, min(1 - margin, v))
        }
        return (limit(x, size.width * c + size.height * s), limit(y, size.width * s + size.height * c))
    }

    /// Silhouette scaled to fit `rect` in a view with y growing down, for shape previews.
    public func silhouette(in rect: CGRect) -> CGPath {
        let scale = min(rect.width / size.width, rect.height / size.height)
        var t = CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: scale, y: scale)
            .translatedBy(x: -center.x, y: -center.y)
        let path = CGMutablePath()
        path.addPath(body, transform: t)
        guard let ear else { return path }
        let hole = CGPath(ellipseIn: CGRect(x: earCenter.x - earRadius * 0.4, y: earCenter.y - earRadius * 0.4,
                                            width: earRadius * 0.8, height: earRadius * 0.8), transform: &t)
        return path.union(ear.copy(using: &t) ?? ear).subtracting(hole)
    }

    /// Draws the tag into `rect`, the whole icon canvas of a context with y growing up.
    func draw(_ label: IconLabel, in ctx: CGContext, rect: CGRect) {
        // macOS app artwork occupies roughly the central 80% of the canvas.
        let art = rect.insetBy(dx: rect.width * 0.1, dy: rect.height * 0.1)
        let place = clamp(x: label.x, y: label.y), scale = art.width / Self.plate
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: art.minX + art.width * place.x, y: art.maxY - art.height * place.y)
        ctx.rotate(by: -rotation)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -center.x, y: -center.y)

        if label.showBackground {
            let parts = [body, ear].compactMap { $0 }
            ctx.setStrokeColor(.white)
            ctx.setLineWidth(4)
            ctx.setLineJoin(.round)
            for part in parts { ctx.addPath(part); ctx.strokePath() }
            ctx.setFillColor(label.backgroundColor.nsColor.cgColor)
            for part in parts { ctx.addPath(part); ctx.fillPath() }
            if ear != nil {
                for (r, color) in [(0.72, CGColor(gray: 0, alpha: 0.16)), (0.4, RGBA(0x1D1D1F).nsColor.cgColor)] {
                    ctx.setFillColor(color)
                    let r = earRadius * r
                    ctx.fillEllipse(in: CGRect(x: earCenter.x - r, y: earCenter.y - r, width: r * 2, height: r * 2))
                }
            }
        } else {
            // Keep text readable without a plate.
            ctx.setShadow(offset: .zero, blur: 3 * rect.width / 128, color: CGColor(gray: 0, alpha: 0.6))
        }

        // Back to y growing up, or the text would be mirrored.
        ctx.translateBy(x: textCenter.x, y: textCenter.y)
        ctx.scaleBy(x: 1, y: -1)
        let string = NSAttributedString(string: label.text.trimmingCharacters(in: .whitespaces), attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .bold), .foregroundColor: label.textColor.nsColor,
        ])
        let textSize = string.size()
        string.draw(at: CGPoint(x: -textSize.width / 2, y: -textSize.height / 2))
    }
}
