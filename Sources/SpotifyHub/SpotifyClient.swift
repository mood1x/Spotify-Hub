import AppKit
import Carbon

enum SpotifyError: Error {
    case closed, denied, unsupported, playbackUnconfirmed, event(Int)

    var message: String {
        switch self {
        case .closed: "Open Spotify to control playback."
        case .denied: "Allow Spotify Hub in System Settings → Privacy & Security → Automation."
        case .unsupported: "Spotify did not respond to this playback command."
        case .playbackUnconfirmed: "Spotify did not confirm the playback change. Try again in Spotify."
        case .event(let code): "Spotify could not complete the request (\(code)). Try again in Spotify."
        }
    }

    static func from(_ code: Int) -> Self {
        switch code {
        case -1743, -1744: .denied
        case -600, -609: .closed
        case -1708, -1712: .unsupported
        default: .event(code)
        }
    }
}

actor SpotifyClient: PlaybackClient {
    private var lastAudibleVolume = 65

    func authorize() throws {
        try Task.checkCancellation()
        let target = try target()
        guard let descriptor = target.aeDesc else { throw SpotifyError.closed }
        let result = AEDeterminePermissionToAutomateTarget(descriptor, typeWildCard, typeWildCard, true)
        guard result == noErr else { throw SpotifyError.from(Int(result)) }
    }

    func read() throws -> PlaybackState {
        try Task.checkCancellation()
        return try read(target())
    }

    func perform(_ command: PlaybackCommand) async throws -> PlaybackState {
        try Task.checkCancellation()
        let target = try target()
        switch command {
        case .seek(let position, let expected):
            let before = try read(target)
            guard before.timeline?.target == expected, let duration = before.timeline?.duration else { return before }
            let seconds = min(position, max(0, duration - 0.001))
            try send("core", "setd", to: target, parameters: [
                ("----", try specifier("pPos")),
                ("data", NSAppleEventDescriptor(double: seconds))
            ])
            let deadline = ContinuousClock.now + .seconds(2)
            repeat {
                try await Task.sleep(for: .milliseconds(100))
                let observed = try read(target)
                if observed.timeline?.target != expected || abs(observed.position - seconds) < 2 { return observed }
            } while ContinuousClock.now < deadline
            throw SpotifyError.playbackUnconfirmed
        case .previous: try send("spfy", "Prev", to: target)
        case .next: try send("spfy", "Next", to: target)
        case .setPlaying(let playing):
            try send("spfy", playing ? "Play" : "Paus", to: target)
            // Spotify can acknowledge the command before its player state updates.
            try await confirmPlayback(playing, target: target)
            return try read(target, confirmedPlaying: playing)
        case .setVolume(let volume): try setVolume(volume, target: target)
        case .toggleMute:
            let volume = Int(try property("pVol", target: target).int32Value)
            if volume > 0 { lastAudibleVolume = volume }
            try setVolume(volume > 0 ? 0 : lastAudibleVolume, target: target)
        case .playPlaylist(let uri):
            let playlist = NSAppleEventDescriptor(string: uri)
            try send("spfy", "PCtx", to: target, parameters: [("----", playlist), ("cotx", playlist)])
        case .playlist, .playPlaylistTrack, .playTracks: throw SpotifyError.unsupported
        }
        let settleTime: Duration
        if case .playPlaylist = command {
            settleTime = .milliseconds(850)
        } else {
            settleTime = .milliseconds(180)
        }
        try await Task.sleep(for: settleTime)
        return try read(target)
    }

    private func target() throws -> NSAppleEventDescriptor {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client")
            .first(where: { !$0.isTerminated }) else { throw SpotifyError.closed }
        return NSAppleEventDescriptor(processIdentifier: app.processIdentifier)
    }

    private func confirmPlayback(_ expected: Bool, target: NSAppleEventDescriptor) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        repeat {
            try Task.checkCancellation()
            if try isPlaying(target) == expected { return }
            try await Task.sleep(for: .milliseconds(80))
        } while clock.now < deadline
        throw SpotifyError.playbackUnconfirmed
    }

    private func isPlaying(_ target: NSAppleEventDescriptor) throws -> Bool {
        try property("pPlS", target: target).enumCodeValue == code("kPSP")
    }

    private func read(_ target: NSAppleEventDescriptor, confirmedPlaying: Bool? = nil) throws -> PlaybackState {
        let volume = min(100, max(0, Int(try property("pVol", target: target).int32Value)))
        if volume > 0 { lastAudibleVolume = volume }
        let playing = try confirmedPlaying ?? isPlaying(target)
        let object = try specifier("pTrk")
        let track: Track?
        var progress: PlaybackProgress?
        do {
            let title = try property("pnam", of: object, target: target).stringValue
            let artist = try property("pArt", of: object, target: target).stringValue ?? ""
            let url = (try? property("aUrl", of: object, target: target).stringValue)
                .flatMap(URL.init(string:))
            let uri = try? property("ID  ", of: object, target: target).stringValue
            track = title.flatMap {
                $0.isEmpty ? nil : Track(title: $0, artist: artist, color: "teal", artwork: url, uri: uri)
            }
            if let duration = try? property("pDur", of: object, target: target).int32Value, duration > 0,
               let position = try? property("pPos", target: target).doubleValue, position.isFinite {
                let seekTarget = uri.flatMap { $0.isEmpty ? nil : SeekTarget(device: target.description, track: $0) }
                progress = PlaybackProgress(position: position, duration: Double(duration) / 1_000, target: seekTarget)
            }
        } catch SpotifyError.event(let code) where [-1728, -1700, -1701].contains(code) {
            track = nil
        }
        return PlaybackState(playing: playing, volume: volume, lastAudibleVolume: lastAudibleVolume,
                             liveTrack: track, live: true, progress: progress)
    }

    private func setVolume(_ volume: Int, target: NSAppleEventDescriptor) throws {
        try send("core", "setd", to: target, parameters: [
            ("----", try specifier("pVol")),
            ("data", NSAppleEventDescriptor(int32: Int32(min(100, max(0, volume)))))
        ])
    }

    private func property(_ name: String, of container: NSAppleEventDescriptor? = nil,
                          target: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let reply = try send("core", "getd", to: target, parameters: [("----", try specifier(name, of: container))])
        guard let value = reply.paramDescriptor(forKeyword: code("----")) else {
            throw SpotifyError.event(-1701)
        }
        return value
    }

    private func specifier(_ name: String, of container: NSAppleEventDescriptor? = nil) throws -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code("prop")), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code("prop")), forKeyword: code("form"))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(name)), forKeyword: code("seld"))
        record.setDescriptor(container ?? NSAppleEventDescriptor.null(), forKeyword: code("from"))
        guard let specifier = record.coerce(toDescriptorType: code("obj ")) else {
            throw SpotifyError.unsupported
        }
        return specifier
    }

    @discardableResult
    private func send(_ eventClass: String, _ eventID: String, to target: NSAppleEventDescriptor,
                      parameters: [(String, NSAppleEventDescriptor)] = []) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: code(eventClass), eventID: code(eventID),
                                           targetDescriptor: target, returnID: -1, transactionID: 0)
        for (name, value) in parameters { event.setParam(value, forKeyword: code(name)) }
        let reply: NSAppleEventDescriptor
        do {
            reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 5)
        } catch {
            throw SpotifyError.from((error as NSError).code)
        }
        if let error = reply.paramDescriptor(forKeyword: code("errn")), error.int32Value != 0 {
            throw SpotifyError.from(Int(error.int32Value))
        }
        return reply
    }

    private func code(_ value: String) -> UInt32 {
        value.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}
