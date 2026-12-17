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
    /// How much of the stars show. Clouds and rain hide them.
    var stars: Double = 1

    static func == (a: SkyColors, b: SkyColors) -> Bool {
        a.top == b.top && a.bottom == b.bottom && a.accent == b.accent && a.light == b.light && a.stars == b.stars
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

    static func at(_ style: SkyStyle, systemDark: Bool, now: Date = Date(), weather: SkyWeather = .clear) -> SkyColors {
        var sky = plain(style, systemDark: systemDark, now: now)
        let tint = weather.tint
        guard tint.amount > 0 else { return sky }
        let target = rgb(sky.light ? tint.light : tint.dark)
        sky.top = toward(sky.top, target, tint.amount)
        sky.bottom = toward(sky.bottom, target, tint.amount)
        sky.stars = tint.stars
        return sky
    }

    private static func toward(_ x: (Double, Double, Double), _ y: (Double, Double, Double), _ t: Double) -> (Double, Double, Double) {
        (x.0 + (y.0 - x.0) * t, x.1 + (y.1 - x.1) * t, x.2 + (y.2 - x.2) * t)
    }

    private static func plain(_ style: SkyStyle, systemDark: Bool, now: Date) -> SkyColors {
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

/// A light touch of the local weather on the Auto sky. Same kinds and tints as
/// web/src/theme/weather.ts. It only nudges the sky a few percent and dims the stars.
enum SkyWeather: String {
    case clear, cloudy, fog, rain, snow, storm

    struct Tint {
        let dark: String
        let light: String
        let amount: Double
        let stars: Double
    }

    var tint: Tint {
        switch self {
        case .clear: return Tint(dark: "#000000", light: "#ffffff", amount: 0, stars: 1)
        case .cloudy: return Tint(dark: "#5d6170", light: "#a3a7b2", amount: 0.1, stars: 0.35)
        case .fog: return Tint(dark: "#777b86", light: "#b4b7be", amount: 0.14, stars: 0)
        case .rain: return Tint(dark: "#2e4766", light: "#8ea3bd", amount: 0.12, stars: 0)
        case .snow: return Tint(dark: "#c9d3e3", light: "#ffffff", amount: 0.07, stars: 0.25)
        case .storm: return Tint(dark: "#120f22", light: "#6d6884", amount: 0.14, stars: 0)
        }
    }

    /// WMO weather code to a kind.
    init(code: Int, cloudCover: Double) {
        switch code {
        case 95...: self = .storm
        case 71...77, 85, 86: self = .snow
        case 51...67, 80...82: self = .rain
        case 45, 48: self = .fog
        case 3: self = .cloudy
        case 2 where cloudCover >= 60: self = .cloudy
        default: self = .clear
        }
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
