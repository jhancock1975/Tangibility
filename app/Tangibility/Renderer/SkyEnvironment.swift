import RealityKit
import CoreGraphics
import simd
import TangibilityModel

/// Warm, hazy sky generated from the scene's sun direction. Used as the visible
/// skybox and as the image-based light, so the marble picks up golden bounce.
enum SkyEnvironment {
    /// Direction for an equirect pixel (RealityKit: center of the image looks down -Z).
    static func direction(u: Float, v: Float) -> SIMD3<Float> {
        let lon = (u - 0.5) * 2 * .pi, lat = (0.5 - v) * .pi
        return SIMD3(sin(lon) * cos(lat), sin(lat), -cos(lon) * cos(lat))
    }

    static func skyColor(_ d: SIMD3<Float>, sun: SIMD3<Float>, haze: SIMD3<Float>) -> SIMD3<Float> {
        let zenith = SIMD3<Float>(0.28, 0.42, 0.66)
        let upperMid = SIMD3<Float>(0.72, 0.70, 0.68)
        let gold = SIMD3<Float>(1.0, 0.70, 0.40)
        let sea = SIMD3<Float>(0.62, 0.50, 0.38)   // warm sand bounce; the visible sea is a real plane
        let y = d.y
        var c: SIMD3<Float>
        if y >= 0 {
            let t = pow(y, 0.45)
            let a = simd_mix(haze * 0.95, upperMid, SIMD3(repeating: min(1, t * 1.6)))
            c = simd_mix(a, zenith, SIMD3(repeating: smooth((t - 0.35) / 0.65)))
        } else {
            let t = pow(min(1, -y * 2.2), 0.6)
            c = simd_mix(haze * 0.85, sea, SIMD3(repeating: t))
        }
        let s = max(0, simd_dot(d, sun))
        c += gold * pow(s, 6) * 0.55 + gold * pow(s, 40) * 0.8 + SIMD3<Float>(1, 0.95, 0.85) * pow(s, 1500) * 6
        // warm band around the horizon on the sun side
        c += gold * 0.25 * exp(-abs(y) * 9) * pow(max(0, simd_dot(simd_normalize(SIMD3(d.x, 0, d.z) + SIMD3(1e-4, 0, 0)), simd_normalize(SIMD3(sun.x, 0, sun.z)))), 2)
        return c
    }

    static func image(sun: Vec3, haze: RGBA, width: Int = 1024, height: Int = 512) -> CGImage {
        let s = simd_normalize(sun.simd), h = SIMD3<Float>(haze.r, haze.g, haze.b)
        return Textures.image(width: width, height: height) { x, y in
            let c = skyColor(direction(u: (Float(x) + 0.5) / Float(width), v: (Float(y) + 0.5) / Float(height)), sun: s, haze: h)
            return SIMD4(c.x, c.y, c.z, 1)
        }
    }

    static func make(sun: Vec3, haze: RGBA) -> EnvironmentResource? {
        try? EnvironmentResource(equirectangular: image(sun: sun, haze: haze), withName: "AtlantisSky")
    }
}
