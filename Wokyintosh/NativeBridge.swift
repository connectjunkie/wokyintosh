import Foundation
import WebKit

final class NativeBridge {
    private weak var webView: WKWebView?
    private let systemMonitor = SystemMonitor()
    private let nowPlaying = NowPlayingMonitor()
    private let weather = WeatherService()

    private var systemTimer: Timer?
    private var musicTimer: Timer?
    private var weatherTimer: Timer?

    init(webView: WKWebView) {
        self.webView = webView
    }

    func start() {
        pushSystem()
        pushNowPlaying()
        pushWeather()

        systemTimer = repeating(every: 2.2) { [weak self] in self?.pushSystem() }
        musicTimer = repeating(every: 1.8) { [weak self] in self?.pushNowPlaying() }
        weatherTimer = repeating(every: 600) { [weak self] in self?.pushWeather() }
    }

    func stop() {
        systemTimer?.invalidate()
        musicTimer?.invalidate()
        weatherTimer?.invalidate()
    }

    /// A timer on the main run loop in `.common` mode, so it keeps firing
    /// during window drags and other event-tracking loops.
    private func repeating(every interval: TimeInterval, _ action: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in action() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func pushSystem() {
        let data = systemMonitor.snapshot()
        send(function: "window.WokyintoshNative.updateSystem", payload: data)
    }

    private func pushNowPlaying() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let data = self?.nowPlaying.snapshot() ?? NowPlayingData.empty
            self?.send(function: "window.WokyintoshNative.updateNowPlaying", payload: data)
        }
    }

    private func pushWeather() {
        weather.current { [weak self] data in
            self?.send(function: "window.WokyintoshNative.updateWeather", payload: data)
        }
    }

    private func send<T: Encodable>(function: String, payload: T) {
        guard let json = encode(payload) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("\(function)(\(json));", completionHandler: nil)
        }
    }

    private func encode<T: Encodable>(_ value: T) -> String? {
        let encoder = JSONEncoder()
        guard
            let data = try? encoder.encode(value),
            let string = String(data: data, encoding: .utf8)
        else { return nil }
        return string
    }
}
