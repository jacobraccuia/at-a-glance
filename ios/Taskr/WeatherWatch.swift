import CoreLocation
import Foundation

/// Looks up the local weather for the Auto sky, at most every 30 minutes.
///
/// Uses the device's rough location (about a kilometer) and Open-Meteo, which
/// needs no key. Nothing is sent to Taskr's server. Off, denied or offline
/// means a plain sky.
///
/// Same file as macos/TaskrMac/WeatherWatch.swift. Change both together.
@MainActor
final class WeatherWatch: NSObject, CLLocationManagerDelegate {
    static let enabledKey = "taskr.weatherSky"
    private static let cacheKind = "taskr.weatherNow.kind"
    private static let cacheAt = "taskr.weatherNow.at"
    private static let stale: TimeInterval = 30 * 60

    /// Called on the main actor when the weather kind changes.
    var onChange: (SkyWeather) -> Void = { _ in }

    private let manager = CLLocationManager()
    private var fetching = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// The weather to draw now. Clear when off, unknown or more than three hours old.
    static var current: SkyWeather {
        guard enabled,
              let raw = UserDefaults.standard.string(forKey: cacheKind),
              let kind = SkyWeather(rawValue: raw) else { return .clear }
        let at = UserDefaults.standard.double(forKey: cacheAt)
        return Date().timeIntervalSince1970 - at > 3 * 60 * 60 ? .clear : kind
    }

    /// Looks again when the last look is stale. The first time, this asks for location.
    func refresh(force: Bool = false) {
        guard Self.enabled, !fetching else { return }
        let at = UserDefaults.standard.double(forKey: Self.cacheAt)
        if !force, Date().timeIntervalSince1970 - at < Self.stale { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            return
        default:
            fetching = true
            manager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .notDetermined, .denied, .restricted: return
            default: self.refresh(force: true)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let spot = locations.last?.coordinate else { return }
        Task { @MainActor in await self.lookUp(spot) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.fetching = false }
    }

    private func lookUp(_ spot: CLLocationCoordinate2D) async {
        defer { fetching = false }
        let lat = String(format: "%.2f", spot.latitude)
        let lon = String(format: "%.2f", spot.longitude)
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=weather_code,cloud_cover") else { return }
        struct Reply: Decodable {
            struct Now: Decodable {
                let weather_code: Int?
                let cloud_cover: Double?
            }
            let current: Now?
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let reply = try? JSONDecoder().decode(Reply.self, from: data),
              let code = reply.current?.weather_code else { return }
        let before = Self.current
        let kind = SkyWeather(code: code, cloudCover: reply.current?.cloud_cover ?? 0)
        UserDefaults.standard.set(kind.rawValue, forKey: Self.cacheKind)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.cacheAt)
        if kind != before { onChange(kind) }
    }
}
