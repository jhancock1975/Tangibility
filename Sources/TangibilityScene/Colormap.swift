import TangibilityModel

/// Palette and colormaps shared by the layout and both renderers. Linear RGB.
public enum Colormap {
    public static let marble = RGBA(0.92, 0.90, 0.86)
    public static let marbleDim = RGBA(0.62, 0.60, 0.58)
    public static let lightLiquid = RGBA(0.10, 0.85, 0.80)
    public static let crystal = RGBA(0.55, 0.50, 0.95, 0.85)
    public static let glassTint = RGBA(0.75, 0.88, 0.95, 0.30)
    public static let ground = RGBA(0.80, 0.70, 0.55)
    public static let highlight = RGBA(1.0, 0.92, 0.55, 0.30)
    public static let tokenGlow = RGBA(0.55, 1.0, 0.95)
    public static let newTokenGlow = RGBA(1.0, 0.78, 0.25)

    /// Low end of the attention ramp (value 0). `sequential(1)` is the high end.
    public static let sequentialLow = RGBA(0.01, 0.06, 0.08)

    /// One colour per head on a wall. No gold: that marks the letter doing the looking.
    static let heads = [RGBA(0.10, 0.85, 0.80), RGBA(1.0, 0.28, 0.22), RGBA(0.45, 0.35, 1.0), RGBA(0.30, 0.85, 0.20),
                        RGBA(1.0, 0.35, 0.75), RGBA(0.15, 0.45, 1.0), RGBA(0.95, 0.95, 0.95), RGBA(0.65, 0.35, 0.15)]
    static func head(_ i: Int) -> RGBA { heads[i % heads.count] }

    static func mix(_ a: RGBA, _ b: RGBA, _ t: Float) -> RGBA {
        let t = max(0, min(1, t))
        return RGBA(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t)
    }

    /// Diverging map for signed activations, v in [-1, 1]:
    /// negative indigo -> neutral grey -> positive warm gold.
    public static func diverging(_ v: Float) -> RGBA {
        let neg = RGBA(0.06, 0.08, 0.60), mid = RGBA(0.30, 0.30, 0.33), pos = RGBA(1.0, 0.70, 0.10)
        let v = max(-1, min(1, v))
        return v < 0 ? mix(mid, neg, -v) : mix(mid, pos, v)
    }

    /// Sequential map for attention weights, v in [0, 1]:
    /// dark teal -> turquoise -> white.
    public static func sequential(_ v: Float) -> RGBA {
        let v = max(0, min(1, v))
        let mid = lightLiquid, hi = RGBA(1, 1, 1)
        return v < 0.5 ? mix(sequentialLow, mid, v * 2) : mix(mid, hi, (v - 0.5) * 2)
    }
}
