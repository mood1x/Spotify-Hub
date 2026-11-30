import AppKit

@main
@MainActor
struct SpotifyHub {
    static func main() {
        let app = NSApplication.shared
        let delegate = HubDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class HubDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var hub: HubPanel?
    private var status: NSStatusItem?
    private var visibilityItem: NSMenuItem?
    private var demoItem: NSMenuItem?
    private var connectionItem: NSMenuItem?
    private var standaloneItems: [NSMenuItem] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let hub = HubPanel()
        self.hub = hub
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.status = status
        status.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Spotify Hub")
        let menu = NSMenu()
        menu.delegate = self
        add("Open Player", action: #selector(openPlayer), key: "o", to: menu)
        visibilityItem = add("Hide Hub", action: #selector(toggleHub), key: "", to: menu)
        menu.addItem(.separator())
        connectionItem = add("Connect Spotify", action: #selector(connectSpotify), key: "", to: menu)
        add("Standalone Playback (Experimental)", action: #selector(connectStandalone), key: "", to: menu)
        standaloneItems = [
            add("Authorize Spotify…", action: #selector(authorizeStandalone), key: "", to: menu),
            add("Embedded Player Diagnostics", action: #selector(showStandalonePlayer), key: "", to: menu)
        ]
        demoItem = add("Use Demo Playback", action: #selector(useDemo), key: "", to: menu)
        add("Pin Playlist…", action: #selector(pinPlaylist), key: "", to: menu)
        menu.addItem(.separator())
        add("Quit Spotify Hub", action: #selector(quit), key: "q", to: menu)
        status.menu = menu
        hub.show()
        if CommandLine.arguments.contains("--standalone-diagnostics") {
            hub.connectStandalone(remember: false)
        } else if UserDefaults.standard.bool(forKey: "standalonePlayback") {
            hub.connectStandalone()
        }
    }

    @discardableResult
    private func add(_ title: String, action: Selector, key: String, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    func menuWillOpen(_ menu: NSMenu) {
        let connected = hub?.spotifyConnected == true
        demoItem?.isHidden = !connected
        for item in standaloneItems { item.isHidden = hub?.standaloneEnabled != true }
        connectionItem?.title = connected && hub?.standaloneEnabled != true ? "Reconnect Spotify Desktop" : "Connect Spotify Desktop"
        visibilityItem?.title = hub?.isVisible == true ? "Hide Hub" : "Show Hub"
    }

    @objc private func connectStandalone() { hub?.connectStandalone() }
    @objc private func authorizeStandalone() { hub?.authorizeStandalone() }
    @objc private func showStandalonePlayer() { hub?.showStandalonePlayer() }
    @objc private func connectSpotify() { hub?.connectSpotify() }
    @objc private func useDemo() { hub?.useDemo() }
    @objc private func pinPlaylist() { hub?.editPin() }

    @objc private func openPlayer() { hub?.openForKeyboard() }

    @objc private func toggleHub() {
        guard let hub else { return }
        if hub.isVisible { hub.hide() } else { hub.show() }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
