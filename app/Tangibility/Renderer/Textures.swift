import UIKit
import RealityKit
import CoreGraphics
import simd
import TangibilityModel

/// Procedurally generated textures: marble veining, flowing light, sand, point ramps.
enum Textures {
    static func image(width: Int, height: Int, _ pixel: (Int, Int) -> SIMD4<Float>) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            let p = pixel(x, y)
            let i = (y * width + x) * 4
            bytes[i] = UInt8(srgbEncode(p.x) * 255 + 0.5)
            bytes[i + 1] = UInt8(srgbEncode(p.y) * 255 + 0.5)
            bytes[i + 2] = UInt8(srgbEncode(p.z) * 255 + 0.5)
            bytes[i + 3] = UInt8(max(0, min(1, p.w)) * 255 + 0.5)
        } }
        let data = Data(bytes) as CFData
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: data)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    static func resource(_ img: CGImage, semantic: TextureResource.Semantic = .color) -> TextureResource? {
        try? TextureResource(image: img, options: .init(semantic: semantic))
    }

    // Tileable value noise.
    private static func hash(_ x: Int, _ y: Int, _ seed: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263 &+ seed &* 2147483647)
        h = (h ^ (h >> 13)) &* 1274126177
        h ^= h >> 16
        return Float(h & 0xFFFFFF) / Float(0x1000000)
    }
    private static func vnoise(_ x: Float, _ y: Float, period: Int, seed: Int) -> Float {
        let xi = Int(floor(x)), yi = Int(floor(y))
        let fx = smooth(x - floor(x)), fy = smooth(y - floor(y))
        func h(_ a: Int, _ b: Int) -> Float { hash(((a % period) + period) % period, ((b % period) + period) % period, seed) }
        let a = mixF(h(xi, yi), h(xi + 1, yi), fx), b = mixF(h(xi, yi + 1), h(xi + 1, yi + 1), fx)
        return mixF(a, b, fy)
    }
    private static func fbm(_ x: Float, _ y: Float, base: Int, seed: Int) -> Float {
        var s: Float = 0, amp: Float = 0.5, f: Float = 1, norm: Float = 0
        for o in 0..<5 {
            s += amp * vnoise(x * f, y * f, period: base * Int(f), seed: seed + o)
            norm += amp; amp *= 0.5; f *= 2
        }
        return s / norm
    }

    /// Warm white marble with soft grey-gold veins. Multiplied by the base tint.
    static func marble(size: Int = 512) -> CGImage {
        let base = 4
        return image(width: size, height: size) { px, py in
            let u = Float(px) / Float(size) * Float(base), v = Float(py) / Float(size) * Float(base)
            let warp = fbm(u + 3.1, v + 1.7, base: base, seed: 11)
            let warp2 = fbm(u + 8.3, v + 5.2, base: base, seed: 23)
            let t = (u + v * 0.6) * 2 + warp * 6 + warp2 * 2
            let vein = pow(1 - abs(sin(t * 1.6)), 14) * (0.35 + 0.65 * warp2)
            let fine = pow(1 - abs(sin(t * 4.3 + warp * 9)), 22) * 0.35
            let cloud = fbm(u * 2, v * 2, base: base * 2, seed: 5)
            let shade = 0.96 - 0.07 * cloud - 0.30 * vein - 0.10 * fine
            return SIMD4(shade, shade * 0.995, shade * 0.98, 1)
        }
    }

    static func sand(size: Int = 256) -> CGImage {
        let base = 8
        return image(width: size, height: size) { px, py in
            let u = Float(px) / Float(size) * Float(base), v = Float(py) / Float(size) * Float(base)
            let n = fbm(u, v, base: base, seed: 41), m = fbm(u * 3, v * 3, base: base * 3, seed: 57)
            let s = 0.78 + 0.18 * n + 0.06 * m
            return SIMD4(s, s * 0.96, s * 0.9, 1)
        }
    }

    /// Bands of light running along u. Tiles; used as an emissive texture that scrolls.
    static func flow(width: Int = 256) -> CGImage {
        image(width: width, height: 4) { px, py in
            let u = Float(px) / Float(width)
            let wave = 0.55 + 0.30 * sin(u * 2 * .pi * 2) + 0.20 * sin(u * 2 * .pi * 5 + 1.3)
            let k = max(0.25, wave)
            return SIMD4(k, k, k, 1)
        }
    }

    /// 1-D ramp for clouds: u = value 0...1.
    static func ramp(color: RGBA, width: Int = 64) -> CGImage {
        image(width: width, height: 1) { px, _ in
            let v = Float(px) / Float(width - 1)
            let k = 0.22 + 0.78 * v
            return SIMD4(color.r * k * 1.5, color.g * k * 1.5, color.b * k * 1.5, 1)
        }
    }

    /// Tileable ripple normal map for the water (tangent-space, encoded 0...1, stored linear).
    static func rippleNormal(size: Int = 256) -> CGImage {
        let base = 8
        func h(_ x: Int, _ y: Int) -> Float {
            let u = Float((x + size) % size) / Float(size) * Float(base), v = Float((y + size) % size) / Float(size) * Float(base)
            return fbm(u, v, base: base, seed: 91) * 0.8 + 0.2 * fbm(u * 2.3 + 1, v * 2.3 + 4, base: base * 2, seed: 13)
        }
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size { for x in 0..<size {
            let dx = (h(x + 1, y) - h(x - 1, y)) * 7, dy = (h(x, y + 1) - h(x, y - 1)) * 7
            let n = simd_normalize(SIMD3<Float>(-dx, -dy, 1))
            let i = (y * size + x) * 4
            bytes[i] = UInt8((n.x * 0.5 + 0.5) * 255); bytes[i + 1] = UInt8((n.y * 0.5 + 0.5) * 255); bytes[i + 2] = UInt8((n.z * 0.5 + 0.5) * 255)
        } }
        return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                       space: CGColorSpace(name: CGColorSpace.linearSRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}
