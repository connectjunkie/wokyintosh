import Cocoa
import ServiceManagement
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, WKNavigationDelegate {
    private var window: NSWindow!
    private var webView: WKWebView!
    private var bridge: NativeBridge?
    private var indexURL: URL?
    private var resourcesURL: URL?

    /// nil until the window is first placed; tracks which mode we're in so
    /// unrelated display changes don't yank a windowed-mode window around.
    private var isDashboardMode: Bool?

    /// Name (or part of a name) of the display to fill, as shown in
    /// System Settings › Displays. Override with:
    ///   defaults write com.salarfarahani.wokyintosh DisplayName "My Screen"
    /// Set it to "" to always run as a normal window on the main display.
    private static let displayNameKey = "DisplayName"
    private static let defaultDisplayName = "Wokyis"
    private static let dashboardSize = CGSize(width: 1280, height: 720)

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()

        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.autoresizingMask = [.width, .height]

        guard !NSScreen.screens.isEmpty else {
            showFatal("No display is available.")
            return
        }

        window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Wokyintosh"
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(
            calibratedRed: 0.87,
            green: 0.84,
            blue: 0.77,
            alpha: 1.0
        )
        window.contentView = webView

        placeWindow()
        if isDashboardMode != true {
            // Only grab focus when we're a normal window; on the dock screen
            // the dashboard shouldn't steal focus from whatever you're doing.
            NSApp.activate(ignoringOtherApps: true)
        }

        // Re-place when displays are connected, disconnected or rearranged.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        guard
            let resourcesURL = Bundle.main.resourceURL,
            let indexURL = Bundle.main.url(
                forResource: "index",
                withExtension: "html",
                subdirectory: "Resources"
            )
        else {
            showFatal("Wokyintosh resources are missing.")
            return
        }

        self.indexURL = indexURL
        self.resourcesURL = resourcesURL
        loadPage()
    }

    private func loadPage() {
        guard let indexURL, let resourcesURL else { return }
        webView.loadFileURL(indexURL, allowingReadAccessTo: resourcesURL)
    }

    // MARK: - Window placement

    /// The display the dashboard should fill, or nil for windowed mode:
    /// first a display whose name matches `DisplayName` (default "Wokyis"),
    /// otherwise any secondary display that is exactly 1280×720.
    private func dashboardScreen() -> NSScreen? {
        let preferred = UserDefaults.standard.string(forKey: Self.displayNameKey)
            ?? Self.defaultDisplayName
        guard !preferred.isEmpty else { return nil }

        let screens = NSScreen.screens
        if let named = screens.first(where: {
            $0.localizedName.localizedCaseInsensitiveContains(preferred)
        }) {
            return named
        }
        // screens[0] is the primary (menu bar) display; never take it over.
        return screens.dropFirst().first { $0.frame.size == Self.dashboardSize }
    }

    private func placeWindow() {
        if let screen = dashboardScreen() {
            window.styleMask = [.borderless]
            window.setFrame(screen.frame, display: true)
            // Sit above that display's menu bar so the dashboard is truly
            // edge to edge. This only affects the dashboard display.
            window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            window.hasShadow = false
            isDashboardMode = true
        } else {
            let wasWindowed = isDashboardMode == false
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.level = .normal
            window.collectionBehavior = [.moveToActiveSpace]
            window.hasShadow = true
            if !wasWindowed {
                window.setFrame(defaultWindowedFrame(), display: true)
            }
            isDashboardMode = false
        }
        window.orderFrontRegardless()
    }

    private func defaultWindowedFrame() -> NSRect {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        let width = min(1180.0, visible.width * 0.88)
        let height = min(664.0, visible.height * 0.84)
        return NSRect(
            x: visible.midX - width / 2,
            y: visible.midY - height / 2,
            width: width,
            height: height
        )
    }

    @objc private func screensDidChange(_ notification: Notification) {
        placeWindow()
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let bridge {
            // The page was reloaded: keep the existing timers and services,
            // just repaint the fresh page with the latest data.
            bridge.replay()
        } else {
            let bridge = NativeBridge(webView: webView)
            self.bridge = bridge
            bridge.start()
        }
    }

    /// WebKit runs page content in a separate process that can be killed
    /// (memory pressure, crash). Without this the dashboard goes blank forever.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loadPage()
    }

    // MARK: - App lifecycle

    func applicationWillTerminate(_ notification: Notification) {
        bridge?.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func showFatal(_ message: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Wokyintosh"
            alert.informativeText = message
            alert.alertStyle = .critical
            alert.runModal()
        }
    }

    // MARK: - Launch at login

    /// macOS stores this setting, and the user can also change it in
    /// System Settings, so read it each time the menu opens.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleLaunchAtLogin(_:)) {
            switch SMAppService.mainApp.status {
            case .enabled: menuItem.state = .on
            case .requiresApproval: menuItem.state = .mixed
            default: menuItem.state = .off
            }
        }
        return true
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else if service.status != .requiresApproval {
                try service.register()
            }
        } catch {
            // Registering can fail precisely because approval is needed.
            if service.status != .requiresApproval {
                showFatal("Could not change Launch at Login: \(error.localizedDescription)")
                return
            }
        }
        // The user turned it off in System Settings; only they can allow it again.
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        let loginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin(_:)),
            keyEquivalent: ""
        )
        loginItem.target = self
        appMenu.addItem(loginItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            NSMenuItem(
                title: "Quit Wokyintosh",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
        )
        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }
}
