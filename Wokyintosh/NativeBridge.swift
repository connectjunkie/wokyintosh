import Foundation
import WebKit

final class NativeBridge {
    private weak var webView: WKWebView?
    private let systemMonitor = SystemMonitor()
    private let nowPlaying = NowPlayingMonitor()
    private let xcode = XcodeMonitor()
    private let weather = WeatherService()

    private var systemTimer: Timer?
    private var musicTimer: Timer?
    private var xcodeTimer: Timer?
    private var weatherTimer: Timer?

    /// While weather is offline (e.g. launched at login before Wi-Fi is up),
    /// retry sooner than the regular 10-minute refresh, backing off 30s → 10min.
    private static let weatherRetryMin: TimeInterval = 30
    private static let weatherRetryMax: TimeInterval = 600
    private var weatherRetryDelay = NativeBridge.weatherRetryMin
    private var weatherRetry: DispatchWorkItem?

    /// Last script sent per JS function, main thread only. See `replay()`.
    private var lastScripts: [String: String] = [:]

    init(webView: WKWebView) {
        self.webView = webView
    }

    func start() {
        pushSystem()
        pushXcode()
        pushNowPlaying()
        pushWeather()

        systemTimer = repeating(every: 2.2) { [weak self] in self?.pushSystem() }
        musicTimer = repeating(every: 1.8) { [weak self] in self?.pushNowPlaying() }
        xcodeTimer = repeating(every: 1) { [weak self] in self?.pushXcode() }
        weatherTimer = repeating(every: 600) { [weak self] in self?.pushWeather() }
    }

    func stop() {
        systemTimer?.invalidate()
        musicTimer?.invalidate()
        xcodeTimer?.invalidate()
        weatherTimer?.invalidate()
        weatherRetry?.cancel()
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

    private func pushXcode() {
        xcode.snapshot { [weak self] data in
            self?.send(function: "window.WokyintoshNative.updateXcode", payload: data)
        }
    }

    private func pushNowPlaying() {
        // The Xcode card replaces the music card, so don't poll the players.
        guard !XcodeMonitor.isXcodeRunning else { return }
        nowPlaying.snapshot { [weak self] data in
            self?.send(function: "window.WokyintoshNative.updateNowPlaying", payload: data)
        }
    }

    private func pushWeather() {
        weather.current { [weak self] data in
            guard let self else { return }
            self.send(function: "window.WokyintoshNative.updateWeather", payload: data)
            self.scheduleWeatherRetry(offline: data.weatherCode == -1)
        }
    }

    private func scheduleWeatherRetry(offline: Bool) {
        weatherRetry?.cancel()
        weatherRetry = nil
        guard offline else {
            weatherRetryDelay = Self.weatherRetryMin
            return
        }

        let retry = DispatchWorkItem { [weak self] in self?.pushWeather() }
        weatherRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + weatherRetryDelay, execute: retry)
        weatherRetryDelay = min(weatherRetryDelay * 2, Self.weatherRetryMax)
    }

    private func send<T: Encodable>(function: String, payload: T) {
        guard let json = encode(payload) else { return }
        let script = "\(function)(\(json));"
        DispatchQueue.main.async { [weak self] in
            self?.lastScripts[function] = script
            self?.webView?.evaluateJavaScript(script, completionHandler: nil)
        }
    }

    /// Re-sends the most recent payload of every kind. Called when the page
    /// has been reloaded (e.g. after WebKit's content process crashed) so it
    /// doesn't sit on placeholders until the next poll.
    func replay() {
        dispatchPrecondition(condition: .onQueue(.main))
        for script in lastScripts.values {
            webView?.evaluateJavaScript(script, completionHandler: nil)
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
