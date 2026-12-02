import AppKit
import SwiftUI

struct Playlist: Identifiable, Sendable {
    let id: String
    let tracks: [Track]
}

struct Track: Sendable {
    let title: String
    let artist: String
    let color: String
    var artwork: URL? = nil
    var uri: String? = nil

    var tint: Color {
        switch color {
        case "violet": .indigo
        case "amber": .orange
        default: .teal
        }
    }
}

struct ArtworkRequest: Equatable {
    let url: URL
    let trackID: String
}

struct ArtworkTint {
    static let fadeOutDuration = 0.45

    let palette: ArtworkPalette
    let startedAt: TimeInterval
    var fadeOutAt: TimeInterval?
    var fadeOutPhase: TimeInterval?

    var finishesAt: TimeInterval? { fadeOutAt.map { $0 + Self.fadeOutDuration } }
}

struct PlaybackEffectClock {
    private var pausedAt: TimeInterval?
    private var pausedDuration: TimeInterval = 0

    func wallTime(at time: TimeInterval) -> TimeInterval { pausedAt ?? time }
    func phase(at time: TimeInterval) -> TimeInterval { wallTime(at: time) - pausedDuration }

    mutating func setPlaying(_ playing: Bool, at time: TimeInterval) {
        if playing, let pausedAt {
            pausedDuration += time - pausedAt
            self.pausedAt = nil
        } else if !playing, pausedAt == nil {
            pausedAt = time
        }
    }
}

struct SeekTarget: Equatable, Sendable {
    let device: String
    let track: String
}

struct PlaybackProgress: Sendable {
    var position: Double
    let duration: Double
    let target: SeekTarget?
    var sampledAt = ContinuousClock.now
}

struct PlaybackState: Sendable {
    var playlist = 0
    var track = 0
    var playing = true
    var volume = 65
    var lastAudibleVolume = 65

    var liveTrack: Track?
    var live = false
    var progress: PlaybackProgress? = PlaybackState.demoProgress(playlist: 0, track: 0)

    var current: Track? { live ? liveTrack : MockLibrary.playlists[playlist].tracks[track] }
    var timeline: PlaybackProgress? { current == nil ? nil : progress }

    var position: Double {
        guard let timeline else { return 0 }
        let elapsed = timeline.sampledAt.duration(to: .now).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        return min(timeline.duration, max(0, timeline.position + (playing ? seconds : 0)))
    }

    mutating func anchor(at position: Double) {
        guard let progress else { return }
        self.progress?.position = min(progress.duration, max(0, position))
        self.progress?.sampledAt = .now
    }

    static func demoProgress(playlist: Int, track: Int) -> PlaybackProgress {
        .init(position: 0, duration: 180, target: SeekTarget(device: "demo", track: "\(playlist):\(track)"))
    }
}

enum PlaybackCommand: Sendable {
    case previous, next, setPlaying(Bool), toggleMute, setVolume(Int), playlist(Int), playPlaylist(String), playPlaylistTrack(String, Int, String), playTracks([String])
    case seek(Double, SeekTarget)

    func apply(to state: inout PlaybackState) {
        let count = MockLibrary.playlists[state.playlist].tracks.count
        switch self {
        case .previous, .next:
            if !state.live {
                let step = if case .previous = self { -1 } else { 1 }
                state.track = (state.track + count + step) % count
                state.progress = PlaybackState.demoProgress(playlist: state.playlist, track: state.track)
            }
        case .setPlaying(let playing):
            state.anchor(at: state.position)
            state.playing = playing
        case .seek(let position, let target):
            if state.timeline?.target == target { state.anchor(at: position) }
        case .toggleMute:
            if state.volume > 0 {
                state.lastAudibleVolume = state.volume
                state.volume = 0
            } else {
                state.volume = state.lastAudibleVolume
            }
        case .setVolume(let volume):
            state.volume = min(100, max(0, volume))
            if state.volume > 0 { state.lastAudibleVolume = state.volume }
        case .playPlaylist, .playPlaylistTrack, .playTracks:
            state.playing = true
            state.progress = nil
        case .playlist(let index):
            state.playlist = index
            state.track = 0
            state.playing = true
            state.progress = PlaybackState.demoProgress(playlist: index, track: 0)
        }
    }
}

enum MockLibrary {
    static let playlists = [
        Playlist(id: "Night Drive", tracks: [
            Track(title: "After the Rain", artist: "Lumen Field", color: "violet"),
            Track(title: "City Lights", artist: "Static Coast", color: "teal")
        ]),
        Playlist(id: "Slow Mornings", tracks: [
            Track(title: "Window Seat", artist: "June Atlas", color: "amber"),
            Track(title: "First Light", artist: "Mira Vale", color: "teal")
        ]),
        Playlist(id: "Deep Focus", tracks: [
            Track(title: "Soft Signal", artist: "North Array", color: "teal"),
            Track(title: "Blue Hours", artist: "Lumen Field", color: "violet")
        ])
    ]
}

protocol PlaybackClient: Sendable {
    func perform(_ command: PlaybackCommand) async throws -> PlaybackState
}

actor MockPlaybackClient: PlaybackClient {
    private var state = PlaybackState()

    func perform(_ command: PlaybackCommand) -> PlaybackState {
        command.apply(to: &state)
        return state
    }
}

@MainActor @Observable
final class HubModel {
    var presentation = HubPresentation()
    var expanded = false {
        didSet { if expanded != oldValue { updateRefresh() } }
    }
    var picker = false {
        didSet { if !picker { closeCollection() } }
    }
    private(set) var collection: LibraryCollection?
    private(set) var libraryRows: [LibraryRow] = []
    var libraryQuery = "" {
        didSet {
            guard libraryQuery != oldValue else { return }
            keyboardSelection = nil
            if searchingLibrary, libraryError == nil { loadMoreTracks() }
        }
    }
    var librarySearchFocusRequest = false
    private(set) var libraryLoading = false
    private(set) var libraryError: String?
    private(set) var libraryNeedsAuthorization = false
    private(set) var nextLibraryOffset: Int?
    private(set) var selectedLibraryPosition: Int?
    @ObservationIgnored private var libraryTask: Task<Void, Never>?
    @ObservationIgnored private var libraryRevision = 0
    var keyboardSelection: Int?
    var scrub: (target: SeekTarget?, position: Double)?
    var visible = false {
        didSet { if visible != oldValue { updateRefresh() } }
    }

    var playerCommands: [PlaybackCommand?] {
        [nil, .previous, .setPlaying(!playback.playing), .next, .toggleMute]
    }
    private(set) var playback = PlaybackState()
    private(set) var confirmedPlayingTrack = true {
        didSet {
            if oldValue != confirmedPlayingTrack {
                effectClock.setPlaying(confirmedPlayingTrack, at: Date.timeIntervalSinceReferenceDate)
            }
        }
    }
    private(set) var effectClock = PlaybackEffectClock()
    private(set) var connected = false
    private(set) var standalone = false
    private(set) var canControl = true
    private(set) var status: String?
    private(set) var pins: [PinnedPlaylist]
    private(set) var artworkImage: NSImage?
    private var loadedArtwork: ArtworkRequest?
    private(set) var artworkTint: ArtworkTint?
    var artworkRequest: ArtworkRequest? {
        guard visible, let track = playback.current, let url = track.artwork else { return nil }
        return ArtworkRequest(url: url, trackID: track.uri ?? "\(track.title)\n\(track.artist)")
    }

    var usesDemoPlaylists: Bool { !connected && pins.isEmpty }
    var playlistCount: Int { usesDemoPlaylists ? MockLibrary.playlists.count : pins.count + (standalone ? 1 : 0) }

    var currentLibraryPosition: Int? {
        guard let uri = playback.current?.uri else { return nil }
        if let selectedLibraryPosition,
           libraryRows.contains(where: { $0.id == selectedLibraryPosition && $0.uri == uri }) {
            return selectedLibraryPosition
        }
        return libraryRows.first { $0.uri == uri }?.id
    }

    private var librarySearchTerm: String { libraryQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    var searchingLibrary: Bool { !librarySearchTerm.isEmpty }

    var visibleLibraryRows: [LibraryRow] {
        let term = librarySearchTerm
        guard !term.isEmpty else { return libraryRows }
        return libraryRows.filter { row in
            return row.title.localizedCaseInsensitiveContains(term) || row.artist.localizedCaseInsensitiveContains(term)
        }
    }

    func browse(_ collection: LibraryCollection) {
        closeCollection()
        self.collection = collection
        refreshCollection()
    }

    func closeCollection() {
        libraryTask?.cancel()
        libraryRevision += 1
        libraryLoading = false
        libraryError = nil
        libraryNeedsAuthorization = false
        nextLibraryOffset = nil
        collection = nil
        libraryQuery = ""
        libraryRows = []
        selectedLibraryPosition = nil
        keyboardSelection = nil
    }

    func refreshCollection() {
        libraryTask?.cancel()
        libraryRevision += 1
        libraryLoading = false
        libraryRows = []
        selectedLibraryPosition = nil
        keyboardSelection = nil
        nextLibraryOffset = 0
        loadMoreTracks()
    }

    func loadMoreTracks() {
        guard !libraryLoading, let player = embedded, let collection, let offset = nextLibraryOffset else { return }
        libraryLoading = true
        libraryError = nil
        libraryNeedsAuthorization = false
        let revision = libraryRevision
        libraryTask = Task {
            do {
                let page = try await player.libraryPage(collection, offset: offset)
                guard !Task.isCancelled, libraryRevision == revision else { return }
                libraryRows.append(contentsOf: page.rows)
                nextLibraryOffset = page.nextOffset
            } catch {
                guard !Task.isCancelled, libraryRevision == revision else { return }
                libraryError = error.localizedDescription
                libraryNeedsAuthorization = (error as? LibraryFailure)?.needsAuthorization == true
            }
            if libraryRevision == revision { libraryLoading = false }
            if searchingLibrary, libraryError == nil { loadMoreTracks() }
        }
    }

    func playLibraryTrack(at position: Int) {
        guard canControl, let collection, let index = libraryRows.firstIndex(where: { $0.id == position }),
              let uri = libraryRows[index].uri else { return }
        selectedLibraryPosition = libraryRows[index].id
        switch collection {
        case .pin(let pin):
            send(.playPlaylistTrack(pin.uri.absoluteString, libraryRows[index].id, uri))
        case .liked:
            let batch = Array(libraryRows[index...].lazy.compactMap(\.uri).prefix(50))
            send(.playTracks(batch))
        }
    }

    @ObservationIgnored private let spotify = SpotifyClient()
    @ObservationIgnored private var embedded: EmbeddedSpotify?
    @ObservationIgnored private var client: any PlaybackClient
    @ObservationIgnored private var pending: [PlaybackCommand] = []
    @ObservationIgnored private var drain: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var needsAuthorization = false
    @ObservationIgnored private var denied = false

    init(client: any PlaybackClient = MockPlaybackClient()) {
        self.client = client
        let data = UserDefaults.standard.data(forKey: "pinnedPlaylists")
        pins = data.flatMap { try? JSONDecoder().decode([PinnedPlaylist].self, from: $0) } ?? []
    }

    func loadArtwork(_ request: ArtworkRequest?) async {
        guard !Task.isCancelled, request == artworkRequest else { return }
        let sameImage = request.map { $0.url == loadedArtwork?.url } ?? false
        if !sameImage { artworkImage = nil }
        loadedArtwork = nil
        if !visible {
            artworkTint = nil
            return
        }
        if artworkTint?.fadeOutAt == nil {
            let now = Date.timeIntervalSinceReferenceDate
            artworkTint?.fadeOutAt = now
            artworkTint?.fadeOutPhase = effectClock.phase(at: now)
        }
        let finishesAt = artworkTint?.finishesAt

        var palette: ArtworkPalette?
        if let request, let artwork = await ArtworkCache.shared.image(at: request.url) {
            guard !Task.isCancelled, request == artworkRequest else { return }
            if !sameImage { artworkImage = NSImage(data: artwork.data) }
            loadedArtwork = request
            palette = artwork.palette
        }
        guard !Task.isCancelled, request == artworkRequest else { return }
        let now = Date.timeIntervalSinceReferenceDate
        let remaining = max(0, (finishesAt ?? now) - now)
        try? await Task.sleep(for: .seconds(remaining + (palette == nil ? 0 : 0.22)))
        guard !Task.isCancelled, request == artworkRequest else { return }
        artworkTint = palette.map { ArtworkTint(palette: $0, startedAt: effectClock.phase(at: Date.timeIntervalSinceReferenceDate)) }
    }

    func setPin(_ pin: PinnedPlaylist?, replacing id: String?) {
        if let id, let index = pins.firstIndex(where: { $0.id == id }) {
            if let pin { pins[index] = pin } else { pins.remove(at: index) }
        } else if let pin {
            pins.append(pin)
        }
        if let data = try? JSONEncoder().encode(pins) {
            UserDefaults.standard.set(data, forKey: "pinnedPlaylists")
        }
    }

    func connectStandalone(remember: Bool = true) {
        let player = EmbeddedSpotify()
        switchClient(to: player)
        embedded = player
        standalone = true
        connected = true
        canControl = false
        playback = PlaybackState(playing: false, volume: 65, live: true)
        status = "Loading the embedded Spotify player…"
        if remember { UserDefaults.standard.set(true, forKey: "standalonePlayback") }
        player.onStatus = { [weak self, weak player] message, ready in
            guard let self, let player, self.embedded === player else { return }
            self.status = message
            self.canControl = ready
            if !ready {
                self.playback.playing = false
                self.confirmedPlayingTrack = false
            }
            if ready, self.libraryNeedsAuthorization { self.refreshCollection() }
        }
        player.onChange = { [weak self, weak player] in
            guard let self, let player, self.embedded === player,
                  self.canControl, self.drain == nil else { return }
            let revision = self.revision
            Task {
                guard let observed = try? await player.read(),
                      self.embedded === player, self.revision == revision,
                      self.canControl, self.drain == nil else { return }
                self.acceptPlayback(observed)
            }
        }
        player.start(clientID: UserDefaults.standard.string(forKey: "spotifyDeveloperClientID"))
    }

    func authorizeStandalone(clientID: String) {
        UserDefaults.standard.set(clientID, forKey: "spotifyDeveloperClientID")
        embedded?.authorize(clientID: clientID)
    }

    func showStandalonePlayer() { embedded?.showPlayer() }

    func connect() {
        switchClient(to: spotify)
        UserDefaults.standard.set(false, forKey: "standalonePlayback")
        connected = true
        needsAuthorization = true
        denied = false
        canControl = false
        playback = PlaybackState(playing: false, volume: 0, live: true)
        status = "Connecting to Spotify…"
        updateRefresh()
    }

    func useDemo() {
        switchClient(to: MockPlaybackClient())
        UserDefaults.standard.set(false, forKey: "standalonePlayback")
        connected = false
        canControl = true
        status = nil
        playback = PlaybackState()
        confirmedPlayingTrack = true
    }

    private func switchClient(to client: any PlaybackClient) {
        closeCollection()
        embedded?.shutdown()
        embedded = nil
        standalone = false
        drain?.cancel()
        drain = nil
        refresh?.cancel()
        refresh = nil
        pending.removeAll()
        confirmedPlayingTrack = false
        revision += 1
        self.client = client
    }

    func report(_ message: String) { status = message }

    func send(_ command: PlaybackCommand) {
        guard canControl else { return }
        if case .seek(let position, let target) = command {
            guard position.isFinite, playback.timeline?.target == target else { return }
        }
        let previous = playback
        revision += 1
        command.apply(to: &playback)
        // Replace unsent slider updates while preserving command order.
        if pending.count > 1, case .setVolume = command, case .setVolume = pending.last {
            pending[pending.count - 1] = command
        } else {
            pending.append(command)
        }
        guard drain == nil else { return }
        let client = client
        drain = Task {
            var confirmed = previous
            while let next = pending.first, !Task.isCancelled {
                do {
                    let observed = try await client.perform(next)
                    guard !Task.isCancelled else { return }
                    confirmed = observed
                    pending.removeFirst()
                    acceptPlayback(observed)
                    status = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    if case .seek = next { pending.removeFirst() } else { pending.removeAll() }
                    do {
                        let observed: PlaybackState
                        if let embedded = self.embedded {
                            observed = try await embedded.read()
                        } else {
                            observed = connected ? try await spotify.read() : confirmed
                        }
                        guard !Task.isCancelled else { return }
                        confirmed = observed
                        acceptPlayback(observed)
                    } catch {
                        guard !Task.isCancelled else { return }
                        pending.removeAll()
                        handleFailure(error)
                        continue
                    }
                    status = (error as? SpotifyError)?.message ?? error.localizedDescription
                }
            }
            if !Task.isCancelled { drain = nil }
        }
    }

    private func acceptPlayback(_ observed: PlaybackState) {
        confirmedPlayingTrack = observed.playing && observed.current != nil
        var display = observed
        for command in pending { command.apply(to: &display) }
        playback = display
    }

    private func updateRefresh() {
        refresh?.cancel()
        refresh = nil
        if visible, expanded, let embedded, drain == nil, canControl {
            let revision = revision
            refresh = Task {
                guard let observed = try? await embedded.read(), !Task.isCancelled,
                      self.revision == revision, drain == nil else { return }
                acceptPlayback(observed)
            }
            return
        }
        guard visible, connected, !standalone, !denied else { return }
        refresh = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshPlayback()
                let interval = self?.expanded == true ? 3 : 12
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func refreshPlayback() async {
        guard drain == nil else { return }
        let revision = revision
        do {
            if needsAuthorization {
                try await spotify.authorize()
                guard !Task.isCancelled else { return }
                needsAuthorization = false
            }
            let observed = try await spotify.read()
            guard !Task.isCancelled, self.revision == revision, drain == nil else { return }
            acceptPlayback(observed)
            canControl = true
            status = nil
        } catch {
            guard !Task.isCancelled, self.revision == revision, drain == nil else { return }
            handleFailure(error)
        }
    }

    private func handleFailure(_ error: any Error) {
        canControl = false
        confirmedPlayingTrack = false
        playback = PlaybackState(playing: false, volume: 0, live: true)
        status = (error as? SpotifyError)?.message ?? error.localizedDescription
        if let failure = error as? SpotifyError, case .denied = failure {
            denied = true
            refresh?.cancel()
        }
    }
}
