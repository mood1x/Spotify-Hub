import AppKit

struct PinnedPlaylist: Identifiable, Codable {
    let id: String
    let label: String

    var uri: URL { URL(string: "spotify:playlist:\(id)")! }

    var url: URL {
        URL(string: "https://open.spotify.com/playlist/\(id)")!
    }

    init?(label: String, link: String) {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let id: String
        if link.hasPrefix("spotify:playlist:") {
            id = String(link.dropFirst("spotify:playlist:".count))
        } else if let url = URL(string: link), url.scheme == "https", url.host == "open.spotify.com",
                  url.pathComponents.dropLast().last == "playlist", let last = url.pathComponents.last {
            id = last
        } else {
            return nil
        }
        guard !label.isEmpty, id.utf8.count == 22, id.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }) else { return nil }
        self.id = id
        self.label = label
    }
}
