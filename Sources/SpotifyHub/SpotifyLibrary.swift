import Foundation

enum LibraryCollection {
    case liked, pin(PinnedPlaylist)

    var title: String {
        switch self {
        case .liked: "Liked Songs"
        case .pin(let pin): pin.label
        }
    }

    var path: String {
        switch self {
        case .liked: "/v1/me/tracks"
        case .pin(let pin): "/v1/playlists/\(pin.id)/items"
        }
    }
}

struct LibraryRow: Identifiable, Sendable {
    let id: Int
    let title: String
    let artist: String
    let uri: String?
}

struct LibraryPage {
    let rows: [LibraryRow]
    let nextOffset: Int?

    private struct Response: Decodable {
        let items: [Item?]
        let offset: Int
        let next: String?
    }

    private struct Item: Decodable {
        let item: Song?
        let track: Song?
        let is_local: Bool?
    }

    private struct Song: Decodable {
        struct Artist: Decodable { let name: String }
        let name: String?
        let artists: [Artist]?
        let uri: String?
        let type: String?
        let is_local: Bool?
        let is_playable: Bool?
        let restrictions: [String: String]?
    }

    static func decode(_ data: Data, offset: Int) throws -> Self {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.offset == offset, offset >= 0, offset <= Int.max - response.items.count else {
            throw LibraryFailure.invalidPage
        }
        let rows = response.items.enumerated().map { index, wrapper in
            let song = wrapper?.item ?? wrapper?.track
            let candidate = song?.uri
            let playable = wrapper?.is_local != true && song?.is_local != true &&
                song?.is_playable != false && song?.restrictions?.isEmpty != false &&
                song?.type != "episode" && candidate?.hasPrefix("spotify:track:") == true
            return LibraryRow(id: offset + index, title: song?.name ?? "Unavailable track",
                              artist: song?.artists?.map(\.name).joined(separator: ", ") ?? "",
                              uri: playable ? candidate : nil)
        }
        var nextOffset: Int?
        if let next = response.next {
            guard let query = URLComponents(string: next)?.queryItems,
                  let value = query.first(where: { $0.name == "offset" })?.value,
                  let parsed = Int(value), parsed >= offset + rows.count, parsed > offset else {
                throw LibraryFailure.invalidPage
            }
            nextOffset = parsed
        }
        return Self(rows: rows, nextOffset: nextOffset)
    }
}

enum LibraryFailure: LocalizedError {
    case consent, expired, denied, unavailablePlaylist, limited(Int?), invalidPage, http(Int)
    case gateway(Int)

    var needsAuthorization: Bool {
        switch self {
        case .consent, .expired: true
        default: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .consent: "Authorize Spotify to give the hub permission to read Liked Songs."
        case .expired: "Spotify authorization expired. Authorize Spotify again."
        case .denied: "Spotify Development Mode only lists tracks in playlists you own or collaborate on."
        case .unavailablePlaylist: "Spotify could not find or list this playlist. Development Mode only lists tracks in playlists you own or collaborate on."
        case .limited(let seconds): seconds.map { "Spotify rate limited this request. Retry in \($0)s." } ?? "Spotify rate limited this request. Try again later."
        case .invalidPage: "Spotify returned an invalid library page. Refresh the list."
        case .http(let status): "Spotify could not load this collection (HTTP \(status))."
        case .gateway(let status): "Spotify did not return the next page (HTTP \(status)). Retry Tracks to continue."
        }
    }
}

struct PlaybackStart: Encodable {
    struct Offset: Encodable { let position: Int }
    var context_uri: String?
    var offset: Offset?
    var uris: [String]?
}
