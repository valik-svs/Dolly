import XCTest
@testable import DollyCore

final class IconTagTests: XCTestCase {
    private func decode(_ json: String) throws -> IconLabel { try JSONDecoder().decode(IconLabel.self, from: Data(json.utf8)) }

    func testOldLabelKeepsItsLook() throws {
        let old = try decode(#"{"text":"SVS","fontSize":24,"position":"center","showBackground":true,"backgroundColor":{"r":0,"g":0,"b":0,"a":1}}"#)
        XCTAssertFalse(old.form.ear)
        XCTAssertEqual(old.y, 0.5)
        XCTAssertEqual(old.backgroundColor, .black)
        XCTAssertEqual(old.textColor, .white) // the old default
        XCTAssertEqual(TagGeometry(old).fontSize * 128 * 0.8 / TagGeometry.plate, 24, accuracy: 0.3)
        XCTAssertLessThan(try decode(#"{"text":"A","position":"top"}"#).y, 0.3)
        XCTAssertGreaterThan(try decode(#"{"text":"A","position":"bottom"}"#).y, 0.7)
    }

    func testRoundTrip() throws {
        var spec = ShortcutSpec()
        spec.tint = RGBA(0x1565C8)
        spec.label.text = "🐑 2"
        spec.label.form = TagForm(ear: false, corners: 5, rounding: 40, size: 120, rotation: -30)
        spec.label.x = 0.2
        XCTAssertEqual(try JSONDecoder().decode(ShortcutSpec.self, from: JSONEncoder().encode(spec)), spec)
    }

    func testHexColors() {
        XCTAssertEqual(RGBA(hexString: "#1565c8")?.hexString, "#1565C8")
        XCTAssertEqual(RGBA(hexString: "1565C8"), RGBA(0x1565C8))
        for bad in ["", "#12", "#GGGGGG", "+12345", "#1234567"] { XCTAssertNil(RGBA(hexString: bad), bad) }
    }

    func testEveryShapeIsDrawable() {
        for corners in 3...TagForm.circle {
            for ear in [true, false] {
                for rounding in [0.0, 50, 100] {
                    var label = IconLabel()
                    label.text = "🐑 10"
                    label.form = TagForm(ear: ear, corners: corners, rounding: rounding)
                    let g = TagGeometry(label)
                    XCTAssertGreaterThan(g.size.width, 20)
                    XCTAssertGreaterThan(g.size.height, 20)
                    let box = g.silhouette(in: CGRect(x: 0, y: 0, width: 100, height: 100)).boundingBoxOfPath
                    XCTAssertTrue(CGRect(x: -3, y: -3, width: 106, height: 106).contains(box), "\(corners) \(ear) \(rounding) \(box)")
                }
            }
        }
    }

    func testTagStaysOnIcon() {
        let g = TagGeometry({ var l = IconLabel(); l.text = "🐑"; return l }())
        let far = g.clamp(x: 5, y: -5)
        XCTAssertTrue((0.7...1).contains(far.x))
        XCTAssertTrue((0...0.3).contains(far.y))
    }

    func testCloneNamesAreNumbered() {
        var list: [ShortcutSpec] = []
        for expected in ["Zz Probe 🐑", "Zz Probe 🐑 2", "Zz Probe 🐑 3"] {
            let spec = list.newClone(kind: .app, target: "/x.app", baseName: "Zz Probe")
            XCTAssertEqual(spec.name, expected)
            list.append(spec)
        }
        XCTAssertEqual(list.map(\.label.text), ["🐑", "🐑 2", "🐑 3"])
        XCTAssertEqual(list.newClone(kind: .app, target: "/y.app", baseName: "Zz Other").label.text, "🐑")
        list[0].name = "zz other 🐑"
        XCTAssertEqual(list.newClone(kind: .app, target: "/y.app", baseName: "Zz Other").name, "Zz Other 🐑 2")
    }

    func testTintChangesPixels() throws {
        func middle(_ tint: RGBA?) throws -> NSColor {
            var spec = ShortcutSpec()
            spec.tint = tint
            let red = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
            let image = try XCTUnwrap(IconRenderer.render(spec, size: 64, base: red))
            return try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: 32, y: 32))
        }
        XCTAssertGreaterThan(try middle(nil).redComponent, 0.9)
        let blue = try middle(RGBA(0x1565C8))
        XCTAssertGreaterThan(blue.blueComponent, blue.redComponent + 0.2)
    }
}
