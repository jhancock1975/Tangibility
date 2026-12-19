import RealityKit
import UIKit
import TangibilityModel

typealias LookMaterial = TangibilityModel.Material

/// The Atlantis look in RealityKit materials.
@MainActor
final class MaterialKit {
    let marbleTexture: TextureResource?
    let sandTexture: TextureResource?
    let flowTexture: TextureResource?
    let rippleTexture: TextureResource?
    private var rampCache: [String: TextureResource] = [:]

    init() {
        marbleTexture = Textures.resource(Textures.marble())
        sandTexture = Textures.resource(Textures.sand())
        flowTexture = Textures.resource(Textures.flow(), semantic: .color)
        rippleTexture = try? TextureResource(image: Textures.rippleNormal(), options: .init(semantic: .normal))
    }

    func ramp(for color: RGBA) -> TextureResource? {
        let key = "\(color.r),\(color.g),\(color.b)"
        if let r = rampCache[key] { return r }
        guard let r = Textures.resource(Textures.ramp(color: color)) else { return nil }
        rampCache[key] = r
        return r
    }

    /// Material for a primitive. `flowing` tubes get the scrolling emissive texture.
    func make(for p: Primitive) -> RealityKit.Material {
        switch p.material {
        case .marble:
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: p.color.uiColor, texture: marbleTexture.map { .init($0) })
            m.roughness = .init(floatLiteral: 0.30)
            m.metallic = .init(floatLiteral: 0.0)
            m.clearcoat = .init(floatLiteral: 0.45)
            m.clearcoatRoughness = .init(floatLiteral: 0.18)
            m.specular = .init(floatLiteral: 0.7)
            if p.emissive > 0 {
                m.emissiveColor = .init(color: p.color.uiColor)
                m.emissiveIntensity = p.emissive * 0.35
            }
            m.textureCoordinateTransform = .init(scale: Self.uvScale(p.scale))
            return m
        case .ground:
            // Turquoise water: glossy, rippled, reflecting the sky. Marble districts stand in it as islands.
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: UIColor(red: 0.03, green: 0.46, blue: 0.50, alpha: 1))
            m.roughness = .init(floatLiteral: 0.07)
            m.metallic = .init(floatLiteral: 0.0)
            m.specular = .init(floatLiteral: 1.0)
            m.clearcoat = .init(floatLiteral: 1.0)
            m.clearcoatRoughness = .init(floatLiteral: 0.04)
            if let r = rippleTexture { m.normal = .init(texture: .init(r)); }
            m.textureCoordinateTransform = .init(scale: SIMD2(Self.waterTiles, Self.waterTiles))
            return m
        case .crystal:
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: UIColor(white: 1, alpha: 1).blended(p.color.uiColor, 0.7))
            m.roughness = .init(floatLiteral: 0.04)
            m.metallic = .init(floatLiteral: 0.0)
            m.specular = .init(floatLiteral: 1.0)
            m.clearcoat = .init(floatLiteral: 1.0)
            m.clearcoatRoughness = .init(floatLiteral: 0.02)
            m.blending = .transparent(opacity: .init(floatLiteral: Float(min(0.8, max(0.35, p.color.a * 0.75)))))
            m.emissiveColor = .init(color: p.color.uiColor)
            m.emissiveIntensity = max(0.35, p.emissive) * 2.6
            return m
        case .glass:
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: p.color.uiColor)
            m.roughness = .init(floatLiteral: 0.03)
            m.metallic = .init(floatLiteral: 0.0)
            m.specular = .init(floatLiteral: 1.0)
            m.clearcoat = .init(floatLiteral: 1.0)
            m.clearcoatRoughness = .init(floatLiteral: 0.02)
            m.blending = .transparent(opacity: .init(floatLiteral: Float(max(0.42, min(0.6, p.color.a * 1.8)))))
            m.emissiveColor = .init(color: UIColor(red: 0.2, green: 0.8, blue: 0.8, alpha: 1)); m.emissiveIntensity = 0.25 + p.emissive
            return m
        case .lightLiquid:
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: UIColor(red: 0.02, green: 0.12, blue: 0.14, alpha: 1))
            m.roughness = .init(floatLiteral: 0.12)
            m.clearcoat = .init(floatLiteral: 0.8)
            m.emissiveColor = .init(color: p.color.uiColor, texture: p.shape == .tube ? flowTexture.map { .init($0) } : nil)
            m.emissiveIntensity = max(0.8, p.emissive) * 2.4
            return m
        case .glow:
            if p.shape == .heatmap { return UnlitMaterial(color: .white) }
            if p.color.a < 0.999 {
                var m = UnlitMaterial(color: p.color.scaled(1.0 + p.emissive * 0.5).uiColor)
                m.blending = .transparent(opacity: .init(floatLiteral: p.color.a))
                return m
            }
            return UnlitMaterial(color: p.color.scaled(1.0 + p.emissive * 0.4).uiColor)
        }
    }

    static let waterTiles: Float = 420
    static func uvScale(_ s: Vec3) -> SIMD2<Float> {
        let m = max(s.x, s.y, s.z)
        return SIMD2(max(0.6, min(4, m / 6)), max(0.6, min(4, m / 6)))
    }

    /// Cloud material: unlit, color from a 1-D ramp indexed by uv.x.
    func cloudMaterial(for p: Primitive) -> RealityKit.Material {
        var m = UnlitMaterial()
        if let t = ramp(for: p.color) { m.color = .init(tint: .white, texture: .init(t)) }
        else { m.color = .init(tint: p.color.uiColor) }
        return m
    }

    func pulseMaterial(_ c: RGBA) -> UnlitMaterial {
        UnlitMaterial(color: c.scaled(1.4).uiColor)
    }
}

extension UIColor {
    func blended(_ o: UIColor, _ t: CGFloat) -> UIColor {
        var a: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0), b = a
        getRed(&a.0, green: &a.1, blue: &a.2, alpha: &a.3)
        o.getRed(&b.0, green: &b.1, blue: &b.2, alpha: &b.3)
        return UIColor(red: a.0 + (b.0 - a.0) * t, green: a.1 + (b.1 - a.1) * t, blue: a.2 + (b.2 - a.2) * t, alpha: 1)
    }
}
