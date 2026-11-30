import CoreGraphics
import Foundation

struct HubPresentation: Equatable {
    static let restingSize: CGFloat = 48
    static let playerSize = CGSize(width: 340, height: 200)

    static let libraryHeight: CGFloat = 420

    var progress: CGFloat = 0
    var libraryExtension: CGFloat = 0
    var radius: CGFloat = restingSize / 2
    var glyphOffset: CGSize = .zero
    var playerOffset: CGSize = .zero

    var glyphOpacity: Double { Double(1 - Self.ease(progress, from: 0.03, to: 0.48)) }
    var playerOpacity: Double { Double(Self.ease(progress, from: 0.90, to: 0.98)) }
    var controlsReady: Bool { progress >= 0.98 }

    static func layout(progress: CGFloat, libraryProgress: CGFloat = 0, anchor: CGPoint, visible: CGRect) -> (CGRect, Self) {
        let p = min(1, max(0, progress))
        let rest = restingSize
        let widthProgress = p + 0.78 * p * (1 - p)
        let heightProgress = pow(p, 2.2)
        let width = min(visible.width, rest + (playerSize.width - rest) * widthProgress)
        let playerHeight = min(visible.height, rest + (playerSize.height - rest) * heightProgress)
        let requestedExtension = (libraryHeight - playerSize.height) * min(1, max(0, libraryProgress)) * heightProgress
        let height = min(visible.height, playerHeight + requestedExtension)
        let libraryExtension = height - playerHeight
        let left = anchor.x - visible.minX
        let right = visible.maxX - anchor.x + rest
        let down = anchor.y - visible.minY
        let up = visible.maxY - anchor.y + rest
        let growsLeft = left >= playerSize.width || left >= right
        let growsDown = down >= playerSize.height || down >= up
        let x = growsLeft ? anchor.x - width : anchor.x - rest
        let playerY = min(visible.maxY - playerHeight,
                          max(visible.minY, growsDown ? anchor.y - playerHeight : anchor.y - rest))
        let y = playerY - libraryExtension
        let frame = CGRect(x: min(visible.maxX - width, max(visible.minX, x)),
                           y: min(visible.maxY - height, max(visible.minY, y)),
                           width: width, height: height)
        let glyphTravel = 9 * ease(p, from: 0, to: 0.48)
        let revealTravel = 10 * (1 - ease(p, from: 0.90, to: 1))
        let radius = min(min(width, height) / 2, 24 + 4 * p + 15 * sin(.pi * p))
        return (frame, Self(
            progress: p, libraryExtension: libraryExtension, radius: radius,
            glyphOffset: CGSize(width: anchor.x - rest / 2 - frame.midX + (growsLeft ? -glyphTravel : glyphTravel),
                                height: frame.midY - (anchor.y - rest / 2)),
            playerOffset: CGSize(width: growsLeft ? revealTravel : -revealTravel,
                                 height: growsDown ? -revealTravel / 2 : revealTravel / 2)
        ))
    }

    private static func ease(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        let t = min(1, max(0, (value - start) / (end - start)))
        return t * t * (3 - 2 * t)
    }
}
