#if DEBUG
import UIKit

/// Debug-only fixture camera provider for UI tests and simulator walkthroughs.
/// Never compiled into release builds, so fixture imagery and simulated scores cannot ship.
enum Fixtures {
    static func frozenFrame() -> FrozenFrame? {
        guard let image = UIImage(named: "StudioPortrait")?.cgImage else { return nil }
        let sx = CGFloat(image.width) / StudioPortraitArt.size.width
        let sy = CGFloat(image.height) / StudioPortraitArt.size.height
        // Unmirrored still: the wearer's left brow is on the image's right.
        let contours = [StudioPortraitArt.brows[1], StudioPortraitArt.brows[0]].map { ring in
            ring.map { CGPoint(x: $0.x * sx, y: $0.y * sy) }
        }
        return FrozenFrame(image: image, contours: contours, metrics: metrics,
                           viewSnapshot: UIImage(cgImage: image), date: Date())
    }

    static let metrics = NeutralMetrics(left: [9.5, 6.0, 22.0, 18.0, 7.0], right: [8.5, 5.0, 21.0, 16.5, 7.5],
                                        residualPixels: [1.5, 1.8])
}
#endif
