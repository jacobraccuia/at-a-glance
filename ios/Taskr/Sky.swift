import SwiftUI

/// The moving sky behind Taskr when the look is Auto.
///
/// Each style is a loop of stops around the clock: minute of day, top color,
/// bottom color, whether the stop is light (dark text), and the accent.
/// Colors blend at an even pace between stops, so the sky is always moving a
/// little and never holds still and then jumps.
///
/// Same stops as web/src/theme/sky.ts and macos/TaskrMac/Sky.swift.
/// Change all three together.
enum SkyStyle: String, CaseIterable, Identifiable {
    case dark, light, daynight, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dark: return "Always dark"
        case .light: return "Always light"
        case .daynight: return "Day and night"
        case .system: return "Match device"
        }
    }
}

struct SkyColors: Equatable {
    var top: (Double, Double, Double)
    var bottom: (Double, Double, Double)
    var accent: (Double, Double, Double)
    var light: Bool

    static func == (a: SkyColors, b: SkyColors) -> Bool {
        a.top == b.top && a.bottom == b.bottom && a.accent == b.accent && a.light == b.light
    }
}

enum Sky {
    private typealias Stop = (minute: Double, top: String, bottom: String, light: Bool, accent: String)

    private static let dark: [Stop] = [
        (0, "#10111f", "#1a1930", false, "#a8b6e2"),
        (180, "#16132a", "#221b36", false, "#bcaee0"),
        (360, "#1b1a2e", "#272438", false, "#d0b4cf"),
        (540, "#111a26", "#18243a", false, "#9fbcdc"),
        (720, "#111c24", "#182833", false, "#98c6c4"),
        (900, "#141a2a", "#1e2338", false, "#a8b6e2"),
        (1080, "#1e1626", "#291d32", false, "#d6aab8"),
        (1260, "#141428", "#1d1b33", false, "#b8b0e6"),
        (1440, "#10111f", "#1a1930", false, "#a8b6e2"),
    ]

    private static let light: [Stop] = [
        (0, "#e4e3f0", "#f3f2f8", true, "#7c70bd"),
        (240, "#e8e1ee", "#f4f0f5", true, "#8f6fa8"),
        (420, "#efe4da", "#f7f2ed", true, "#a8775a"),
        (600, "#ece8dc", "#f7f6f0", true, "#5f8a80"),
        (780, "#e1e8f1", "#f3f6f9", true, "#6a83c4"),
        (960, "#e4e2ef", "#f4f3f8", true, "#7c70bd"),
        (1140, "#ecdfe0", "#f5eeee", true, "#a06f80"),
        (1320, "#e2e1ee", "#f3f2f8", true, "#7c70bd"),
        (1440, "#e4e3f0", "#f3f2f8", true, "#7c70bd"),
    ]

    /// Dark at night, light by day, with a short switch at 6:15 AM and 6:45 PM.
    private static let dayNight: [Stop] = [
        (0, "#10111f", "#1a1930", false, "#a8b6e2"),
        (120, "#111626", "#1a2034", false, "#a3bcd9"),
        (240, "#16132a", "#221b36", false, "#bcaee0"),
        (375, "#1d1a33", "#2a2440", false, "#c7b2dc"),
        (390, "#e9ded6", "#f4eee9", true, "#a8775a"),
        (540, "#efe4d4", "#f7f3ed", true, "#5f8a80"),
        (660, "#e1e8f2", "#f2f5f9", true, "#6a83c4"),
        (780, "#dfe5ef", "#f3f4f8", true, "#6a83c4"),
        (900, "#e4e2ef", "#f4f3f8", true, "#7c70bd"),
        (1020, "#e8dcdc", "#f3eded", true, "#a06f80"),
        (1125, "#e0d4d9", "#ebe2e7", true, "#966478"),
        (1140, "#26243e", "#1f1d35", false, "#c4b0ec"),
        (1320, "#15152a", "#1b1a2f", false, "#b2b0e4"),
        (1440, "#10111f", "#1a1930", false, "#a8b6e2"),
    ]

    static func at(_ style: SkyStyle, systemDark: Bool, now: Date = Date()) -> SkyColors {
        let stops: [Stop]
        switch style {
        case .dark: stops = dark
        case .light: stops = light
        case .daynight: stops = dayNight
        case .system: stops = systemDark ? dark : light
        }
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: now)
        let minute = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60
        var i = 0
        while i < stops.count - 2 && stops[i + 1].minute <= minute { i += 1 }
        let a = stops[i]
        let b = stops[i + 1]
        let t = min(1, max(0, (minute - a.minute) / (b.minute - a.minute)))
        return SkyColors(
            top: blend(a.top, b.top, t),
            bottom: blend(a.bottom, b.bottom, t),
            accent: blend(a.accent, b.accent, t),
            light: t < 0.5 ? a.light : b.light
        )
    }

    static func rgb(_ hex: String) -> (Double, Double, Double) {
        var raw = hex
        if raw.hasPrefix("#") { raw.removeFirst() }
        let value = Int(raw, radix: 16) ?? 0
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    private static func blend(_ a: String, _ b: String, _ t: Double) -> (Double, Double, Double) {
        let x = rgb(a)
        let y = rgb(b)
        return (x.0 + (y.0 - x.0) * t, x.1 + (y.1 - x.1) * t, x.2 + (y.2 - x.2) * t)
    }
}

extension Color {
    init(rgb: (Double, Double, Double)) {
        self.init(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
}

/// A look choice as it is saved on the account: auto (moving sky, always dark),
/// auto-light, auto-daynight, auto-system, or a fixed night, clear, warm, dusk.
enum LookCode {
    static let all = ["auto", "auto-light", "auto-daynight", "auto-system", "night", "clear", "warm", "dusk"]

    static func skyStyle(_ look: String) -> SkyStyle? {
        switch look {
        case "auto": return .dark
        case "auto-light": return .light
        case "auto-daynight": return .daynight
        case "auto-system": return .system
        default: return nil
        }
    }

    static func code(for style: SkyStyle) -> String {
        style == .dark ? "auto" : "auto-\(style.rawValue)"
    }
}
