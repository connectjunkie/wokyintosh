import AppKit
import ApplicationServices
import Foundation

struct XcodeResult: Codable {
    /// Xcode's own summary letter: "S" succeeded, "W" warnings, "E" errors.
    let status: String
    let errors: Int
    let warnings: Int
    let testFailures: Int
    /// Seconds since 1970.
    let finished: Double

    enum CodingKeys: String, CodingKey {
        case status, errors, warnings, finished
        case testFailures = "test_failures"
    }
}

struct XcodeData: Codable {
    var running = false
    /// Accessibility permission, needed for the live activity.
    var permission = false
    /// False when no workspace window could be read.
    var visible = false
    var project = ""
    var scheme = ""
    var device = ""
    var activity = ""
    var busy = false
    var done = 0
    var total = 0
    var elapsed: Double = 0
    var build: XcodeResult?
    var test: XcodeResult?
    var error = ""
}

/// Describes what Xcode is doing: the live activity from its toolbar (through
/// the Accessibility API) and the last build and test from DerivedData.
///
/// Threading: all mutable state below `queue` lives on that serial queue.
/// `inFlight` and `askedForPermission` are main-thread only. Error messages are
/// extracted on `errorQueue` so a slow `xcresulttool` never stalls the activity.
final class XcodeMonitor {
    private static let bundleID = "com.apple.dt.Xcode"

    private let queue = DispatchQueue(label: "wokyintosh.xcode", qos: .utility)
    private let errorQueue = DispatchQueue(label: "wokyintosh.xcode.errors", qos: .utility)
    private var inFlight = false
    private var askedForPermission = false

    // --- Accessed only on `queue` ---
    private var activityKind = ""
    private var activitySince = Date()
    private var manifests: [String: (modified: Date, records: [Record])] = [:]
    private var errorCache: [String: String] = [:]
    private var errorInFlight: Set<String> = []

    static var isXcodeRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Delivers a snapshot on the main thread; skipped while one is in progress.
    func snapshot(completion: @escaping (XcodeData) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first else {
            completion(XcodeData())
            return
        }

        if !askedForPermission && !AXIsProcessTrusted() {
            askedForPermission = true
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        }

        guard !inFlight else { return }
        inFlight = true
        let pid = app.processIdentifier

        queue.async { [weak self] in
            let data = self?.read(pid: pid) ?? XcodeData()
            DispatchQueue.main.async {
                self?.inFlight = false
                completion(data)
            }
        }
    }

    private func read(pid: pid_t) -> XcodeData {
        var data = XcodeData()
        data.running = true
        data.permission = AXIsProcessTrusted()
        if data.permission { readToolbar(pid: pid, into: &data) }
        trackActivity(&data)
        readResults(into: &data)
        return data
    }

    // MARK: - Live activity

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value
    }

    private func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private func readToolbar(pid: pid_t, into data: inout XcodeData) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)

        // Focused and main windows first, so the workspace in use wins.
        var windows: [AXUIElement] = []
        for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let window = attribute(app, name) { windows.append(window as! AXUIElement) }
        }
        windows += attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []

        for window in windows {
            guard let toolbar = children(window).first(where: {
                attribute($0, kAXRoleAttribute) as? String == kAXToolbarRole
            }) else { continue }

            var found = XcodeData()
            var title = ""
            walk(toolbar, depth: 0, data: &found, title: &title)
            // Organizer and similar windows have toolbars but no scheme.
            guard !found.activity.isEmpty || !found.scheme.isEmpty else { continue }

            if title.isEmpty {
                let full = attribute(window, kAXTitleAttribute) as? String ?? ""
                title = full.components(separatedBy: " — ").first ?? ""
            }
            data.visible = true
            data.project = title
            data.activity = found.activity
            data.scheme = found.scheme
            data.device = found.device
            return
        }
    }

    private func walk(_ element: AXUIElement, depth: Int, data: inout XcodeData, title: inout String) {
        guard depth < 8 else { return }
        let description = attribute(element, kAXDescriptionAttribute) as? String
        let value = attribute(element, kAXValueAttribute) as? String ?? ""

        if attribute(element, kAXIdentifierAttribute) as? String == "Activity Status" {
            data.activity = value
        } else if description == "Active Scheme" {
            data.scheme = value
        } else if description == "Active Run Destination" {
            data.device = value
        }

        let inTitleGroup = description == "Window Title/Activity"
        for child in children(element) {
            if inTitleGroup, title.isEmpty,
               attribute(child, kAXRoleAttribute) as? String == kAXStaticTextRole,
               attribute(child, kAXIdentifierAttribute) as? String != "Activity Status" {
                title = attribute(child, kAXValueAttribute) as? String ?? ""
            }
            walk(child, depth: depth + 1, data: &data, title: &title)
        }
    }

    private func trackActivity(_ data: inout XcodeData) {
        if let match = data.activity.range(of: #"(\d+)\s*/\s*(\d+)"#, options: .regularExpression) {
            let numbers = data.activity[match].split(separator: "/").map {
                Int($0.trimmingCharacters(in: .whitespaces)) ?? 0
            }
            data.done = numbers.first ?? 0
            data.total = numbers.last ?? 0
        }

        let verbs = ["Building", "Running", "Testing", "Cleaning", "Compiling",
                     "Linking", "Installing", "Launching", "Indexing", "Archiving"]
        let verb = verbs.first { data.activity.hasPrefix($0) }
        data.busy = verb != nil || data.total > 0

        let kind = data.busy ? (verb ?? "busy") : ""
        if kind != activityKind {
            activityKind = kind
            activitySince = Date()
        }
        data.elapsed = data.busy ? Date().timeIntervalSince(activitySince) : 0
    }

    // MARK: - Last build and test

    private struct Record {
        let title: String
        let file: String
        let started: Double
        let result: XcodeResult
    }

    private var derivedData: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Developer/Xcode/DerivedData")
    }

    private func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private func manifest(_ folder: URL, _ kind: String) -> URL {
        folder.appendingPathComponent("Logs/\(kind)/LogStoreManifest.plist")
    }

    private func plist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    /// The most recently used DerivedData folder for the named project, or for
    /// any project when the name is unknown (no Accessibility permission).
    private func projectFolder(_ project: String) -> URL? {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: derivedData, includingPropertiesForKeys: nil
        )) ?? []

        var best: (folder: URL, date: Date)?
        for folder in folders {
            guard let path = plist(folder.appendingPathComponent("info.plist"))?["WorkspacePath"] as? String
            else { continue }
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            if !project.isEmpty && name != project { continue }

            let date = ["Build", "Test", "Launch"]
                .compactMap { modified(manifest(folder, $0)) }
                .max() ?? .distantPast
            if best == nil || date > best!.date { best = (folder, date) }
        }
        return best?.folder
    }

    /// Newest first. Parsed again only when the manifest changes.
    private func records(_ folder: URL, _ kind: String) -> [Record] {
        let url = manifest(folder, kind)
        guard let date = modified(url) else { return [] }
        if let cached = manifests[url.path], cached.modified == date { return cached.records }

        let logs = plist(url)?["logs"] as? [String: [String: Any]] ?? [:]
        let parsed = logs.values.compactMap { log -> Record? in
            guard
                let file = log["fileName"] as? String,
                let summary = log["primaryObservable"] as? [String: Any],
                let started = log["timeStartedRecording"] as? Double,
                let stopped = log["timeStoppedRecording"] as? Double
            else { return nil }
            return Record(
                title: log["title"] as? String ?? "",
                file: file,
                started: started,
                result: XcodeResult(
                    status: summary["highLevelStatus"] as? String ?? "",
                    errors: summary["totalNumberOfErrors"] as? Int ?? 0,
                    warnings: summary["totalNumberOfWarnings"] as? Int ?? 0,
                    testFailures: summary["totalNumberOfTestFailures"] as? Int ?? 0,
                    finished: Date(timeIntervalSinceReferenceDate: stopped).timeIntervalSince1970
                )
            )
        }.sorted { $0.started > $1.started }

        manifests[url.path] = (date, parsed)
        return parsed
    }

    private func readResults(into data: inout XcodeData) {
        guard let folder = projectFolder(data.project) else { return }
        if data.project.isEmpty,
           let path = plist(folder.appendingPathComponent("info.plist"))?["WorkspacePath"] as? String {
            data.project = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        }

        let build = records(folder, "Build").first { $0.title.hasPrefix("Build") }
        let test = records(folder, "Test").first
        data.build = build?.result
        data.test = test?.result

        // Explain whichever of the two finished last, if it failed.
        let latest = [("Build", build), ("Test", test)]
            .compactMap { kind, record in record.map { (kind: kind, record: $0) } }
            .max { $0.record.result.finished < $1.record.result.finished }
        guard let latest, latest.record.result.status == "E" else { return }

        let logs = folder.appendingPathComponent("Logs")
        var bundle: URL?
        var log: URL?
        if latest.kind == "Test" {
            bundle = logs.appendingPathComponent("Test/\(latest.record.file)")
        } else {
            log = logs.appendingPathComponent("Build/\(latest.record.file)")
            // A build started by Run also has a result bundle, which is better.
            if let run = records(folder, "Launch").first(where: {
                abs($0.started - latest.record.started) < 2
            }) {
                bundle = logs.appendingPathComponent("Launch/\(run.file)")
            }
        }
        data.error = errorMessage(bundle: bundle, log: log)
    }

    // MARK: - Error messages

    /// Returns the cached message, or "" while it is being extracted.
    private func errorMessage(bundle: URL?, log: URL?) -> String {
        guard let key = (bundle ?? log)?.path else { return "" }
        if let cached = errorCache[key] { return cached }
        guard !errorInFlight.contains(key) else { return "" }
        errorInFlight.insert(key)

        errorQueue.async { [weak self] in
            let message = bundle.flatMap { Self.message(inBundle: $0) }
                ?? log.flatMap { Self.message(inLog: $0) }
                ?? ""
            self?.queue.async {
                self?.errorInFlight.remove(key)
                self?.errorCache[key] = String(message.prefix(200))
            }
        }
        return ""
    }

    private static func run(_ path: String, _ arguments: [String]) -> Data? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // Read before waiting, or a large output fills the pipe and deadlocks.
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? output : nil
    }

    private static func json(_ arguments: [String]) -> [String: Any]? {
        guard let data = run("/usr/bin/xcrun", ["xcresulttool", "get"] + arguments) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func message(inBundle bundle: URL) -> String? {
        if let results = json(["build-results", "--path", bundle.path]),
           let errors = results["errors"] as? [[String: Any]] {
            // "Testing cancelled because the build failed" is Uncategorized.
            let real = errors.first { $0["issueType"] as? String != "Uncategorized" } ?? errors.first
            if let message = real?["message"] as? String { return message }
        }
        let summary = json(["test-results", "summary", "--path", bundle.path])
        let failure = (summary?["testFailures"] as? [[String: Any]])?.first
        return failure?["failureText"] as? String
    }

    /// Best effort: reads the first error out of a build log. The log is a
    /// gzipped stream of `<number><type>` tokens (`"` string, `%` class name,
    /// `@` object, `#` integer, `^` double, `(` array, `-` null).
    private static func message(inLog log: URL) -> String? {
        guard let data = run("/usr/bin/gunzip", ["-c", log.path]), data.starts(with: Array("SLF0".utf8))
        else { return nil }
        let bytes = [UInt8](data)

        var tokens: [(type: Character, text: String)] = []
        var classes: [String] = []
        var index = 4
        var prefix = ""
        while index < bytes.count {
            let character = Character(UnicodeScalar(bytes[index]))
            index += 1
            switch character {
            case "0"..."9", "a"..."f":
                prefix.append(character)
                continue
            case "\"", "%":
                let end = min(bytes.count, index + (Int(prefix) ?? 0))
                let text = String(decoding: bytes[index..<end], as: UTF8.self)
                index = end
                if character == "%" { classes.append(text) } else { tokens.append(("\"", text)) }
            case "@":
                let number = (Int(prefix) ?? 0) - 1
                tokens.append(("@", classes.indices.contains(number) ? classes[number] : ""))
            default:
                tokens.append((character, prefix))
            }
            prefix = ""
        }

        // A message is: title, short title, time, range end, range start,
        // sub-messages, severity (2 = error).
        for (i, token) in tokens.enumerated()
        where token.type == "@" && token.text.hasSuffix("ActivityLogMessage") && i + 7 < tokens.count {
            let title = tokens[i + 1]
            let severity = tokens[i + 7]
            if title.type == "\"", tokens[i + 6].type == "-", severity.type == "#", severity.text == "2" {
                return title.text
            }
        }
        return nil
    }
}
