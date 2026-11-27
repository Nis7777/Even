@main struct GeometryCheck {
    static func main() {
        let a = SIMD2<Float>(0,0), b = SIMD2<Float>(4,0), c = SIMD2<Float>(0,4)
        let (w,z) = rayWeights([1,1],a,b,c,depths:[1,2,2])!
        precondition(abs(w.x-2/3)<0.00001 && abs(z-4/3)<0.00001)
        precondition(rayWeights([4,4],a,b,c,depths:[1,1,1]) == nil)
        precondition(rayWeights(a,a,a,c,depths:[1,1,1]) == nil)
        precondition(rayWeights(a,a,b,c,depths:[1,-1,1]) == nil)
        print("Projection checks passed")
    }
}

