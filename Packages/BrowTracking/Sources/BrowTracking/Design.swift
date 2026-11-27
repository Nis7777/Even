import Foundation
import simd

public enum BrowStyle: CaseIterable { case natural, softArch, definedArch, straight, bold, lifted }
public struct BrowAdjustment {
    public var lift: Float = 0
    public var thickness: Float = 1
    public var tail: Float = 1
    public init() {}
}

extension BrowCamera {
    /// Rebuild from the measured baseline so repeated slider changes do not accumulate distortion.
    public func style(_ style: BrowStyle, left: BrowAdjustment, right: BrowAdjustment) {
        changeDesign { mesh,base in
            var next = base
            for side in 0..<2 {
                let points = base.sides[side].compactMap { $0.point(mesh.vertices) }
                let n = points.count/2
                guard n == Observe.samples else { return nil }
                let adjustment = [left,right][side]
                let span = abs(points[n-1].x-points[0].x)
                var pins = [SkinPin]()
                for i in points.indices {
                    let j = min(i,points.count-1-i), t = Float(j)/Float(n-1)
                    let mid = (points[j]+points[points.count-1-j])*0.5
                    let peak = exp(-pow((t-0.64)/0.22,2))
                    var rise = min(0.14,max(-0.14,adjustment.lift))*peak
                    var thick = min(1.8,max(0.5,adjustment.thickness))
                    switch style {
                    case .natural: break
                    case .softArch: rise += 0.035*peak
                    case .definedArch: rise += 0.07*peak*peak
                    case .straight: rise -= 0.065*peak
                    case .bold: thick *= 1.3
                    case .lifted: rise += 0.10*t*t
                    }
                    var p = points[i]
                    p.y = mid.y + (p.y-mid.y)*thick + rise*span
                    p.x += (points[n-1].x-points[0].x)*max(0,t-0.6)*(min(1.5,max(0.5,adjustment.tail))-1)
                    guard let pin = mesh.pin(mesh.project(p)) else { return nil }
                    pins.append(pin)
                }
                next.sides[side] = pins
            }
            return next
        }
    }

    public func mirrorLeftToRight() {
        changeCurrent { mesh,shape in
            var copy = shape
            let reflected = shape.sides[0].compactMap { pin -> SkinPin? in
                guard var p = pin.point(mesh.vertices) else { return nil }
                p.x = -p.x
                return mesh.pin(mesh.project(p))
            }
            guard reflected.count == shape.sides[0].count else { return nil }
            copy.sides[1] = reflected
            return copy
        }
    }
}

