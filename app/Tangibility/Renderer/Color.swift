import UIKit
import simd
import TangibilityModel

/// The scene contract gives linear-light RGB. RealityKit's UIColor path wants sRGB.
func srgbEncode(_ v: Float) -> Float {
    let c = max(0, min(1, v))
    return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
}

extension RGBA {
    var uiColor: UIColor {
        UIColor(red: CGFloat(srgbEncode(r)), green: CGFloat(srgbEncode(g)), blue: CGFloat(srgbEncode(b)), alpha: CGFloat(a))
    }
    /// Brightened for unlit "glow" use; clamps in LDR but feeds bloom.
    func scaled(_ k: Float) -> RGBA { RGBA(r * k, g * k, b * k, a) }
    var simd: SIMD4<Float> { SIMD4(r, g, b, a) }
}

extension Vec3 {
    var simd: SIMD3<Float> { SIMD3(x, y, z) }
}

extension SIMD3 where Scalar == Float {
    var vec3: Vec3 { Vec3(x, y, z) }
}

/// Euler angles, applied Y then X then Z (matches the scene contract).
func eulerQuat(_ r: Vec3) -> simd_quatf {
    simd_quatf(angle: r.y, axis: [0, 1, 0]) * simd_quatf(angle: r.x, axis: [1, 0, 0]) * simd_quatf(angle: r.z, axis: [0, 0, 1])
}

@inline(__always) func mixF(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func smooth(_ t: Float) -> Float { let c = max(0, min(1, t)); return c * c * (3 - 2 * c) }
