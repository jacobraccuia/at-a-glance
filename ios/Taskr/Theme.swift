import SwiftUI

enum PaletteChoice: String, CaseIterable, Identifiable {
    case auto, night, clear, warm, dusk
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Auto (moving sky)"
        case .night: return "Night"
        case .clear: return "Clear"
        case .warm: return "Warm"
        case .dusk: return "Dusk"
        }
    }
}


struct Palette {
    var bgTop: Color
    var bg: Color
    var surface: Color
    var ink: Color
    var muted: Color
    var accent: Color
    var accentSoft: Color
    var border: Color
    var danger: Color
    /// Check and sparkles when a task is finished. Stays green when a bucket tints the screen.
    var success: Color
    /// Dark sky: light text, dark cards.
    var isDark: Bool = false
    /// Text and icons drawn on an accent fill.
    var onAccent: Color = .white
    /// Day and time pills. Never alarm red.
    var amber = Color(red: 0.66, green: 0.42, blue: 0.11)
    /// Important pill.
    var lilac = Color(red: 0.54, green: 0.32, blue: 0.69)
    /// Quiet fill for plain pills and round header buttons.
    var chip = Color.black.opacity(0.055)
    /// How much of the night stars show. Clouds and rain dim them.
    var stars: Double = 1

    static let clear = Palette(
        bgTop: Color(red: 0.835, green: 0.906, blue: 1),
        bg: Color(red: 0.953, green: 0.969, blue: 0.988),
        surface: .white,
        ink: Color(red: 0.118, green: 0.141, blue: 0.188),
        muted: Color(red: 0.365, green: 0.420, blue: 0.502),
        accent: Color(red: 0.31, green: 0.435, blue: 0.812),
        accentSoft: Color(red: 0.906, green: 0.937, blue: 1),
        border: Color(red: 0.835, green: 0.871, blue: 0.918),
        danger: Color(red: 0.753, green: 0.224, blue: 0.169),
        success: Color(red: 0.32, green: 0.68, blue: 0.48)
    )
    static let warm = Palette(
        bgTop: Color(red: 1, green: 0.843, blue: 0.682),
        bg: Color(red: 0.984, green: 0.965, blue: 0.937),
        surface: Color(red: 1, green: 0.992, blue: 0.976),
        ink: Color(red: 0.173, green: 0.149, blue: 0.122),
        muted: Color(red: 0.478, green: 0.427, blue: 0.376),
        accent: Color(red: 0.184, green: 0.541, blue: 0.471),
        accentSoft: Color(red: 0.898, green: 0.961, blue: 0.945),
        border: Color(red: 0.918, green: 0.875, blue: 0.824),
        danger: Color(red: 0.753, green: 0.224, blue: 0.169),
        success: Color(red: 0.32, green: 0.68, blue: 0.48)
    )
    static let dusk = Palette(
        bgTop: Color(red: 0.804, green: 0.792, blue: 0.961),
        bg: Color(red: 0.957, green: 0.949, blue: 0.973),
        surface: Color(red: 1, green: 0.988, blue: 1),
        ink: Color(red: 0.149, green: 0.141, blue: 0.227),
        muted: Color(red: 0.427, green: 0.408, blue: 0.502),
        accent: Color(red: 0.42, green: 0.357, blue: 0.784),
        accentSoft: Color(red: 0.933, green: 0.914, blue: 1),
        border: Color(red: 0.878, green: 0.859, blue: 0.918),
        danger: Color(red: 0.753, green: 0.224, blue: 0.169),
        success: Color(red: 0.32, green: 0.68, blue: 0.48)
    )

    /// Builds a whole palette from a sky: two background colors and an accent.
    static func sky(top: (Double, Double, Double), bottom: (Double, Double, Double), accent: (Double, Double, Double), light: Bool) -> Palette {
        func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> Color {
            BucketColor.mix(a, b, towardB: t)
        }
        if light {
            return Palette(
                bgTop: Color(rgb: top),
                bg: Color(rgb: bottom),
                surface: mix(bottom, (1, 1, 1), 0.84),
                ink: Color(red: 0.133, green: 0.137, blue: 0.18),
                muted: Color(red: 0.133, green: 0.137, blue: 0.18).opacity(0.68),
                accent: Color(rgb: accent),
                accentSoft: mix(accent, (1, 1, 1), 0.86),
                border: mix(bottom, (0, 0, 0), 0.12),
                danger: Color(red: 0.706, green: 0.314, blue: 0.361),
                success: Color(red: 0.247, green: 0.604, blue: 0.42),
                isDark: false,
                onAccent: .white
            )
        }
        return Palette(
            bgTop: Color(rgb: top),
            bg: Color(rgb: bottom),
            surface: mix(bottom, (1, 1, 1), 0.115),
            ink: Color(red: 0.945, green: 0.949, blue: 0.973),
            muted: Color(red: 0.886, green: 0.898, blue: 0.973).opacity(0.74),
            accent: Color(rgb: accent),
            accentSoft: mix(bottom, accent, 0.16),
            border: mix(bottom, (1, 1, 1), 0.16),
            danger: Color(red: 0.941, green: 0.639, blue: 0.682),
            success: Color(red: 0.549, green: 0.851, blue: 0.671),
            isDark: true,
            onAccent: Color(red: 0.082, green: 0.086, blue: 0.165),
            amber: Color(red: 0.89, green: 0.749, blue: 0.549),
            lilac: Color(red: 0.812, green: 0.682, blue: 0.902),
            chip: Color.white.opacity(0.1)
        )
    }

    /// A fixed soft indigo night.
    static let night = Palette.sky(top: Sky.rgb("#0e0f1c"), bottom: Sky.rgb("#17172b"), accent: Sky.rgb("#a8b6e2"), light: false)

    static func resolve(_ choice: PaletteChoice, style: SkyStyle = .dark, systemDark: Bool = true, now: Date = Date(), weather: SkyWeather = .clear) -> Palette {
        switch choice {
        case .auto:
            let sky = Sky.at(style, systemDark: systemDark, now: now, weather: weather)
            var palette = Palette.sky(top: sky.top, bottom: sky.bottom, accent: sky.accent, light: sky.light)
            palette.stars = sky.stars
            return palette
        case .night: return .night
        case .clear: return .clear
        case .warm: return .warm
        case .dusk: return .dusk
        }
    }
}

enum BucketColor {
    static func components(_ hex: String) -> (Double, Double, Double)? {
        var raw = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("#") { raw.removeFirst() }
        guard raw.count == 6, let value = Int(raw, radix: 16) else { return nil }
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }

    static func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), towardB: Double) -> Color {
        Color(
            red: a.0 + (b.0 - a.0) * towardB,
            green: a.1 + (b.1 - a.1) * towardB,
            blue: a.2 + (b.2 - a.2) * towardB
        )
    }

    static func readable(_ rgb: (Double, Double, Double)) -> Color {
        let lum = 0.2126 * rgb.0 + 0.7152 * rgb.1 + 0.0722 * rgb.2
        if lum > 0.62 { return mix(rgb, (0.12, 0.12, 0.14), towardB: 0.45) }
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
}

extension Palette {
    /// Wash the screen with a bucket color. Light colors get darkened so buttons stay readable.
    /// On a dark sky only the accent takes the bucket color, lifted so it reads on dark.
    func tinted(with hex: String) -> Palette {
        guard let rgb = BucketColor.components(hex) else { return self }
        var copy = self
        if isDark {
            copy.accent = BucketColor.mix(rgb, (1, 1, 1), towardB: 0.3)
            copy.accentSoft = accentSoft
            return copy
        }
        copy.accent = BucketColor.readable(rgb)
        copy.accentSoft = BucketColor.mix(rgb, (1, 1, 1), towardB: 0.82)
        copy.bgTop = BucketColor.mix(rgb, (1, 1, 1), towardB: 0.5)
        copy.bg = BucketColor.mix(rgb, (0.97, 0.97, 0.98), towardB: 0.88)
        return copy
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.clear
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// Filled accent button with readable text. Use this instead of `.borderedProminent`,
/// which can pick up the inherited ink color and draw black text on the accent fill.
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.onAccent)
            .padding(.vertical, 9)
            .padding(.horizontal, 16)
            .background(
                palette.accent.opacity(configuration.isPressed ? 0.8 : 1),
                in: Capsule()
            )
            .opacity(isEnabled ? 1 : 0.5)
    }
}
