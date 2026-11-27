import BrowTracking
import UIKit

extension StyleID {
    var engine: BrowStyle {
        switch self {
        case .natural: .natural
        case .softArch: .softArch
        case .definedArch: .definedArch
        case .straight: .straight
        case .bold: .bold
        case .lifted: .lifted
        }
    }
}

extension SideAdjustment {
    var engine: BrowAdjustment {
        var a = BrowAdjustment()
        a.lift = lift; a.thickness = thickness; a.tail = tail
        return a
    }
}

extension Side {
    var engine: BrowSide { self == .left ? .left : .right }
}

extension ShadeSetting {
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
    static let fallback = ShadeSetting(red: 0.29, green: 0.21, blue: 0.17)
}

extension CameraController {
    /// Rebuilds from the measured (or mapped) baseline so repeated changes do not accumulate.
    func apply(_ design: StyleDesign) {
        camera.style(design.style.engine, left: design.left.engine, right: design.right.engine)
    }

    /// Crop of the current view snapshot around both brows, for picker tiles.
    func browTile() -> UIImage? {
        guard let image = camera.snapshot() else { return nil }
        let points = camera.handlePositions(side: .left) + camera.handlePositions(side: .right)
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return image }
        let pad = (maxX - minX) * 0.12
        var rect = CGRect(x: minX - pad, y: minY - pad * 1.6, width: maxX - minX + pad * 2, height: maxY - minY + pad * 3.2)
        rect = rect.intersection(CGRect(origin: .zero, size: image.size))
        let s = image.scale
        guard let cg = image.cgImage?.cropping(to: CGRect(x: rect.minX * s, y: rect.minY * s, width: rect.width * s, height: rect.height * s))
        else { return image }
        return UIImage(cgImage: cg, scale: s, orientation: .up)
    }
}
