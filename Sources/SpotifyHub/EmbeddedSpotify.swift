import AppKit
import OSLog
import WebKit

@MainActor
final class EmbeddedSpotify: NSObject, PlaybackClient, WKNavigationDelegate, WKScriptMessageHandler {
    private var server: SpotifyLoopback?
    private var web: WKWebView?
    private var window: NSPanel?
    private var tokens: SpotifyTokens?
    private var libraryRetryAfter: Date?
    private let libraryLog = Logger(subsystem: "local.spotifyhub.prototype", category: "Library")
    private var authorization: SpotifyAuthorizationRequest?
    private var authorizationExpiry: Task<Void, Never>?
    private var clientID: String?
    private var sdkLoaded = false
    private var capabilities: String?
    private var device: String?
    private var lastAudibleVolume = 65
    private var generation = 0
    private var streamingIssue: String?
    var onStatus: ((String?, Bool) -> Void)?
    var onChange: (() -> Void)?

    func start(clientID: String?) {
        guard server == nil else { return }
        do {
            let server = try SpotifyLoopback()
            self.server = server
            if let clientID { configure(clientID) }
            server.onFailure = { [weak self] message in self?.onStatus?(message, false) }
            server.onCallback = { [weak self] url in self?.receiveAuthorization(url) ?? false }
            server.start { [weak self, weak server] in
                guard let self, let server, self.server === server else { return }
                self.loadPlayer(server: server)
            }
        } catch { onStatus?(error.localizedDescription, false) }
    }

    func shutdown() {
        generation += 1
        authorizationExpiry?.cancel()
        authorization = nil
        device = nil
        sdkLoaded = false
        capabilities = nil
        streamingIssue = nil
        server?.stop()
        server = nil
        web?.stopLoading()
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "spotify")
        web = nil
        window?.orderOut(nil)
        window = nil
        tokens = nil
    }

    func showPlayer() {
        guard let window else { return }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func authorize(clientID: String) {
        guard sdkLoaded else { onStatus?("Wait for the embedded Spotify SDK to load.", device != nil); return }
        if self.clientID != clientID { configure(clientID) }
        do {
            let request = try SpotifyAuthorizationRequest(clientID: clientID)
            authorization = request
            authorizationExpiry?.cancel()
            authorizationExpiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(180))
                guard !Task.isCancelled, let self, self.authorization?.state == request.state else { return }
                self.authorization = nil
                self.onStatus?("Spotify authorization expired. Choose Authorize Spotify to retry.", self.device != nil)
            }
            guard NSWorkspace.shared.open(request.url) else {
                authorization = nil
                authorizationExpiry?.cancel()
                throw StandaloneFailure.message("Could not open the browser for Spotify authorization.")
            }
            onStatus?("Finish authorizing Spotify in your browser.", device != nil)
        } catch { onStatus?(error.localizedDescription, device != nil) }
    }

    private func configure(_ clientID: String) {
        self.clientID = clientID
        tokens = SpotifyTokens(clientID: clientID)
    }

    private func receiveAuthorization(_ url: URLComponents) -> Bool {
        guard let authorization, let tokens,
              url.queryItems?.filter({ $0.name == "state" }).map(\.value) == [authorization.state] else { return false }
        self.authorization = nil
        authorizationExpiry?.cancel()
        let generation = generation
        Task {
            do {
                let code = try authorization.code(from: url)
                try await tokens.exchange(code: code, verifier: authorization.verifier)
                guard self.generation == generation, self.tokens === tokens else { return }
                if device == nil {
                    await connect()
                } else {
                    onStatus?(nil, true)
                }
            } catch {
                guard self.generation == generation, self.tokens === tokens else { return }
                onStatus?(error.localizedDescription, device != nil)
            }
        }
        return true
    }

    private func loadPlayer(server: SpotifyLoopback) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(self, name: "spotify")
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 240),
                            styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Spotify Hub Embedded Player"
        panel.isReleasedWhenClosed = false
        panel.center()
        let view = WKWebView(frame: panel.contentView!.bounds, configuration: configuration)
        view.navigationDelegate = self
        panel.contentView = view
        window = panel
        web = view
        view.load(URLRequest(url: URL(string: SpotifyLoopback.origin + server.playerPath)!))
    }

    private func connect() async {
        let generation = generation
        do {
            guard let tokens else {
                onStatus?("SDK loaded. \(capabilities ?? "") Choose Authorize Spotify to continue.", false)
                return
            }
            let token = try await tokens.accessToken()
            guard self.generation == generation, self.tokens === tokens else { return }
            device = nil
            streamingIssue = nil
            onStatus?("Registering the embedded Spotify Connect device…", false)
            _ = try await evaluate("window.hubToken(token)", ["token": token])
            _ = try await evaluate("await window.hubConnect()")
        } catch {
            guard self.generation == generation else { return }
            onStatus?(error.localizedDescription, false)
        }
    }

    private func evaluate(_ script: String, _ args: [String: Any] = [:]) async throws -> Any? {
        guard let web else { throw StandaloneFailure.message("Embedded player is unavailable.") }
        do { return try await web.callAsyncJavaScript(script, arguments: args, in: nil, contentWorld: .page) }
        catch is CancellationError { throw CancellationError() }
        catch { throw StandaloneFailure.message(streamingIssue ?? "The embedded Spotify player could not complete the request.") }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        guard web === message.webView, message.frameInfo.isMainFrame,
              origin.protocol == "http", origin.host == "127.0.0.1", origin.port == 8765,
              let server, message.frameInfo.request.url?.absoluteString == SpotifyLoopback.origin + server.playerPath,
              let body = message.body as? [String: String], let type = body["type"] else { return }
        let value = body["value"] ?? ""
        switch type {
        case "sdk":
            sdkLoaded = true
            Task { await connect() }
        case "diagnostic":
            guard ["Secure context: true. Encrypted Media Extensions API: true.",
                   "Secure context: true. Encrypted Media Extensions API: false.",
                   "Secure context: false. Encrypted Media Extensions API: true.",
                   "Secure context: false. Encrypted Media Extensions API: false."].contains(value) else { return }
            capabilities = value
            NSLog("Embedded Spotify SDK: %@", value)
            if tokens == nil { onStatus?("SDK loaded. \(value) Authorize Spotify to continue.", false) }
        case "token":
            guard let tokens else { return }
            let generation = generation
            Task {
                do {
                    let token = try await tokens.accessToken()
                    guard self.generation == generation, self.tokens === tokens else { return }
                    _ = try await evaluate("window.hubToken(token)", ["token": token])
                } catch {
                    guard self.generation == generation else { return }
                    onStatus?(error.localizedDescription, false)
                }
            }
        case "ready":
            guard !value.isEmpty else { return }
            device = value
            streamingIssue = nil
            onStatus?(nil, true)
            onChange?()
        case "connect_timeout":
            guard device == nil, streamingIssue == nil else { return }
            onStatus?("Embedded Spotify Connect registration timed out.", false)
        case "not_ready", "initialization_error", "authentication_error", "account_error":
            device = nil
            streamingIssue = "Embedded Spotify \(type): \(safeMessage(value))"
            onStatus?(streamingIssue, false)
        case "playback_error", "autoplay_failed":
            streamingIssue = "Embedded Spotify \(type): \(safeMessage(value))"
            onStatus?(streamingIssue, device != nil)
        case "activated":
            streamingIssue = nil
            onStatus?(nil, device != nil)
        case "changed": onChange?()
        default: break
        }
    }

    private func safeMessage(_ value: String) -> String {
        // Do not display arbitrary SDK payloads that might contain URLs or account details.
        let lower = value.lowercased()
        if lower.contains("encrypted") || lower.contains("eme") || lower.contains("drm") {
            return "The SDK reported an encrypted-media or DRM failure."
        }
        if lower.contains("premium") { return "A Spotify Premium account is required." }
        if lower.contains("sdk did not load") { return "The Spotify SDK script did not load." }
        if lower.contains("offline") { return "The device is offline." }
        if lower.contains("activate") || lower.contains("blocked") {
            return "Choose Embedded Player Diagnostics and click Enable audio, then retry."
        }
        return "Check the account authorization and try again."
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.targetFrame?.isMainFrame == true else {
            return action.targetFrame == nil ? .cancel : .allow
        }
        let allowed = server.map { SpotifyLoopback.origin + $0.playerPath }
        return action.request.url?.absoluteString == allowed ? .allow : .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        device = nil
        sdkLoaded = false
        onStatus?("The embedded WebKit process stopped. Choose Standalone Playback to restart it.", false)
    }

    func read() async throws -> PlaybackState {
        try await snapshot().state
    }

    private func snapshot() async throws -> (state: PlaybackState, context: String) {
        guard let device else { throw StandaloneFailure.message("The embedded Spotify Connect device is offline.") }
        guard let snapshot = try await evaluate("return await window.hubSnapshot()") as? [String: Any],
              let playing = snapshot["playing"] as? Bool,
              let level = snapshot["volume"] as? Double, level.isFinite else {
            throw StandaloneFailure.message("Spotify returned an invalid playback state.")
        }
        guard self.device == device else { throw CancellationError() }
        let volume = Int((min(1, max(0, level)) * 100).rounded())
        if volume > 0 { lastAudibleVolume = volume }
        let title = snapshot["title"] as? String ?? ""
        let track = title.isEmpty ? nil : Track(title: title, artist: snapshot["artist"] as? String ?? "",
                                               color: "teal", artwork: (snapshot["artwork"] as? String).flatMap(URL.init(string:)),
                                               uri: snapshot["uri"] as? String)
        var progress: PlaybackProgress?
        if let position = snapshot["position"] as? Double, position.isFinite,
           let duration = snapshot["duration"] as? Double, duration.isFinite, duration > 0 {
            let target = track?.uri.flatMap { uri in
                uri.isEmpty || snapshot["canSeek"] as? Bool != true ? nil : SeekTarget(device: device, track: uri)
            }
            progress = PlaybackProgress(position: position / 1_000, duration: duration / 1_000, target: target)
        }
        return (PlaybackState(playing: playing, volume: volume, lastAudibleVolume: lastAudibleVolume,
                              liveTrack: track, live: true, progress: progress), snapshot["context"] as? String ?? "")
    }

    func perform(_ command: PlaybackCommand) async throws -> PlaybackState {
        guard let device else { throw StandaloneFailure.message("Wait for the embedded Spotify device to be ready.") }
        streamingIssue = nil
        var expectedPlaying: Bool?
        var expectedContext: String?
        var expectedTrack: String?
        var startFailure: StandaloneFailure?
        switch command {
        case .seek(let position, let target):
            guard target.device == device else { return try await read() }
            let performed = try await evaluate("return await window.hubAction('seek', value, track)",
                                              ["value": position * 1_000, "track": target.track]) as? Bool
            guard performed == true else { return try await read() }
            let deadline = ContinuousClock.now + .seconds(2)
            repeat {
                try Task.checkCancellation()
                let observed = try await read()
                guard observed.timeline?.target == target else { return observed }
                let expected = min(position, max(0, (observed.timeline?.duration ?? position) - 0.001))
                if abs(observed.position - expected) < 2 { return observed }
                try await Task.sleep(for: .milliseconds(100))
            } while ContinuousClock.now < deadline
            throw StandaloneFailure.message("Spotify did not confirm the seek.")
        case .setPlaying(let play):
            if play {
                try? await action("activate")
                if try await read().current == nil {
                    startFailure = try await startPlayback(nil, device: device)
                } else {
                    try await action("resume")
                }
            } else {
                try await action("pause")
            }
            expectedPlaying = play
        case .playPlaylist(let uri):
            try? await action("activate")
            startFailure = try await startPlayback(PlaybackStart(context_uri: uri), device: device)
            expectedPlaying = true
            expectedContext = uri
        case .playPlaylistTrack(let context, let position, let uri):
            try? await action("activate")
            startFailure = try await startPlayback(PlaybackStart(context_uri: context, offset: .init(position: position)), device: device)
            expectedPlaying = true
            expectedContext = context
            expectedTrack = uri
        case .playTracks(let uris):
            try? await action("activate")
            startFailure = try await startPlayback(PlaybackStart(uris: uris), device: device)
            expectedPlaying = true
            expectedTrack = uris.first
        case .next: try await action("next")
        case .previous: try await action("previous")
        case .setVolume(let volume): try await action("volume", Double(min(100, max(0, volume))) / 100)
        case .toggleMute:
            let volume = try await read().volume
            try await action("volume", volume > 0 ? 0 : Double(lastAudibleVolume) / 100)
        case .playlist: throw StandaloneFailure.message("Select a pinned Spotify playlist.")
        }

        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            try Task.checkCancellation()
            if let streamingIssue { throw StandaloneFailure.message(streamingIssue) }
            let observed = try await snapshot()
            if (expectedPlaying == nil || expectedPlaying == observed.state.playing),
               (expectedContext == nil || expectedContext == observed.context),
               (expectedTrack == nil || expectedTrack == observed.state.current?.uri) { return observed.state }
            try await Task.sleep(for: .milliseconds(150))
        } while ContinuousClock.now < deadline
        if let startFailure { throw startFailure }
        throw StandaloneFailure.message("The embedded device did not confirm playback. Try Enable audio in Embedded Player Diagnostics.")
    }

    private func action(_ name: String, _ value: Double = 0) async throws {
        try Task.checkCancellation()
        _ = try await evaluate("await window.hubAction(name, value)", ["name": name, "value": value])
    }

    func libraryPage(_ collection: LibraryCollection, offset: Int) async throws -> LibraryPage {
        guard let tokens else { throw LibraryFailure.expired }
        var parts = URLComponents(string: "https://api.spotify.com")!
        parts.path = collection.path
        let pageLimit = 50
        parts.queryItems = [.init(name: "limit", value: String(pageLimit)), .init(name: "offset", value: String(offset))]
        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        var token: String
        do { token = try await tokens.accessToken() }
        catch is CancellationError { throw CancellationError() }
        catch { throw LibraryFailure.expired }
        var refreshedToken = false
        var gatewayRetries = 0
        while true {
            try Task.checkCancellation()
            if let libraryRetryAfter {
                let remaining = libraryRetryAfter.timeIntervalSinceNow
                if remaining > 0 { throw LibraryFailure.limited(Int(remaining.rounded(.up))) }
            }
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw LibraryFailure.http(0) }
            switch response.statusCode {
            case 200: return try LibraryPage.decode(data, offset: offset)
            case 401 where !refreshedToken:
                refreshedToken = true
                do { token = try await tokens.accessToken(rejecting: token) }
                catch is CancellationError { throw CancellationError() }
                catch { throw LibraryFailure.expired }
            case 401: throw LibraryFailure.expired
            case 403:
                let header = response.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
                if header.contains("insufficient_scope") { throw LibraryFailure.consent }
                if case .liked = collection { throw LibraryFailure.consent }
                throw LibraryFailure.denied
            case 404:
                if case .pin = collection { throw LibraryFailure.unavailablePlaylist }
                throw LibraryFailure.http(404)
            case 429:
                let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
                libraryRetryAfter = Date().addingTimeInterval(Double(max(1, min(seconds ?? 30, Int.max / 2))))
                throw LibraryFailure.limited(seconds)
            case 502, 503, 504:
                let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
                let server = response.value(forHTTPHeaderField: "Server") ?? "unknown"
                let proxy = response.value(forHTTPHeaderField: "Via") ?? "none"
                libraryLog.warning("HTTP \(response.statusCode) for library offset \(offset) on attempt \(gatewayRetries + 1); server=\(server, privacy: .public), via=\(proxy, privacy: .public)")
                guard gatewayRetries < 3, (retryAfter ?? 0) <= 15 else {
                    throw LibraryFailure.gateway(response.statusCode)
                }
                let delay = max(retryAfter ?? 0, 1 << gatewayRetries)
                gatewayRetries += 1
                if gatewayRetries == 3 {
                    // Retry the same offset with a smaller response, without skipping tracks.
                    parts.queryItems?[0].value = "20"
                    request.url = parts.url
                }
                try await Task.sleep(for: .seconds(delay))
            default: throw LibraryFailure.http(response.statusCode)
            }
        }
    }

    private func startPlayback(_ body: PlaybackStart?, device: String) async throws -> StandaloneFailure? {
        guard let tokens else { throw StandaloneFailure.message("Authorize Spotify first.") }
        let token = try await tokens.accessToken()
        try Task.checkCancellation()
        guard self.device == device else { throw StandaloneFailure.message("The embedded device changed. Try again.") }
        var parts = URLComponents(string: "https://api.spotify.com/v1/me/player/play")!
        parts.queryItems = [URLQueryItem(name: "device_id", value: device)]
        var request = URLRequest(url: parts.url!, timeoutInterval: 12)
        request.httpMethod = "PUT"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (_, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 204 { return nil }
        if [502, 503, 504].contains(status) {
            // Spotify can report a gateway failure before the embedded device starts.
            // Observe the device before reporting failure or issuing another start.
            return .message("Spotify returned HTTP \(status) and the embedded device did not confirm playback. Try again.")
        }
        throw StandaloneFailure.message("Spotify could not start playback on this device (HTTP \(status)). Check Premium, account access, and the playlist.")
    }
}
