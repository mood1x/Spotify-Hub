import AppKit
import SwiftUI

struct HubView: View {
    @FocusState private var searchFocused: Bool
    let model: HubModel
    let open: () -> Void
    let togglePicker: () -> Void
    let volumeEditingChanged: (Bool) -> Void
    let connect: () -> Void
    let editPin: (PinnedPlaylist?) -> Void
    let selectPin: (PinnedPlaylist) -> Void
    let openPin: (PinnedPlaylist) -> Void

    var body: some View {
        let presentation = model.presentation
        let outline = RoundedRectangle(cornerRadius: presentation.radius)
        let artworkRequest = model.artworkRequest
        let tint = model.canControl && model.playback.current != nil ? model.artworkTint : nil
        GlassEffectContainer {
            ZStack {
                if model.visible, presentation.playerOpacity > 0, let tint {
                    ExpandedPlaybackTint(tint: tint, clock: model.effectClock,
                                         active: model.expanded && model.confirmedPlayingTrack)
                        .opacity(presentation.playerOpacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                GlassRim(outline: outline, expansion: presentation.progress)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if presentation.glyphOpacity > 0 {
                    Button(action: open) {
                        RestingGlyph(
                            playing: model.confirmedPlayingTrack,
                            active: model.visible && !model.expanded && presentation.progress < 0.03,
                            tint: tint, clock: model.effectClock
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open Spotify Hub")
                    .opacity(presentation.glyphOpacity)
                    .offset(presentation.glyphOffset)
                    .allowsHitTesting(!model.expanded)
                    .accessibilityHidden(model.expanded)
                }
                if presentation.playerOpacity > 0 || model.expanded {
                    player
                        .frame(width: 308, height: 168 + (model.picker ? presentation.libraryExtension : 0))
                        .opacity(presentation.playerOpacity)
                        .offset(x: presentation.playerOffset.width,
                                y: presentation.playerOffset.height - (model.picker ? 0 : presentation.libraryExtension / 2))
                        .allowsHitTesting(model.expanded && presentation.controlsReady)
                        .accessibilityHidden(!model.expanded || !presentation.controlsReady)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassEffect(.regular, in: outline)
            .clipShape(outline)
        }
        .task(id: artworkRequest) { await model.loadArtwork(artworkRequest) }
    }

    private var player: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if model.picker {
                    let browsingTracks = model.collection != nil
                    let label = browsingTracks ? "Back to library" : "Close library"
                    Button {
                        if browsingTracks {
                            searchFocused = false
                            model.closeCollection()
                        } else {
                            togglePicker()
                        }
                    } label: {
                        Image(systemName: browsingTracks ? "chevron.backward" : "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 60, height: 38)
                    }
                    .buttonStyle(LibraryNavigationButtonStyle())
                    .focusEffectDisabled()
                    .overlay { keyboardOutline(browsingTracks ? -1 : model.playlistCount + 1) }
                    .accessibilityLabel(label)
                    .help(label)
                }
                Text(model.picker ? (model.collection?.title ?? "Library") : "Spotify Hub")
                    .lineLimit(1)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if !model.picker, !model.connected || !model.canControl {
                    Button(model.standalone ? "Authorize Spotify" : (model.connected ? "Retry Spotify" : "Connect Spotify"), action: connect)
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                Spacer(minLength: 0)
            }
            .frame(height: model.picker ? 30 : 20)
            if model.picker {
                if let collection = model.collection { trackBrowser(collection) } else { playlistPicker }
                if model.standalone { playbackButtons }
            } else {
                let track = model.playback.current
                HStack(spacing: 12) {
                    TrackArtwork(track: track, image: model.artworkImage)
                        .frame(width: 56, height: 56)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track?.title ?? "No track playing").font(.headline).lineLimit(1)
                        Text(model.status ?? track?.artist ?? "Start a track in Spotify.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(model.status == nil ? 1 : 3)
                            .help(model.status ?? track?.artist ?? "")
                    }
                }
                .frame(height: 56)
                Spacer(minLength: 0)
                playbackButtons
            }
            scrubbers
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var playbackButtons: some View {
        HStack(spacing: 8) {
            if !model.picker {
                button("music.note.list", "Browse library", index: 0, action: togglePicker)
            }
            Spacer(minLength: 0)
            button("backward.fill", "Previous track", index: model.picker ? -1 : 1) { model.send(.previous) }
                .disabled(!model.canControl)
            button(model.playback.playing ? "pause.fill" : "play.fill",
                   model.playback.playing ? "Pause" : "Play", index: model.picker ? -1 : 2) { model.send(.setPlaying(!model.playback.playing)) }
                .disabled(!model.canControl)
            button("forward.fill", "Next track", index: model.picker ? -1 : 3) { model.send(.next) }
                .disabled(!model.canControl)
            Spacer(minLength: 0)
            let muted = model.playback.volume == 0
            button(muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                   muted ? "Unmute" : "Mute", index: model.picker ? -1 : 4) { model.send(.toggleMute) }
                .disabled(!model.canControl)
        }
    }

    private var playlistPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if model.standalone {
                            playlistRow("Liked Songs", actionTitle: "Browse", label: "Browse Liked Songs", index: 0) {
                                model.browse(.liked)
                            }
                            .id(0)
                        }
                        if model.usesDemoPlaylists {
                            ForEach(Array(MockLibrary.playlists.enumerated()), id: \.element.id) { index, playlist in
                                Button {
                                    model.send(.playlist(index))
                                    togglePicker()
                                } label: {
                                    HStack {
                                        Text(playlist.id)
                                        Spacer()
                                        if model.playback.playlist == index { Image(systemName: "checkmark") }
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: 24)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .overlay { keyboardOutline(index) }
                                .id(index)
                            }
                        } else if model.pins.isEmpty && !model.standalone {
                            Text("Pin a playlist using its Spotify link or URI.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(model.pins.enumerated()), id: \.element.id) { index, pin in
                                HStack(spacing: 8) {
                                    let canPlay = model.connected && model.canControl
                                    let rowIndex = index + (model.standalone ? 1 : 0)
                                    playlistRow(
                                        pin.label,
                                        actionTitle: model.standalone ? "Browse" : (canPlay ? "Play" : "Open in Spotify"),
                                        label: model.standalone ? "Browse \(pin.label)" : (canPlay ? "Play \(pin.label)" : "Open \(pin.label) in Spotify"),
                                        index: rowIndex
                                    ) {
                                        if model.standalone { model.browse(.pin(pin)) } else { selectPin(pin) }
                                    }
                                    if canPlay {
                                        Button { openPin(pin) } label: { Image(systemName: "arrow.up.right") }
                                            .accessibilityLabel("Open \(pin.label) in Spotify")
                                            .help("Open in Spotify")
                                    }
                                    Button { editPin(pin) } label: { Image(systemName: "pencil") }
                                        .accessibilityLabel("Edit \(pin.label)")
                                }
                                .id(index + (model.standalone ? 1 : 0))
                            }
                        }
                    }
                }
                .onChange(of: model.keyboardSelection) { _, selection in
                    if let selection, selection < model.playlistCount { reader.scrollTo(selection) }
                }
            }
            HStack {
                Spacer()
                Button {
                    editPin(nil)
                } label: {
                    Label("Pin Playlist", systemImage: "plus")
                }
                .overlay { keyboardOutline(model.playlistCount) }
            }
        }
    }

    private func playlistRow(_ title: String, actionTitle: String, label: String, index: Int,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                Text(actionTitle).font(.caption)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .overlay { keyboardOutline(index) }
    }

    private func trackBrowser(_ collection: LibraryCollection) -> some View {
        let currentPosition = model.currentLibraryPosition
        let rows = model.visibleLibraryRows
        let prefetchPosition = model.libraryRows.suffix(5).first?.id
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                Button { model.refreshCollection() } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh tracks")
                Spacer()
                if case .pin(let pin) = collection {
                    Button("Play Playlist") { model.send(.playPlaylist(pin.uri.absoluteString)) }
                        .disabled(!model.canControl)
                    Button { openPin(pin) } label: { Image(systemName: "arrow.up.right") }
                        .accessibilityLabel("Open \(pin.label) in Spotify")
                } else {
                    Text("Queues up to 50 loaded tracks").foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            HStack(spacing: 6) {
                TextField("Search tracks", text: Binding(
                    get: { model.libraryQuery },
                    set: { model.libraryQuery = $0 }
                ))
                .focused($searchFocused)
                .onChange(of: model.librarySearchFocusRequest) { searchFocused = true }
                if !model.libraryQuery.isEmpty {
                    Button { model.libraryQuery = ""; searchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            if model.searchingLibrary, model.nextLibraryOffset != nil {
                HStack(spacing: 6) {
                    if model.libraryLoading { ProgressView().controlSize(.small) }
                    Text(model.libraryError == nil ? "Searching collection…" : "Search incomplete")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let status = model.status, model.libraryError == nil {
                Text(status).font(.caption).lineLimit(2).help(status)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if let error = model.libraryError {
                            Text(error).font(.caption)
                            Button(model.libraryNeedsAuthorization ? "Authorize Spotify" : "Retry Tracks") {
                                if model.libraryNeedsAuthorization { connect() } else { model.loadMoreTracks() }
                            }
                            .font(.caption)
                        }
                        if rows.isEmpty, model.nextLibraryOffset == nil, !model.libraryLoading, model.libraryError == nil {
                            Text(model.searchingLibrary ? "No matches" : "No tracks in this collection.").font(.caption)
                        }
                        ForEach(rows) { row in
                            let current = row.id == currentPosition
                            Button { model.playLibraryTrack(at: row.id) } label: {
                                HStack(spacing: 6) {
                                    if current { Image(systemName: "speaker.wave.2.fill") }
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(row.title).lineLimit(1)
                                        Text(row.uri == nil ? "Unavailable" : row.artist)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 5)
                                .frame(height: 30)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(row.uri == nil || !model.canControl)
                            .accessibilityLabel("\(row.title), \(row.artist)\(current ? ", Current track" : "")")
                            .overlay { keyboardOutline(row.id) }
                            .id(row.id)
                            .onAppear {
                                if !model.searchingLibrary, let prefetchPosition,
                                   row.id >= prefetchPosition, model.libraryError == nil {
                                    model.loadMoreTracks()
                                }
                            }
                        }
                        if !model.searchingLibrary, model.libraryLoading {
                            ProgressView().controlSize(.small).accessibilityLabel("Loading tracks")
                        } else if !model.searchingLibrary, model.nextLibraryOffset != nil, model.libraryError == nil {
                            Button("Load More Tracks") { model.loadMoreTracks() }.font(.caption)
                        }
                    }
                }
                .onChange(of: model.keyboardSelection) { _, position in
                    if let position { reader.scrollTo(position) }
                }
                .onChange(of: model.libraryQuery) {
                    if let first = rows.first { reader.scrollTo(first.id, anchor: .top) }
                }
            }
        }
    }

    private var scrubbers: some View {
        let playback = model.playback
        let timeline = playback.timeline
        let target = model.canControl && model.expanded && model.visible ? timeline?.target : nil
        return HStack(alignment: .top, spacing: 14) {
            TimelineView(.animation(minimumInterval: 0.25, paused: !playback.playing || !model.expanded || !model.visible || timeline == nil)) { _ in
                let duration = timeline?.duration ?? 0
                let position = if let scrub = model.scrub, let target, scrub.target == target { scrub.position } else { playback.position }
                VStack(spacing: 0) {
                    PlaybackSlider(
                        label: "Playback progress",
                        value: position,
                        maximum: max(duration, 1),
                        enabled: target != nil,
                        description: timeline == nil ? "Unavailable" : "\(time(position)) elapsed, \(time(duration - position)) remaining",
                        begin: {
                            model.scrub = (target, position)
                            volumeEditingChanged(true)
                        },
                        change: { value in
                            if model.scrub?.target == target { model.scrub?.position = value }
                        },
                        end: { value in
                            defer {
                                model.scrub = nil
                                volumeEditingChanged(false)
                            }
                            if let target, model.scrub?.target == target { model.send(.seek(value, target)) }
                        },
                        adjust: { value in
                            if let target { model.send(.seek(value, target)) }
                        }
                    )
                    .frame(height: 14)
                    HStack {
                        Text(timeline == nil ? "–:––" : time(position))
                        Spacer()
                        Text(timeline == nil ? "–:––" : "−\(time(duration - position))")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .overlay { keyboardOutline(model.picker ? -2 : model.playerCommands.count) }
            }
            volumeSlider
                .frame(width: 66)
        }
        .onChange(of: target) {
            if model.scrub != nil {
                model.scrub?.target = nil
                volumeEditingChanged(false)
            }
        }
        .onChange(of: model.picker) {
            model.scrub = nil
            volumeEditingChanged(false)
        }
        .onDisappear {
            model.scrub = nil
            volumeEditingChanged(false)
        }
    }

    private func time(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds).rounded(.down))
        return "\(whole / 60):\(String(format: "%02d", whole % 60))"
    }

    private var volumeSlider: some View {
        let updateVolume: (Double) -> Void = { value in
            let level = Int(value.rounded())
            if level != model.playback.volume { model.send(.setVolume(level)) }
        }

        return VStack(spacing: 0) {
            PlaybackSlider(
                label: "Playback volume",
                value: Double(model.playback.volume),
                maximum: 100,
                enabled: model.canControl,
                description: "\(model.playback.volume)%",
                begin: { volumeEditingChanged(true) },
                change: updateVolume,
                end: { value in
                    updateVolume(value)
                    volumeEditingChanged(false)
                },
                adjust: updateVolume
            )
            .frame(height: 14)

            Text("\(model.playback.volume)%")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .overlay { keyboardOutline(model.picker ? -2 : model.playerCommands.count + 1) }
    }

    @ViewBuilder
    private func keyboardOutline(_ index: Int) -> some View {
        if model.keyboardSelection == index {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.primary, lineWidth: 2)
                .allowsHitTesting(false)
        }
    }

    private func button(_ icon: String, _ label: String, index: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 36, height: 30)
                .contentShape(Rectangle())
        }
        .overlay { keyboardOutline(index) }
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct LibraryNavigationButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.20 : 0.12),
                        in: .rect(cornerRadius: 6))
            .contentShape(.rect(cornerRadius: 6))
    }
}

private struct GlassRim: View {
    let outline: RoundedRectangle
    let expansion: CGFloat

    var body: some View {
        let width = 1.7 + 1.9 * expansion
        ZStack {
            // Build up the shadow toward the outer edge while leaving the backdrop visible.
            outline.strokeBorder(.black.opacity(0.045), lineWidth: width)
            outline.strokeBorder(.black.opacity(0.07), lineWidth: width * 0.72)
            outline.strokeBorder(
                LinearGradient(
                    colors: [.black.opacity(0.03), .black.opacity(0.20)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: width * 0.42
            )
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(1 - expansion), location: 0.50),
                    .init(color: .black, location: 0.74)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

private struct RestingGlyph: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let playing: Bool
    let active: Bool
    let tint: ArtworkTint?
    let clock: PlaybackEffectClock

    var body: some View {
        let lit = playing && active
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !lit || reduceMotion)) { tick in
            let time = tick.date.timeIntervalSinceReferenceDate
            let pulseTime = lit && !reduceMotion ? time : nil
            ZStack {
                if active, let tint {
                    PlaybackTint(tint: tint, time: reduceMotion ? nil : clock.phase(at: time),
                                 wallTime: clock.wallTime(at: time))
                        .clipShape(Circle())
                }
                WaveMark(pulseTime: pulseTime)
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .frame(width: 23, height: 22)
            }
            .frame(width: 48, height: 48)
        }
        .contentShape(Circle())
    }
}

private struct ExpandedPlaybackTint: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let tint: ArtworkTint
    let clock: PlaybackEffectClock
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !active || reduceMotion)) { tick in
            GeometryReader { geometry in
                let time = tick.date.timeIntervalSinceReferenceDate
                PlaybackTint(tint: tint, time: reduceMotion ? nil : clock.phase(at: time),
                             wallTime: clock.wallTime(at: time), expanded: true)
                    .frame(width: 116, height: 116)
                    .scaleEffect(x: geometry.size.width / 116, y: geometry.size.height / 116)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
        }
    }
}

private struct PlaybackTint: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let tint: ArtworkTint
    let time: TimeInterval?
    let wallTime: TimeInterval
    var expanded = false

    var body: some View {
        if let time {
            let pulsesPerFade: Int64 = 4
            let interval = glyphPulseInterval * Double(pulsesPerFade)
            let firstBeat = Int64(floor(tint.startedAt / interval)) * pulsesPerFade
            let phaseTime = max(0, (tint.fadeOutPhase ?? time) - tint.startedAt) + glyphPulseStart(firstBeat)
            let boundary = Int64(floor(phaseTime / interval)) * pulsesPerFade
            let beat = phaseTime < glyphPulseStart(boundary) ? boundary - pulsesPerFade : boundary
            let start = glyphPulseStart(beat)
            let end = glyphPulseStart(beat + pulsesPerFade)
            let progress = (phaseTime - start) / (end - start)
            if expanded {
                let incoming = (1 - cos(Double.pi * progress)) / 2
                ZStack {
                    if beat != firstBeat {
                        gradient(at: center(for: beat - pulsesPerFade), opacity: 1 - incoming)
                    }
                    gradient(at: center(for: beat), opacity: incoming)
                }
            } else {
                let opacity = (1 - cos(2 * Double.pi * progress)) / 2
                gradient(at: center(for: beat), opacity: opacity)
            }
        } else {
            gradient(at: UnitPoint(x: 0.71, y: 0.32), opacity: 1)
        }
    }

    private func gradient(at center: UnitPoint, opacity: Double) -> RadialGradient {
        let firstColor = tint.palette.first.color
        let secondColor = tint.palette.second.color
        let tail: Double
        if let fadeOutAt = tint.fadeOutAt {
            let remaining = min(1, max(0, ((tint.finishesAt ?? fadeOutAt) - wallTime) / ArtworkTint.fadeOutDuration))
            tail = time == nil ? 0 : (1 - cos(Double.pi * remaining)) / 2
        } else {
            tail = 1
        }
        let intensity = opacity * tail * (reduceTransparency ? 0.7 : 1) * (expanded ? 0.62 : 0.70)
        let radius = (28 + 19 * opacity) * (expanded ? 1.35 : 1)
        return RadialGradient(
            stops: [
                .init(color: firstColor.opacity(0.48 * intensity), location: 0),
                .init(color: secondColor.opacity(0.36 * intensity), location: 0.53),
                .init(color: secondColor.opacity(0.20 * intensity), location: 0.84),
                .init(color: .clear, location: 1)
            ],
            center: center,
            startRadius: 1,
            endRadius: radius
        )
    }

    private func center(for beat: Int64) -> UnitPoint {
        let seed = UInt64(bitPattern: beat) &* 17
        let horizontal = animationNoise(seed)
        let vertical = animationNoise(seed &+ 1)
        if expanded {
            return UnitPoint(x: 0.08 + 0.84 * horizontal, y: 0.08 + 0.84 * vertical)
        }
        let angle = 2 * Double.pi * horizontal
        let radius = 0.13 + 0.19 * vertical
        return UnitPoint(x: 0.5 + radius * cos(angle), y: 0.5 + radius * sin(angle))
    }
}

struct WaveMark: Shape {
    var pulseTime: TimeInterval? = nil

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (index, height) in [0.28, 0.66, 0.94, 0.55, 0.32].enumerated() {
            let x = rect.minX + rect.width * (0.1 + CGFloat(index) * 0.2)
            let scale = pulseTime.map { pulseScale(at: $0, bar: index) } ?? 1
            let half = rect.height * min(height * scale, 1) / 2
            path.move(to: CGPoint(x: x, y: rect.midY - half))
            path.addLine(to: CGPoint(x: x, y: rect.midY + half))
        }
        return path
    }

    private func pulseScale(at time: TimeInterval, bar: Int) -> Double {
        let slot = Int64(floor(time / glyphPulseInterval))
        var pulse = 0.0
        // Look back one slot so the trailing edge can decay across a slot boundary.
        for beat in (slot - 1)...slot {
            let seed = UInt64(bitPattern: beat) &* 13
            let start = glyphPulseStart(beat)
            let accent = 0.20 + 0.80 * pow(animationNoise(seed &+ 1), 1.5)
            let response = animationNoise(seed &+ 2 &+ UInt64(bar))
            let age = time - start - 0.04 * response
            let attack = 0.055
            let release = 0.20 + 0.20 * response
            guard age > 0, age < attack + release else { continue }
            let envelope = age < attack
                ? sin((.pi / 2) * age / attack)
                : pow(cos((.pi / 2) * (age - attack) / release), 2)
            pulse += accent * (0.55 + 0.65 * response) * envelope
        }
        return 0.32 + pulse
    }

}

private let glyphPulseInterval = 0.46

private func glyphPulseStart(_ beat: Int64) -> TimeInterval {
    Double(beat) * glyphPulseInterval + 0.13 * animationNoise(UInt64(bitPattern: beat) &* 13)
}

private func animationNoise(_ seed: UInt64) -> Double {
    var value = seed &+ 0x9E3779B97F4A7C15
    value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
    value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
    value ^= value >> 31
    return Double(value & 0xFFFF) / Double(0xFFFF)
}


private struct PlaybackSlider: NSViewRepresentable {
    let label: String
    let value: Double
    let maximum: Double
    let enabled: Bool
    let description: String
    let begin: () -> Void
    let change: (Double) -> Void
    let end: (Double) -> Void
    let adjust: (Double) -> Void

    func makeNSView(context: Context) -> PlaybackSliderControl {
        let slider = PlaybackSliderControl()
        slider.controlSize = .mini
        slider.isContinuous = true
        slider.target = slider
        slider.action = #selector(PlaybackSliderControl.changed)
        slider.setAccessibilityLabel(label)
        return slider
    }

    func updateNSView(_ slider: PlaybackSliderControl, context: Context) {
        slider.handlers = self
        slider.isEnabled = enabled
        if !slider.trackingPointer {
            slider.maxValue = maximum
            slider.doubleValue = value
        }
        slider.setAccessibilityValueDescription(description)
    }
}

private final class PlaybackSliderControl: NSSlider {
    var handlers: PlaybackSlider?
    private(set) var trackingPointer = false

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let handlers else { return }
        trackingPointer = true
        handlers.begin()
        super.mouseDown(with: event)
        trackingPointer = false
        handlers.end(doubleValue)
    }

    @objc func changed() {
        if trackingPointer {
            handlers?.change(doubleValue)
        } else {
            handlers?.adjust(doubleValue)
        }
    }
}
