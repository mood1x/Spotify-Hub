import SwiftUI
import ImageIO

struct ArtworkPalette: Sendable {
    struct Tone: Sendable {
        let hue: Double
        let saturation: Double
        let brightness: Double

        var color: Color { Color(hue: hue, saturation: saturation, brightness: brightness) }
    }

    let first: Tone
    let second: Tone

    static func extract(from data: Data) -> Self? {
        let size = 24
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: size
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: size, height: size))

        var bins = Array(repeating: (weight: 0.0, hue: 0.0, saturation: 0.0, brightness: 0.0), count: 12)
        var brightnessSum = 0.0
        var count = 0
        for index in stride(from: 0, to: size * size * 4, by: 4) {
            guard pixels[index + 3] >= 224 else { continue }
            let alpha = Double(pixels[index + 3])
            let color = NSColor(srgbRed: Double(pixels[index]) / alpha, green: Double(pixels[index + 1]) / alpha,
                                blue: Double(pixels[index + 2]) / alpha, alpha: 1)
            let brightness = color.brightnessComponent
            let saturation = color.saturationComponent
            brightnessSum += brightness
            count += 1
            guard saturation > 0.16, brightness > 0.22 else { continue }
            let hue = color.hueComponent
            let bin = min(bins.count - 1, Int(hue * Double(bins.count)))
            let weight = saturation * brightness
            bins[bin].weight += weight
            bins[bin].hue += hue * weight
            bins[bin].saturation += saturation * weight
            bins[bin].brightness += brightness * weight
        }

        guard count > 0 else { return nil }
        let ranked = bins.indices.sorted { bins[$0].weight > bins[$1].weight }
        let primary = ranked[0]
        guard bins[primary].weight > 0 else {
            let level = brightnessSum / Double(count)
            return Self(first: Tone(hue: 0, saturation: 0, brightness: 0.35 + 0.60 * level),
                        second: Tone(hue: 0, saturation: 0, brightness: 0.47 + 0.48 * level))
        }
        func tone(_ index: Int) -> Tone {
            let bin = bins[index]
            return Tone(hue: bin.hue / bin.weight, saturation: min(0.86, bin.saturation / bin.weight),
                        brightness: max(0.58, bin.brightness / bin.weight))
        }
        let first = tone(primary)
        let secondary = ranked.first {
            let distance = abs($0 - primary)
            return min(distance, bins.count - distance) >= 2 && bins[$0].weight >= bins[primary].weight * 0.18
        }
        let second = secondary.map(tone) ?? Tone(hue: first.hue, saturation: first.saturation * 0.65,
                                                 brightness: min(1, first.brightness + 0.13))
        return Self(first: first, second: second)
    }
}

actor ArtworkCache {
    static let shared = ArtworkCache()

    struct Entry: Sendable {
        let data: Data
        let palette: ArtworkPalette?
    }

    private var images: [URL: Entry] = [:]
    private var order: [URL] = []
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()

    func image(at url: URL) async -> Entry? {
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
            let entry = Entry(data: data, palette: ArtworkPalette.extract(from: data))
            images[url] = entry
            return entry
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
