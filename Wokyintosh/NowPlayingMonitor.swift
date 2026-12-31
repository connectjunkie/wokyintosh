import AppKit
import Foundation

struct NowPlayingData: Codable {
    let playing: Bool
    let app: String
    let track: String
    let artist: String
    let duration: Double
    let position: Double
    let state: String
    let artworkURL: String

    enum CodingKeys: String, CodingKey {
        case playing, app, track, artist, duration, position, state
        case artworkURL = "artwork_url"
    }

    static let empty = NowPlayingData(
        playing: false, app: "", track: "", artist: "",
        duration: 0, position: 0, state: "stopped", artworkURL: ""
    )
}

/// Reads the current track from Spotify or Music via AppleScript.
///
/// Threading: all AppleScript execution and all mutable state below `queue`
/// live on one serial queue, so polls never overlap and the caches are never
/// touched concurrently. `inFlight` is main-thread only.
final class NowPlayingMonitor {
    private let queue = DispatchQueue(label: "wokyintosh.nowplaying", qos: .utility)
    private var inFlight = false

    // --- Accessed only on `queue` ---
    private var scripts: [String: NSAppleScript] = [:]
    private var artworkCache: [String: String] = [:]
    private var artworkInFlight: Set<String> = []
    private var artworkFailedAt: [String: Date] = [:]
    private static let artworkRetryInterval: TimeInterval = 30
    private static let artworkCacheLimit = 200

    /// Delivers a snapshot on the main thread. If the previous poll has not
    /// finished yet (e.g. a player app is slow to answer), this call is skipped.
    func snapshot(completion: @escaping (NowPlayingData) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !inFlight else { return }
        inFlight = true

        queue.async { [weak self] in
            let data = self?.readSnapshot() ?? .empty
            DispatchQueue.main.async {
                self?.inFlight = false
                completion(data)
            }
        }
    }

    private func readSnapshot() -> NowPlayingData {
        if isRunning(bundleID: "com.spotify.client"),
           let spotify = spotifySnapshot() {
            return spotify
        }

        if isRunning(bundleID: "com.apple.Music"),
           let music = musicSnapshot() {
            return music
        }

        return .empty
    }

    private func isRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Runs a script, reusing its compiled form across polls. Returns nil on any
    /// error (including the `with timeout` limit being hit).
    private func runAppleScript(_ key: String, _ source: String) -> NSAppleEventDescriptor? {
        let script = scripts[key] ?? NSAppleScript(source: source)
        guard let script else { return nil }

        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if error != nil {
            scripts[key] = nil // recompile next time, e.g. after the app is reinstalled
            return nil
        }
        scripts[key] = script
        return result
    }

    /// Scripts return an AppleScript list rather than a delimited string, so
    /// numbers arrive as numbers and are never formatted with the user's
    /// locale decimal separator (which broke parsing in e.g. "123,45" locales).
    private func spotifySnapshot() -> NowPlayingData? {
        let script = """
        with timeout of 3 seconds
            tell application "Spotify"
                if player state is playing or player state is paused then
                    set u to ""
                    try
                        set u to artwork url of current track
                    end try
                    return {name of current track, artist of current track, (duration of current track) / 1000, player position, player state as text, u}
                end if
            end tell
        end timeout
        return {}
        """

        guard let list = runAppleScript("spotify", script), list.numberOfItems == 6 else { return nil }

        return NowPlayingData(
            playing: true,
            app: "Spotify",
            track: list.atIndex(1)?.stringValue ?? "",
            artist: list.atIndex(2)?.stringValue ?? "",
            duration: list.atIndex(3)?.doubleValue ?? 0,
            position: list.atIndex(4)?.doubleValue ?? 0,
            state: list.atIndex(5)?.stringValue ?? "",
            artworkURL: list.atIndex(6)?.stringValue ?? ""
        )
    }

    private func musicSnapshot() -> NowPlayingData? {
        let script = """
        with timeout of 3 seconds
            tell application "Music"
                if player state is playing or player state is paused then
                    return {name of current track, artist of current track, duration of current track, player position, player state as text}
                end if
            end tell
        end timeout
        return {}
        """

        guard let list = runAppleScript("music", script), list.numberOfItems == 5 else { return nil }

        let track = list.atIndex(1)?.stringValue ?? ""
        let artist = list.atIndex(2)?.stringValue ?? ""

        return NowPlayingData(
            playing: true,
            app: "Music",
            track: track,
            artist: artist,
            duration: list.atIndex(3)?.doubleValue ?? 0,
            position: list.atIndex(4)?.doubleValue ?? 0,
            state: list.atIndex(5)?.stringValue ?? "",
            artworkURL: artworkURL(track: track, artist: artist)
        )
    }

    /// Non-blocking artwork lookup. On a cache miss this starts a background
    /// request and returns "" immediately; the next poll picks up the result.
    /// Network failures are retried after a short back-off instead of being
    /// cached forever; a successful search with no match is cached as "".
    private func artworkURL(track: String, artist: String) -> String {
        let key = "\(artist.lowercased())|\(track.lowercased())"
        if let cached = artworkCache[key] { return cached }
        if artworkInFlight.contains(key) { return "" }
        if let failed = artworkFailedAt[key],
           Date().timeIntervalSince(failed) < Self.artworkRetryInterval { return "" }

        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(track)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = components.url else { return "" }

        artworkInFlight.insert(key)
        var request = URLRequest(url: url)
        request.timeoutInterval = 10

        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            // nil = request failed (retry later); "" = no match (cache it).
            var found: String?
            if error == nil,
               let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let results = json["results"] as? [[String: Any]] {
                found = (results.first?["artworkUrl100"] as? String)?
                    .replacingOccurrences(of: "100x100bb", with: "600x600bb") ?? ""
            }

            self?.queue.async {
                guard let self else { return }
                self.artworkInFlight.remove(key)
                if let found {
                    if self.artworkCache.count >= Self.artworkCacheLimit {
                        self.artworkCache.removeAll()
                    }
                    self.artworkCache[key] = found
                    self.artworkFailedAt[key] = nil
                } else {
                    self.artworkFailedAt[key] = Date()
                }
            }
        }.resume()

        return ""
    }
}
