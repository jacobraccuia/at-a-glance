import SwiftUI

struct MacColors: Equatable {
    var bg: Color
    var surface: Color
    var ink: Color
    var muted: Color
    var accent: Color
    var border: Color
    var success: Color
    var danger: Color
    /// Top of the sky. The board draws a soft gradient from here down to bg.
    var bgTop: Color? = nil
    /// Dark sky: light text, dark cards.
    var isDark = false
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

    static let clear = MacColors(
        bg: Color(red: 0.953, green: 0.969, blue: 0.988),
        surface: .white,
        ink: Color(red: 0.118, green: 0.141, blue: 0.188),
        muted: Color(red: 0.365, green: 0.420, blue: 0.502),
        accent: Color(red: 0.31, green: 0.435, blue: 0.812),
        border: Color(red: 0.835, green: 0.871, blue: 0.918),
        success: Color(red: 0.32, green: 0.68, blue: 0.48),
        danger: Color(red: 0.753, green: 0.224, blue: 0.169)
    )
    static let warm = MacColors(
        bg: Color(red: 0.984, green: 0.965, blue: 0.937),
        surface: Color(red: 1, green: 0.992, blue: 0.976),
        ink: Color(red: 0.173, green: 0.149, blue: 0.122),
        muted: Color(red: 0.478, green: 0.427, blue: 0.376),
        accent: Color(red: 0.184, green: 0.541, blue: 0.471),
        border: Color(red: 0.918, green: 0.875, blue: 0.824),
        success: Color(red: 0.32, green: 0.68, blue: 0.48),
        danger: Color(red: 0.753, green: 0.224, blue: 0.169)
    )
    static let dusk = MacColors(
        bg: Color(red: 0.957, green: 0.949, blue: 0.973),
        surface: Color(red: 1, green: 0.988, blue: 1),
        ink: Color(red: 0.149, green: 0.141, blue: 0.227),
        muted: Color(red: 0.427, green: 0.408, blue: 0.502),
        accent: Color(red: 0.42, green: 0.357, blue: 0.784),
        border: Color(red: 0.878, green: 0.859, blue: 0.918),
        success: Color(red: 0.32, green: 0.68, blue: 0.48),
        danger: Color(red: 0.753, green: 0.224, blue: 0.169)
    )

    /// Builds a whole palette from a sky: two background colors and an accent.
    static func sky(top: (Double, Double, Double), bottom: (Double, Double, Double), accent: (Double, Double, Double), light: Bool) -> MacColors {
        if light {
            return MacColors(
                bg: Color(rgb: bottom),
                surface: mix(bottom, (1, 1, 1), towardB: 0.84),
                ink: Color(red: 0.133, green: 0.137, blue: 0.18),
                muted: Color(red: 0.133, green: 0.137, blue: 0.18).opacity(0.68),
                accent: Color(rgb: accent),
                border: mix(bottom, (0, 0, 0), towardB: 0.12),
                success: Color(red: 0.247, green: 0.604, blue: 0.42),
                danger: Color(red: 0.706, green: 0.314, blue: 0.361),
                bgTop: Color(rgb: top)
            )
        }
        return MacColors(
            bg: Color(rgb: bottom),
            surface: mix(bottom, (1, 1, 1), towardB: 0.115),
            ink: Color(red: 0.945, green: 0.949, blue: 0.973),
            muted: Color(red: 0.886, green: 0.898, blue: 0.973).opacity(0.74),
            accent: Color(rgb: accent),
            border: mix(bottom, (1, 1, 1), towardB: 0.16),
            success: Color(red: 0.549, green: 0.851, blue: 0.671),
            danger: Color(red: 0.941, green: 0.639, blue: 0.682),
            bgTop: Color(rgb: top),
            isDark: true,
            onAccent: Color(red: 0.082, green: 0.086, blue: 0.165),
            amber: Color(red: 0.89, green: 0.749, blue: 0.549),
            lilac: Color(red: 0.812, green: 0.682, blue: 0.902),
            chip: Color.white.opacity(0.1)
        )
    }

    /// A fixed soft indigo night.
    static let night = MacColors.sky(top: Sky.rgb("#0e0f1c"), bottom: Sky.rgb("#17172b"), accent: Sky.rgb("#a8b6e2"), light: false)

    /// auto, auto-light, auto-daynight and auto-system are the moving sky. The rest stay put.
    static func resolve(_ look: String, systemDark: Bool = true, now: Date = Date(), weather: SkyWeather = .clear) -> MacColors {
        if let style = LookCode.skyStyle(look) {
            let sky = Sky.at(style, systemDark: systemDark, now: now, weather: weather)
            var colors = MacColors.sky(top: sky.top, bottom: sky.bottom, accent: sky.accent, light: sky.light)
            colors.stars = sky.stars
            return colors
        }
        switch look {
        case "night": return .night
        case "warm": return .warm
        case "dusk": return .dusk
        default: return .clear
        }
    }

    /// Same wash the phone uses when a bucket is selected.
    func tinted(with hex: String) -> MacColors {
        guard let rgb = Self.components(hex) else { return self }
        var copy = self
        if isDark {
            // On a dark sky only the accent takes the bucket color, lifted so it reads.
            copy.accent = Self.mix(rgb, (1, 1, 1), towardB: 0.3)
            return copy
        }
        copy.accent = Self.readable(rgb)
        copy.bgTop = nil
        copy.bg = Self.mix(rgb, (0.97, 0.97, 0.98), towardB: 0.88)
        return copy
    }

    static func chip(hex: String?) -> (fill: Color, ink: Color)? {
        guard let hex, let rgb = components(hex) else { return nil }
        return (mix(rgb, (1, 1, 1), towardB: 0.72), readable(rgb))
    }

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

private struct MacColorsKey: EnvironmentKey {
    static let defaultValue = MacColors.clear
}

extension EnvironmentValues {
    var macColors: MacColors {
        get { self[MacColorsKey.self] }
        set { self[MacColorsKey.self] = newValue }
    }
}

extension Color {
    init?(hex: String?) {
        guard let hex, let rgb = MacColors.components(hex) else { return nil }
        self.init(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
}

/// Filled accent button with white text. Use this instead of `.borderedProminent`,
/// which can draw dark text on the accent fill.
struct MacAccentButtonStyle: ButtonStyle {
    @Environment(\.macColors) private var palette
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(palette.onAccent)
            .padding(.vertical, 6)
            .padding(.horizontal, 14)
            .background(
                palette.accent.opacity(configuration.isPressed ? 0.8 : 1),
                in: Capsule()
            )
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
    }
}
