import TangibilityModel

/// The letters of the text along both walls of an attention bay, and lines from one of them back to the
/// letters it looks at. Which letter depends on where the person points, so the renderer asks for these
/// parts itself instead of laying out the whole hall again.
public extension LookBack {
    static let y: Float = 0.72, margin: Float = 0.15
    /// Lines per head: the strongest ones. The rest would be too thin to see.
    static let lines = 5
    /// Line radius at a weight of 100%.
    static let radius: Float = 0.022

    private var span: Float { z1 - z0 - 2 * Self.margin }

    /// Left to right for someone facing the wall.
    func z(of i: Int, side: Float) -> Float {
        let u = (Float(i) + 0.5) / Float(max(1, letters.count)) * span
        return side > 0 ? z0 + Self.margin + u : z1 - Self.margin - u
    }

    /// The bay someone at `z` is in, or about to walk into.
    func covers(_ z: Float) -> Bool { z > z0 - 1.5 && z < z1 + 0.3 }

    /// The letter meant by pointing at `p` on a panel: a row of a square, or a letter on the line of text.
    func letter(at p: Vec3, on panel: String) -> Int? {
        let n = letters.count
        guard n > 0 else { return nil }
        let u: Float
        if let h = heads.first(where: { $0.panel == panel }) {
            u = (h.y + h.size / 2 - p.y) / h.size
        } else if panel == rowPanel(1) { u = (p.z - z0 - Self.margin) / span
        } else if panel == rowPanel(-1) { u = (z1 - Self.margin - p.z) / span
        } else { return nil }
        return max(0, min(n - 1, Int(u * Float(n))))
    }

    func rowPanel(_ side: Float) -> String { "\(id).row.\(side > 0 ? "l" : "r")" }

    /// Where head `h` looks from letter `i`, strongest first, without itself.
    func strongest(_ h: Head, from i: Int) -> [(letter: Int, weight: Float)] {
        guard i > 0, i < h.weights.rows else { return [] }
        return Array((0..<i).map { (letter: $0, weight: h.weights[i, $0]) }.sorted { $0.weight > $1.weight }
            .prefix(Self.lines).filter { $0.weight >= 0.01 })
    }

    func caption(_ letter: Int, on panel: String) -> String? {
        guard letters.indices.contains(letter) else { return nil }
        if let h = heads.first(where: { $0.panel == panel }) { return HallGuide.head(h.weights, letters, letter) }
        guard let side: Float = panel == rowPanel(1) ? 1 : panel == rowPanel(-1) ? -1 : nil else { return nil }
        return HallGuide.lookBack(letters, letter, heads.filter { $0.side == side })
    }

    /// Everything to draw while `letter` is the one doing the looking.
    func primitives(for letter: Int) -> [Primitive] {
        let b = Builder(), n = letters.count, W = HallLayout.halfWidth
        guard letters.indices.contains(letter) else { return [] }
        let pitch = span / Float(n), size = min(0.08, pitch * 1.25)
        for side in [Float(1), Float(-1)] {
            let mine = heads.filter { $0.side == side }
            if mine.isEmpty { continue }
            let k = "look.\(side > 0 ? "l" : "r")", x = side * (W - 0.03)
            func strip(_ name: String, _ from: Int, _ to: Int, _ color: RGBA) {
                guard to >= from else { return }
                b.box("\(k).\(name)", Vec3(side * (W - 0.01), Self.y, (z(of: from, side: side) + z(of: to, side: side)) / 2),
                      Vec3(0.02, 0.13, Float(to - from + 1) * pitch), .glow, color, comp: id)
            }
            strip("past", 0, letter, RGBA(0.03, 0.22, 0.22))
            strip("future", letter + 1, n - 1, RGBA(0.02, 0.02, 0.025))
            b.box("\(k).here", Vec3(x, Self.y, z(of: letter, side: side)), Vec3(0.02, 0.17, max(0.05, pitch * 1.3)), .glow, Colormap.newTokenGlow, comp: id)
            for (i, t) in letters.enumerated() {
                let here = i == letter
                b.label("\(k).letter.\(i)", displayToken(t), Vec3(side * (W - 0.06), Self.y, z(of: i, side: side)), size: here ? max(0.08, size * 1.3) : size, comp: id)
                b.prims[b.prims.count - 1].color = here ? RGBA(0.05, 0.03, 0) : i < letter ? RGBA(0.75, 0.95, 0.92) : RGBA(0.13, 0.13, 0.15)
            }
            if Float(n - 1 - letter) * pitch > 0.8 {
                b.label("\(k).hidden", "not allowed to see these", Vec3(side * (W - 0.06), Self.y - 0.13, (z(of: letter + 1, side: side) + z(of: n - 1, side: side)) / 2),
                        size: 0.06, comp: id)
            }
            for (j, h) in mine.enumerated() {
                let color = Colormap.head(j), out = side * (W - 0.05 - 0.012 * Float(j))
                for (r, t) in strongest(h, from: letter).enumerated() {
                    let a = z(of: letter, side: side), c = z(of: t.letter, side: side)
                    let peak = 0.08 + 0.30 * (abs(a - c) / span).squareRoot() + 0.02 * Float(j)
                    // A parabola is enough of an arch.
                    let path = (0...16).map { s -> Vec3 in
                        let u = Float(s) / 16
                        return Vec3(out, Self.y + 0.07 + 4 * u * (1 - u) * peak, a + (c - a) * u)
                    }
                    b.add(Primitive(id: "\(k).line.\(h.index).\(r)", shape: .tube, material: .glow, position: .zero,
                                    scale: Vec3(max(0.0015, t.weight * Self.radius), 0, 0), color: color, emissive: 0.5, componentID: id, path: path))
                }
                // The same letter's row in the square, marked at both edges.
                let row = h.y + h.size / 2 - (Float(letter) + 0.5) / Float(n) * h.size
                for (e, d) in [("a", Float(-1)), ("b", Float(1))] {
                    b.box("\(k).mark.\(h.index).\(e)", Vec3(x, row, h.z + d * (h.size / 2 + 0.025)), Vec3(0.02, max(0.014, h.size / Float(n)), 0.05),
                          .glow, Colormap.newTokenGlow, comp: id)
                }
            }
        }
        return b.prims
    }
}
