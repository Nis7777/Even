import ARKit
import simd

struct FrameOutput {
    let rings: [[V2]]
    let strays: [V2]
    let result: TrackingResult
}

struct LocalFilter {
    var value: V3
    var speed = V3.zero
    var time: Double
    mutating func sample(_ p: V3, _ now: Double) -> V3 {
        let dt = Float(max(0.001,min(0.25,now-time)))
        func alpha(_ hz: Float) -> Float { 1/(1+1/(2*Float.pi*hz*dt)) }
        speed += alpha(1)*((p-value)/dt-speed)
        value += alpha(1.8+18*simd_length(speed))*(p-value)
        time = now
        return value
    }
}

final class Tracker {
    var target: BrowShape? { didSet { filters = [[],[]] } }
    private(set) var base: BrowShape?
    private var measurement: BrowMeasurements?
    private var identity: UUID?
    private var holds = [[[V3]]]()
    private var start = 0.0
    private var lastVision = -Double.infinity
    private var residuals: [Float?] = [nil,nil]
    private var valid = [false,false]
    private var badSince: Double?
    private var previousPosition: V3?
    private var previousRotation: simd_quatf?
    private var turned = [false,false]
    private var filters: [[LocalFilter]] = [[],[]]
    private var previousCandidates: [[V2]] = [[],[]]
    private var stableCandidates: [[V2]] = [[],[]]

    func reset() {
        target = nil
        base = nil; measurement = nil; identity = nil; holds = []
        lastVision = -.infinity; badSince = nil; previousPosition = nil; previousRotation = nil
        valid = [false,false]; residuals = [nil,nil]; turned = [false,false]
        filters = [[],[]]; previousCandidates = [[],[]]; stableCandidates = [[],[]]
    }
    func manual(_ shape: BrowShape, _ values: BrowMeasurements, identity id: UUID) {
        guard identity == id else { return }
        base = shape; target = nil; measurement = values
        holds = []; valid = [false,false]; turned = [false,false]
        badSince = nil; lastVision = -.infinity
    }

    func update(_ frame: ARFrame,_ anchor: ARFaceAnchor,_ mesh: FaceFrame,_ luma: Luma,_ strays: Bool) -> FrameOutput {
        let now = frame.timestamp
        if identity != anchor.identifier { reset(); identity = anchor.identifier }
        let pose = mesh.view
        let position = V3(pose.columns.3.x,pose.columns.3.y,pose.columns.3.z)
        let rotation = simd_quatf(pose)
        let cameraInFace = pose.inverse.columns.3
        let yaw = atan2(cameraInFace.x,cameraInFace.z)
        func output(_ state: TrackingState,_ progress: Float = 0,_ rings: [[V2]] = [[],[]],_ dots: [V2] = [], hint: String? = nil) -> FrameOutput {
            let visible = [BrowSide.left,.right].filter { !rings[$0.rawValue].isEmpty }
            return FrameOutput(rings:rings,strays:dots,result:TrackingResult(state:state,progress:progress,visibleSides:visible,measurements:measurement,shape:base == nil ? nil : (target ?? base),residualPixels:residuals,guidance:hint))
        }
        guard case .normal = frame.camera.trackingState else { reset(); return output(.lookingForFace) }
        let observing = now-lastVision >= (base == nil ? 0.055 : 0.115)
        let obs: [[V2]?] = observing ? Observe.rings(frame.capturedImage,luma) : [nil,nil]
        if observing { lastVision = now }
        if base == nil {
            guard observing else { return output(.holdStill,min(1,Float(holds.count)/24)) }
            let steady = previousPosition.map { simd_distance(position,$0) < 0.005 } ?? true
            let angle = previousRotation.map { abs(simd_dot(rotation.vector,$0.vector)) > 0.9995 } ?? true
            previousPosition = position; previousRotation = rotation
            let relaxed = [ARFaceAnchor.BlendShapeLocation.browInnerUp,.browDownLeft,.browDownRight,.browOuterUpLeft,.browOuterUpRight].allSatisfy { (anchor.blendShapes[$0]?.floatValue ?? 0) < 0.4 }
            guard (0.25...0.48).contains(-position.z) else { holds = []; return output(.holdStill,hint:"Hold the phone about 30–40 cm away.") }
            guard steady, angle, relaxed, abs(yaw)<0.17 else { holds = []; return output(.holdStill,hint:"Look straight ahead and relax your forehead.") }
            guard let left = obs[0], let right = obs[1] else { holds = []; return output(.holdStill,hint:"Show both brows in even light.") }
            let local = [left,right].map { $0.compactMap { mesh.pin($0)?.point(mesh.vertices) } }
            guard local.allSatisfy({ $0.count == Observe.samples*2 }) else { holds = []; return output(.holdStill) }
            if holds.isEmpty { start = now }
            holds.append(local)
            guard now-start >= 2, holds.count >= 12 else { return output(.holdStill,min(1,Float(now-start)/2)) }
            var fitted = [[SkinPin]](), values = [[Float]]()
            for side in 0..<2 {
                var points = [V3]()
                for i in local[side].indices {
                    var median = V3.zero
                    for axis in 0..<3 {
                        let samples = holds.map { $0[side][i][axis] }.sorted()
                        median[axis] = samples[samples.count/2]
                    }
                    points.append(median)
                }
                let pins = points.compactMap { mesh.pin(mesh.project($0)) }
                guard pins.count == points.count else { holds = []; return output(.holdStill) }
                fitted.append(pins); values.append(metrics(points))
            }
            base = BrowShape(version:1,sides:fitted)
            measurement = BrowMeasurements(left:values[0],right:values[1])
            holds = []; valid = [true,true]
        }
        guard let base else { return output(.holdStill) }
        if let t = target, t.version != 1 || t.sides.count != 2 || !t.sides.allSatisfy({ $0.count == Observe.samples*2 && $0.allSatisfy { $0.point(mesh.vertices) != nil } }) { target = nil }
        let shape = target ?? base
        var rings = [[V2]](), dots = [V2]()
        for side in 0..<2 {
            if observing {
                let original = base.sides[side].compactMap { $0.point(mesh.vertices).map(mesh.project) }
                if let live = obs[side], live.count == original.count {
                    let errors = zip(live,original).map { simd_distance($0.0,$0.1) }.sorted()
                    let residual = errors[errors.count*4/5]
                    residuals[side] = residual
                    let span = (live.map(\.x).max() ?? 0)-(live.map(\.x).min() ?? 0)
                    valid[side] = residual < max(3,span*0.065)
                } else { valid[side] = false; residuals[side] = nil }
            }
            guard valid[side] else {
                rings.append([]); previousCandidates[side] = []; stableCandidates[side] = []; continue
            }
            let points = shape.sides[side].compactMap { $0.point(mesh.vertices) }
            if filters[side].count != points.count {
                filters[side] = points.map { LocalFilter(value:$0,time:now) }
            }
            let ring = points.indices.map { i in mesh.project(filters[side][i].sample(points[i],now)) }
            rings.append(ring)
            if strays && observing {
                let found = Observe.strays(ring,luma)
                stableCandidates[side] = found.filter { p in previousCandidates[side].contains { simd_distance($0,p)<2.5 } }
                previousCandidates[side] = found
            }
            if strays { dots += stableCandidates[side] }
        }
        if valid.contains(false) {
            if badSince == nil { badSince = now }
            if now-(badSince ?? now)>1.3 { reset(); return output(.holdStill) }
            return output(.obscured,1,rings)
        }
        badSince = nil
        if observing {
            if yaw < -0.09 { turned[0] = true }
            if yaw > 0.09 { turned[1] = true }
        }
        let locked = turned.allSatisfy { $0 }
        return output(locked ? .locked : .turnSlowly,1,rings,locked ? dots : [])
    }
}

