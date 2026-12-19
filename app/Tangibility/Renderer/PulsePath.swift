import simd
import TangibilityModel

/// Smooth (Catmull-Rom) arclength-parametrised path for light pulses.
struct PulsePath {
    private(set) var points: [SIMD3<Float>] = []
    private(set) var cumulative: [Float] = []
    var length: Float { cumulative.last ?? 0 }

    init(control: [Vec3], samplesPerSegment: Int = 10) {
        let c = control.map(\.simd)
        guard c.count >= 2 else { points = c; cumulative = c.isEmpty ? [] : [0]; return }
        func at(_ i: Int) -> SIMD3<Float> { c[max(0, min(c.count - 1, i))] }
        for i in 0..<(c.count - 1) {
            let p0 = at(i - 1), p1 = at(i), p2 = at(i + 1), p3 = at(i + 2)
            for s in 0..<samplesPerSegment {
                let t = Float(s) / Float(samplesPerSegment), t2 = t * t, t3 = t2 * t
                points.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3))
            }
        }
        points.append(c[c.count - 1])
        var acc: Float = 0
        cumulative = [0]
        for i in 1..<points.count { acc += simd_distance(points[i], points[i - 1]); cumulative.append(acc) }
    }

    /// Position at arclength `d` (clamped).
    func position(atDistance d: Float) -> SIMD3<Float> {
        guard points.count > 1 else { return points.first ?? .zero }
        let d = max(0, min(length, d))
        var lo = 0, hi = cumulative.count - 1
        while hi - lo > 1 { let m = (lo + hi) / 2; if cumulative[m] <= d { lo = m } else { hi = m } }
        let span = cumulative[hi] - cumulative[lo]
        let t = span > 1e-6 ? (d - cumulative[lo]) / span : 0
        return simd_mix(points[lo], points[hi], SIMD3(repeating: t))
    }

    func position(atFraction t: Float) -> SIMD3<Float> { position(atDistance: t * length) }
}
