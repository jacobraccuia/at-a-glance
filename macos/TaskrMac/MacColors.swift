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

    static let clear = MacColors(
        bg: Color(red: 0.953, green: 0.969, blue: 0.988),
        surface: .white,
        ink: Color(red: 0.118, green: 0.141, blue: 0.188),
        muted: Color(red: 0.365, green: 0.420, blue: 0.502),
        accent: Color(red: 0.184, green: 0.357, blue: 0.827),
        border: Color(red: 0.835, green: 0.871, blue: 0.918),
        success: Color(red: 0.32, green: 0.68, blue: 0.48),
        danger: Color(red: 0.753, green: 0.224, blue: 0.169)
    )
    static let warm = MacColors(
        bg: Color(red: 0.984, green: 0.965, blue: 0.937),
        surface: Color(red: 1, green: 0.992, blue: 0.976),
        ink: Color(red: 0.173, green: 0.149, blue: 0.122),
        muted: Color(red: 0.478, green: 0.427, blue: 0.376),
        accent: Color(red: 0.055, green: 0.486, blue: 0.420),
        border: Color(red: 0.918, green: 0.875, blue: 0.824),
        success: Color(red: 0.32, green: 0.68, blue: 0.48),
        danger: Color(red: 0.753, green: 0.224, blue: 0.169)
    )
    static let dusk = MacColors(
        bg: Color(red: 0.957, green: 0.949, blue: 0.973),
        surface: Color(red: 1, green: 0.988, blue: 1),
        ink: Color(red: 0.149, green: 0.141, blue: 0.227),
        muted: Color(red: 0.427, green: 0.408, blue: 0.502),
        accent: Color(red: 0.353, green: 0.275, blue: 0.784),
        border: Color(red: 0.878, green: 0.859, blue: 0.918),
        success: Color(red: 0.32, green: 0.68, blue: 0.48),
        danger: Color(red: 0.753, green: 0.224, blue: 0.169)
    )

    static func resolve(_ look: String, now: Date = Date()) -> MacColors {
        switch resolvedId(look, now: now) {
        case "warm": return .warm
        case "dusk": return .dusk
        default: return .clear
        }
    }

    /// Same wash the phone uses when a bucket is selected.
    func tinted(with hex: String) -> MacColors {
        guard let rgb = Self.components(hex) else { return self }
        var copy = self
        copy.accent = Self.readable(rgb)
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

    private static func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), towardB: Double) -> Color {
        Color(
            red: a.0 + (b.0 - a.0) * towardB,
            green: a.1 + (b.1 - a.1) * towardB,
            blue: a.2 + (b.2 - a.2) * towardB
        )
    }

    private static func readable(_ rgb: (Double, Double, Double)) -> Color {
        let lum = 0.2126 * rgb.0 + 0.7152 * rgb.1 + 0.0722 * rgb.2
        if lum > 0.62 { return mix(rgb, (0.12, 0.12, 0.14), towardB: 0.45) }
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }

    private static func resolvedId(_ look: String, now: Date) -> String {
        if look == "clear" || look == "warm" || look == "dusk" { return look }
        let hour = Calendar.current.component(.hour, from: now)
        if hour >= 5 && hour < 11 { return "warm" }
        if hour >= 11 && hour < 17 { return "clear" }
        return "dusk"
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
            .foregroundStyle(.white)
            .padding(.vertical, 6)
            .padding(.horizontal, 14)
            .background(
                palette.accent.opacity(configuration.isPressed ? 0.8 : 1),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}
