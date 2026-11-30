import Foundation
import Network

@MainActor
final class SpotifyLoopback {
    static let origin = "http://127.0.0.1:8765"
    let playerPath: String
    private let listener: NWListener
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    var onCallback: ((URLComponents) -> Bool)?
    var onFailure: ((String) -> Void)?

    init() throws {
        playerPath = "/player/" + (try SpotifyAuthorizationRequest.random())
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 8765)
        listener = try NWListener(using: parameters)
    }

    func start(onReady: @escaping @MainActor () -> Void) {
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready: onReady()
                case .failed(let error): self?.onFailure?("Could not listen on 127.0.0.1:8765 (\(error)).")
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, self.connections.count < 16 else { connection.cancel(); return }
                self.connections[ObjectIdentifier(connection)] = connection
                connection.start(queue: .main)
                self.receive(connection, prior: Data())
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    self?.close(connection)
                }
            }
        }
        listener.start(queue: .main)
    }

    func stop() {
        listener.cancel()
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
    }

    private func close(_ connection: NWConnection) {
        connections.removeValue(forKey: ObjectIdentifier(connection))?.cancel()
    }

    private func receive(_ connection: NWConnection, prior: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                let request = prior + (data ?? Data())
                if request.count <= 8192, let end = request.range(of: Data("\r\n\r\n".utf8)) {
                    self.respond(connection, headers: String(decoding: request[..<end.lowerBound], as: UTF8.self))
                } else if request.count >= 8192 || done || error != nil {
                    self.close(connection)
                } else {
                    self.receive(connection, prior: request)
                }
            }
        }
    }

    private func respond(_ connection: NWConnection, headers: String) {
        let lines = headers.components(separatedBy: "\r\n")
        let request = lines.first?.split(separator: " ") ?? []
        let hosts = lines.dropFirst().compactMap { line -> String? in
            guard let colon = line.firstIndex(of: ":"), line[..<colon].lowercased() == "host" else { return nil }
            return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let validHost = hosts == ["127.0.0.1:8765"]
        var status = "404 Not Found"
        var content = "Not found."
        var type = "text/plain"
        if validHost, request.count == 3, request[0] == "GET", request[1].hasPrefix("/"),
           let target = URLComponents(string: String(request[1])), target.host == nil {
            if target.path == playerPath && target.query == nil {
                (status, content, type) = ("200 OK", SpotifyPlayerPage.html.replacingOccurrences(of: "PLAYER_SCRIPT", with: playerPath + "/sdk.js"), "text/html")
            } else if target.path == playerPath + "/sdk.js" && target.query == nil {
                (status, content, type) = ("200 OK", SpotifyPlayerPage.script, "application/javascript")
            } else if target.path == "/callback", onCallback?(target) == true {
                (status, content) = ("200 OK", "Spotify responded. Return to Spotify Hub to see the result.")
            } else if target.path == "/callback" {
                (status, content) = ("400 Bad Request", "This Spotify authorization request is invalid or expired.")
            }
        }
        let csp = "default-src 'none'; script-src 'self' https://sdk.scdn.co https://*.spotify.com; connect-src https://*.spotify.com wss://*.spotify.com https://*.scdn.co; frame-src https://sdk.scdn.co https://*.spotify.com; media-src blob: https://*.spotify.com https://*.scdn.co; worker-src blob:; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'"
        let response = "HTTP/1.1 \(status)\r\nContent-Type: \(type); charset=utf-8\r\nContent-Length: \(content.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: \(csp)\r\nConnection: close\r\n\r\n\(content)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in self?.close(connection) }
        })
    }
}
