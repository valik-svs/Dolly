import DollyCore
import DollyShared
import SwiftUI

/// Ready-made colours and a rainbow circle that opens the palette.
struct ColorRow: View {
    struct Preset: Identifiable {
        let color: RGBA, name: String
        var id: String { color.hexString }
        init(_ hex: Int, _ name: String) { color = RGBA(hex); self.name = name }
    }

    let title: String
    let presets: [Preset]
    @Binding var value: RGBA?
    /// Set when the original colours are one of the choices (value nil).
    var original: NSImage?
    @State private var isOpen = false

    private var isCustom: Bool { value.map { v in !presets.contains { $0.color.hexString == v.hexString } } ?? false }

    var body: some View {
        HStack(spacing: 14) {
            if let original {
                swatch(L("Как у оригинала"), selected: value == nil) {
                    Image(nsImage: original).resizable().scaleEffect(1.25).clipShape(Circle())
                } action: { value = nil }
            }
            ForEach(presets) { preset in
                swatch(preset.name, selected: value?.hexString == preset.id) {
                    Circle().fill(Color(preset.color)).overlay(Circle().strokeBorder(Color.primary.opacity(0.2)))
                } action: { value = preset.color }
            }
            swatch(L("Палитра"), selected: isCustom || isOpen) {
                Circle().fill(ColorWheel.rainbow)
                    .overlay { if isCustom, let value { Circle().fill(Color(value)).stroke(.white, lineWidth: 2).padding(6) } }
            } action: { isOpen = true }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                ColorWheel(color: Binding(get: { value ?? RGBA(0x2E6FD8) }, set: { value = $0 })).padding(16)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func swatch(_ name: String, selected: Bool, @ViewBuilder content: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            content().frame(width: 26, height: 26)
                .padding(4)
                .overlay { if selected { Circle().strokeBorder(Color.primary, lineWidth: 2) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(-4)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Round palette: angle = hue, distance from the centre = saturation.
struct ColorWheel: View {
    static let rainbow = AngularGradient(colors: stride(from: 0.0, through: 1, by: 1.0 / 6).map { Color(hue: $0, saturation: 1, brightness: 1) }, center: .center)

    @Binding var color: RGBA
    // Kept apart from the colour: grey and black do not remember their hue.
    @State private var hue = 0.0
    @State private var saturation = 0.0
    @State private var brightness = 1.0
    @State private var hex = ""

    private let side = 160.0

    var body: some View {
        HStack(spacing: 20) {
            Circle().fill(Self.rainbow)
                .overlay(Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: side / 2)))
                .overlay(Circle().fill(.black.opacity(1 - brightness)))
                .overlay {
                    Circle().fill(Color(color)).stroke(.white, lineWidth: 3)
                        .frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.6), radius: 1.5)
                        .offset(x: cos(hue * 2 * .pi) * saturation * side / 2, y: sin(hue * 2 * .pi) * saturation * side / 2)
                }
                .frame(width: side, height: side)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let x = drag.location.x / side * 2 - 1, y = drag.location.y / side * 2 - 1
                    hue = (atan2(y, x) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
                    saturation = min(1, hypot(x, y))
                    if brightness < 0.05 { brightness = 0.8 } // otherwise black stays black
                    publish()
                })
                .accessibilityLabel(L("Цветовой круг"))
                .accessibilityValue(color.hexString)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Яркость")).font(.callout).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { brightness }, set: { brightness = $0; publish() }), in: 0...1)
                        .accessibilityLabel(L("Яркость"))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Код цвета")).font(.callout).foregroundStyle(.secondary)
                    TextField("#RRGGBB", text: Binding(get: { hex }, set: { text in
                        hex = text
                        if let typed = RGBA(hexString: text) { read(typed); color = typed }
                    }))
                    .textFieldStyle(.roundedBorder).monospaced()
                }
            }
            .frame(width: 150)
        }
        .onAppear { read(color); hex = color.hexString }
    }

    private func read(_ c: RGBA) {
        let ns = c.nsColor
        if ns.saturationComponent > 0 { hue = ns.hueComponent }
        saturation = ns.saturationComponent
        brightness = ns.brightnessComponent
    }

    private func publish() {
        color = RGBA(NSColor(colorSpace: .sRGB, hue: hue, saturation: saturation, brightness: brightness, alpha: 1))
        hex = color.hexString
    }
}

extension Color {
    init(_ c: RGBA) { self.init(nsColor: c.nsColor) }
}
