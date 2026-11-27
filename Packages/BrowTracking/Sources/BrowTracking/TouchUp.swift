import UIKit
import simd

/// Sample sites anchored to the exterior band of one saved design. Store with its profile revision.
public struct TouchUpReference: Codable {
    public let revision: UUID
    public let sites: [[SkinPin]]
    public let darkness: [[Float]]
}

private struct GrayImage {
    let width: Int
    let height: Int
    var samples: [UInt8]
    init?(_ image: CGImage) {
        width = image.width; height = image.height
        var data = [UInt8](repeating:0,count:image.width*image.height)
        let ok = data.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data:bytes.baseAddress,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(image,in:CGRect(x:0,y:0,width:CGFloat(image.width),height:CGFloat(image.height))); return true
        }
        guard ok else { return nil }
        samples = data
    }
    func darkness(_ p: V2) -> Float? {
        let x = Int(p.x), y = Int(p.y)
        guard x >= 4,y >= 4,x < width-4,y < height-4 else { return nil }
        let center = Float(samples[y*width+x])
        let neighbors = [(-4,0),(4,0),(0,-4),(0,4)].map { Float(samples[(y+$0.1)*width+x+$0.0]) }.sorted()
        return (neighbors[2]-center)/max(32,neighbors[2])
    }
}

extension BrowCamera {
    public func touchUpReference(revision: UUID) -> TouchUpReference? {
        guard let (mesh,_,shape,image) = lockedFrame(), let gray = GrayImage(image) else { return nil }
        var sites = [[SkinPin]](), values = [[Float]]()
        for side in shape.sides {
            let ring = side.compactMap { $0.point(mesh.vertices).map(mesh.project) }
            guard ring.count == Observe.samples*2 else { return nil }
            var pins = [SkinPin](), darkness = [Float]()
            for edge in ring.indices {
                let a = ring[edge], b = ring[(edge+1)%ring.count], d = b-a
                guard simd_length(d)>1 else { continue }
                let normal = simd_normalize(V2(-d.y,d.x))
                for j in 0..<max(1,Int(simd_length(d)/3)) {
                    let t = Float(j)*3/simd_length(d)
                    for distance: Float in [3,6,9] {
                        for sign: Float in [-1,1] {
                            let p = a+t*d+normal*(sign*distance)
                            guard !Observe.contains(p,ring), let value = gray.darkness(p), let pin = mesh.pin(p) else { continue }
                            pins.append(pin); darkness.append(value)
                        }
                    }
                }
            }
            sites.append(pins); values.append(darkness)
        }
        return TouchUpReference(revision:revision,sites:sites,darkness:values)
    }

    /// Candidate new dark detail. Recheck across successive locked observations before presentation.
    public func touchUpCandidates(_ baseline: TouchUpReference,revision: UUID) -> [[CGPoint]]? {
        guard revision == baseline.revision, baseline.sites.count == 2, baseline.darkness.count == 2,
              let (mesh,_,shape,image) = lockedFrame(), let gray = GrayImage(image) else { return nil }
        var result = [[CGPoint]]()
        for s in 0..<2 {
            guard baseline.sites[s].count == baseline.darkness[s].count else { return nil }
            let ring = shape.sides[s].compactMap { $0.point(mesh.vertices).map(mesh.project) }
            var changed = [CGPoint]()
            for (pin,old) in zip(baseline.sites[s],baseline.darkness[s]) {
                guard let pos = pin.point(mesh.vertices) else { return nil }
                let px = mesh.project(pos)
                guard !Observe.contains(px,ring), let new = gray.darkness(px), new>0.18,new-old>0.16,
                      let viewPoint = displayPoint(px) else { continue }
                changed.append(viewPoint)
            }
            result.append(changed)
        }
        return result
    }
}

