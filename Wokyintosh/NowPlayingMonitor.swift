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

    private func runAppleScript(_ source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let result = script.executeAndReturnError(&error)
        if error != nil { return nil }
        return result.stringValue
    }

    private func spotifySnapshot() -> NowPlayingData? {
        let script = """
        tell application "Spotify"
            if player state is playing or player state is paused then
                set t to name of current track
                set a to artist of current track
                set d to duration of current track / 1000
                set p to player position
                set s to player state as text
                try
                    set u to artwork url of current track
                on error
                    set u to ""
                end try
                return t & "|||RD|||" & a & "|||RD|||" & d & "|||RD|||" & p & "|||RD|||" & s & "|||RD|||" & u
            end if
        end tell
        return ""
        """

        guard let result = runAppleScript(script), !result.isEmpty else { return nil }
        let parts = result.components(separatedBy: "|||RD|||")
        guard parts.count == 6 else { return nil }

        return NowPlayingData(
            playing: true,
            app: "Spotify",
            track: parts[0],
            artist: parts[1],
            duration: Double(parts[2]) ?? 0,
            position: Double(parts[3]) ?? 0,
            state: parts[4],
            artworkURL: parts[5]
        )
    }

    private func musicSnapshot() -> NowPlayingData? {
        let script = """
        tell application "Music"
            if player state is playing or player state is paused then
                set t to name of current track
                set a to artist of current track
                set d to duration of current track
                set p to player position
                set s to player state as text
                return t & "|||RD|||" & a & "|||RD|||" & d & "|||RD|||" & p & "|||RD|||" & s
            end if
        end tell
        return ""
        """

        guard let result = runAppleScript(script), !result.isEmpty else { return nil }
        let parts = result.components(separatedBy: "|||RD|||")
        guard parts.count == 5 else { return nil }

        let track = parts[0]
        let artist = parts[1]

        return NowPlayingData(
            playing: true,
            app: "Music",
            track: track,
            artist: artist,
            duration: Double(parts[2]) ?? 0,
            position: Double(parts[3]) ?? 0,
            state: parts[4],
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
