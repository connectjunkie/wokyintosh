import CoreLocation
import Foundation

struct WeatherData: Codable {
    let temperature: Int
    let weatherCode: Int
    let location: String

    enum CodingKeys: String, CodingKey {
        case temperature
        case weatherCode = "weather_code"
        case location
    }
}

/// Resolves a location (CoreLocation, falling back to IP geolocation) and
/// fetches current weather from Open-Meteo.
///
/// Threading: `current(completion:)` and the CLLocationManager delegate
/// callbacks all run on the main thread, which is what guards `completion`
/// and `locationClaimed`.
final class WeatherService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var completion: ((WeatherData) -> Void)?
    /// Set once a location source (GPS or IP) has been chosen for the current
    /// request, so a late GPS fix, the timeout and an auth change can't each
    /// start their own lookup.
    private var locationClaimed = false
    private var timeoutWorkItem: DispatchWorkItem?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// Starts a weather lookup. Ignored if one is already in flight.
    func current(completion: @escaping (WeatherData) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard self.completion == nil else { return }
        self.completion = completion
        locationClaimed = false

        switch manager.authorizationStatus {
        case .denied, .restricted:
            fallbackToIP()
            return
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        default:
            break
        }
        manager.requestLocation()

        let timeout = DispatchWorkItem { [weak self] in
            self?.fallbackToIP()
        }
        timeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: timeout)
    }

    /// Returns true exactly once per request: for whichever location source
    /// gets there first.
    private func claimLocation() -> Bool {
        guard completion != nil, !locationClaimed else { return false }
        locationClaimed = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        return true
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else {
            fallbackToIP()
            return
        }
        guard claimLocation() else { return }

        let geocoder = CLGeocoder()
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            let name = placemarks?.first?.locality
                ?? placemarks?.first?.subAdministrativeArea
                ?? placemarks?.first?.administrativeArea
                ?? "LOCAL"
            self?.fetchWeather(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                locationName: name
            )
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        fallbackToIP()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Also fires once at startup, before any request; claimLocation()
        // ignores that case because no completion is pending.
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            fallbackToIP()
        }
    }

    private func fallbackToIP() {
        guard claimLocation() else { return }

        guard let url = URL(string: "https://ipwho.is/") else {
            finishOffline()
            return
        }

        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard
                let data,
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let lat = json["latitude"] as? Double,
                let lon = json["longitude"] as? Double
            else {
                self?.finishOffline()
                return
            }

            let name = (json["city"] as? String)
                ?? (json["region"] as? String)
                ?? "LOCAL"

            self?.fetchWeather(latitude: lat, longitude: lon, locationName: name)
        }.resume()
    }

    private func fetchWeather(latitude: Double, longitude: Double, locationName: String) {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "timezone", value: "auto")
        ]

        guard let url = c.url else {
            finishOffline()
            return
        }

        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard
                let data,
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let current = json["current"] as? [String: Any],
                let temp = current["temperature_2m"] as? Double,
                let code = current["weather_code"] as? Int
            else {
                self?.finishOffline()
                return
            }

            self?.finish(WeatherData(
                temperature: Int(temp.rounded()),
                weatherCode: code,
                location: locationName.uppercased()
            ))
        }.resume()
    }

    private func finishOffline() {
        finish(WeatherData(temperature: 0, weatherCode: -1, location: "LOCAL"))
    }

    private func finish(_ data: WeatherData) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let completion = self.completion else { return }
            self.completion = nil
            self.locationClaimed = false
            completion(data)
        }
    }
}
