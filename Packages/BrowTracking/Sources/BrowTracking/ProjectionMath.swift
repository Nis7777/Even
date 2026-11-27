/// Returns perspective-correct weights on a visible triangle. All pixel coordinates
/// must use the same orientation. Rejects points outside the triangle and behind the camera.
func rayWeights(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>,
                depths: SIMD3<Float>) -> (SIMD3<Float>, Float)? {
    let u = b-a, v = c-a, q = p-a
    let area = u.x*v.y-u.y*v.x
    guard abs(area)>0.001, depths.x>0, depths.y>0, depths.z>0 else { return nil }
    let y = (q.x*v.y-q.y*v.x)/area, z = (u.x*q.y-u.y*q.x)/area, x = 1-y-z
    guard min(x,min(y,z)) >= 0 else { return nil }
    let inverse = SIMD3(x,y,z)/depths
    let distance = 1/(inverse.x+inverse.y+inverse.z)
    return (inverse*distance,distance)
}

