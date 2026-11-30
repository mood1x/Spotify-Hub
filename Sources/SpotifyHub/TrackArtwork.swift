import SwiftUI

actor ArtworkCache {
    static let shared = ArtworkCache()

    private var images: [URL: Data] = [:]
    private var order: [URL] = []
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()

    func image(at url: URL) async -> Data? {
        guard url.scheme == "https", let host = url.host,
              host == "scdn.co" || host.hasSuffix(".scdn.co") else { return nil }
        if let cached = images[url] { return cached }

        do {
            let (bytes, response) = try await session.bytes(from: url)
            let limit = 512 * 1024
            guard let response = response as? HTTPURLResponse, response.statusCode == 200,
                  response.mimeType?.hasPrefix("image/") == true,
                  response.expectedContentLength <= limit else { return nil }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { return nil }
                data.append(byte)
            }
            try Task.checkCancellation()
            if images[url] == nil {
                order.append(url)
                if order.count > 12 { images.removeValue(forKey: order.removeFirst()) }
            }
            images[url] = data
            return data
        } catch {
            return nil
        }
    }
}

struct TrackArtwork: View {
    let track: Track?
    let image: NSImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill((track?.tint ?? Color.gray).gradient)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    WaveMark()
                        .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .frame(width: 25, height: 23)
                }
            }
            .clipShape(.rect(cornerRadius: 12))
    }
}
