import SwiftUI

struct HubView: View {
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
        GlassEffectContainer {
            ZStack {
                if presentation.glyphOpacity > 0 {
                    Button(action: open) {
                        WaveMark()
                            .stroke(.primary, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                            .frame(width: 23, height: 22)
                            .frame(width: 48, height: 48)
                            .contentShape(Circle())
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
            .clipped()
            .glassEffect(.regular, in: .rect(cornerRadius: presentation.radius))
        }
    }

    private var player: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if model.picker {
                    if model.collection == nil {
                        button("xmark", "Close library", index: model.playlistCount + 1, action: togglePicker)
                    } else {
                        button("chevron.backward", "Back to library", index: -1) { model.closeCollection() }
                    }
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
                        .task(id: track?.artwork) {
                            await model.loadArtwork(track?.artwork)
                        }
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
                volumeSlider.disabled(!model.canControl)
            }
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
                        if model.libraryRows.isEmpty, !model.libraryLoading, model.libraryError == nil {
                            Text("No tracks in this collection.").font(.caption)
                        }
                        ForEach(model.libraryRows.indices, id: \.self) { index in
                            let row = model.libraryRows[index]
                            let current = row.id == currentPosition
                            Button { model.playLibraryTrack(at: index) } label: {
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
                            .overlay { keyboardOutline(index) }
                            .id(index)
                            .onAppear {
                                if index >= model.libraryRows.count - 5, model.libraryError == nil {
                                    model.loadMoreTracks()
                                }
                            }
                        }
                        if model.libraryLoading {
                            ProgressView().controlSize(.small).accessibilityLabel("Loading tracks")
                        } else if model.nextLibraryOffset != nil, model.libraryError == nil {
                            Button("Load More Tracks") { model.loadMoreTracks() }.font(.caption)
                        }
                    }
                }
                .onChange(of: model.keyboardSelection) { _, index in
                    if let index, model.libraryRows.indices.contains(index) { reader.scrollTo(index) }
                }
            }
        }
    }

    private var volumeSlider: some View {
        let volume = Binding(
            get: { Double(model.playback.volume) },
            set: { model.send(.setVolume(Int($0))) }
        )

        return HStack(spacing: 10) {
            Slider(value: volume, in: 0...100, step: 1, onEditingChanged: volumeEditingChanged) {
                Text("Playback volume")
            }
            .labelsHidden()
            .accessibilityValue("\(model.playback.volume)%")

            Text("\(model.playback.volume)%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 4)
        .frame(height: 24)
        .overlay { keyboardOutline(model.playerCommands.count) }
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

struct WaveMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (index, height) in [0.28, 0.66, 0.94, 0.55, 0.32].enumerated() {
            let x = rect.minX + rect.width * (0.1 + CGFloat(index) * 0.2)
            let half = rect.height * height / 2
            path.move(to: CGPoint(x: x, y: rect.midY - half))
            path.addLine(to: CGPoint(x: x, y: rect.midY + half))
        }
        return path
    }
}
