import TangibilityModel

/// Accumulates primitives and offers the small shape helpers the layout uses.
final class Builder {
    var prims: [Primitive] = []
    var anchors: [String: (center: Vec3, size: Vec3)] = [:]

    func add(_ p: Primitive) { prims.append(p) }

    func box(_ id: String, _ pos: Vec3, _ size: Vec3, _ mat: Material, _ color: RGBA, emissive: Float = 0,
             shape: PrimitiveShape = .box, comp: String?, drill: String? = nil, lod: Int = 0) {
        add(Primitive(id: id, shape: shape, material: mat, position: pos, scale: size, color: color,
                      emissive: emissive, componentID: comp, drillTarget: drill, lod: lod))
    }

    func label(_ id: String, _ text: String, _ pos: Vec3, size: Float = 0.9, comp: String?, lod: Int = 0) {
        add(Primitive(id: id, shape: .label, material: .glow, position: pos, scale: Vec3(size, size, size),
                      color: RGBA(1, 0.97, 0.9), emissive: 0.6, componentID: comp, text: text, lod: lod))
    }

    func tube(_ id: String, _ path: [Vec3], radius: Float, color: RGBA = Colormap.lightLiquid,
              emissive: Float = 1.2, comp: String?, lod: Int = 0) {
        add(Primitive(id: id, shape: .tube, material: .lightLiquid, position: .zero,
                      scale: Vec3(radius, radius, radius), color: color, emissive: emissive,
                      componentID: comp, path: path, lod: lod))
    }

    /// Marble gate of two pillars and a lintel. `axis`: direction a stream travels through it.
    enum Axis { case x, z }
    func gate(_ id: String, center c: Vec3, axis: Axis, enabled: Bool, comp: String) {
        let mat: Material = enabled ? .marble : .glass
        let col = enabled ? Colormap.marble : Colormap.glassTint
        let pw: Float = 0.5, ph: Float = 3.4, off: Float = 1.35
        let base = c.y - 1.4   // pillars rest on the platform (y 0.6)
        let py = base + ph / 2
        switch axis {
        case .x:
            box("\(id).l", Vec3(c.x, py, c.z - off), Vec3(pw, ph, pw), mat, col, comp: comp)
            box("\(id).r", Vec3(c.x, py, c.z + off), Vec3(pw, ph, pw), mat, col, comp: comp)
            box("\(id).top", Vec3(c.x, base + ph + 0.25, c.z), Vec3(0.6, 0.5, 2 * off + pw), mat, col, comp: comp)
        case .z:
            box("\(id).l", Vec3(c.x - off, py, c.z), Vec3(pw, ph, pw), mat, col, comp: comp)
            box("\(id).r", Vec3(c.x + off, py, c.z), Vec3(pw, ph, pw), mat, col, comp: comp)
            box("\(id).top", Vec3(c.x, base + ph + 0.25, c.z), Vec3(2 * off + pw, 0.5, 0.6), mat, col, comp: comp)
        }
        anchors[id] = (c, Vec3(3, 4, 1))
    }

    enum Orient { case vertical, horizontal }

    /// Activation cloud from a T x C matrix, at most 64 x 64 points, split into a
    /// positive (gold) and a negative (indigo) cloud. Point value = |v| / max|v| in 0...1.
    /// Tokens run along X (token 0 at +X, the viewer's left when facing +Z).
    /// vertical: sheet in the XY plane from origin.y up by `extent`, depth offset = value * amp.
    /// horizontal: sheet in the XZ plane from origin.z forward by `extent`, height offset = value * amp.
    func cloud(_ id: String, _ m: Matrix?, origin: Vec3, width: Float, extent: Float, orient: Orient,
               amp: Float, pointSize: Float, comp: String) {
        guard let m, m.rows > 0, m.cols > 0 else { return }
        let R = min(m.rows, 64), C = min(m.cols, 64)
        var cells = [Float](repeating: 0, count: R * C)
        var peak: Float = 0
        for r in 0..<R {
            let r0 = r * m.rows / R, r1 = max(r0 + 1, (r + 1) * m.rows / R)
            for c in 0..<C {
                let c0 = c * m.cols / C, c1 = max(c0 + 1, (c + 1) * m.cols / C)
                var s: Float = 0
                for rr in r0..<r1 { for cc in c0..<c1 { s += m.data[rr * m.cols + cc] } }
                let v = s / Float((r1 - r0) * (c1 - c0))
                cells[r * C + c] = v
                peak = max(peak, abs(v))
            }
        }
        guard peak > 1e-9 else { return }
        var pos: [Float] = [], neg: [Float] = []
        for r in 0..<R {
            let x = width / 2 - (Float(r) + 0.5) / Float(R) * width
            for c in 0..<C {
                let n = cells[r * C + c] / peak
                if abs(n) < 0.05 { continue }
                let u = (Float(c) + 0.5) / Float(C) * extent
                let p: [Float] = orient == .vertical ? [x, u, n * amp, abs(n)] : [x, n * amp, u, abs(n)]
                if n > 0 { pos += p } else { neg += p }
            }
        }
        let sc = Vec3(pointSize, pointSize, pointSize)
        if !pos.isEmpty {
            add(Primitive(id: "\(id).pos", shape: .cloud, material: .glow, position: origin, scale: sc,
                          color: Colormap.diverging(0.85), emissive: 1.5, componentID: comp, points: pos, lod: 1))
        }
        if !neg.isEmpty {
            add(Primitive(id: "\(id).neg", shape: .cloud, material: .glow, position: origin, scale: sc,
                          color: Colormap.diverging(-0.85), emissive: 1.5, componentID: comp, points: neg, lod: 1))
        }
    }
}

/// At most 64 x 64: picks evenly spaced rows and columns.
func capped(_ m: Matrix) -> Matrix {
    if m.rows <= 64 && m.cols <= 64 { return m }
    let R = min(m.rows, 64), C = min(m.cols, 64)
    var d = [Float](); d.reserveCapacity(R * C)
    for r in 0..<R { for c in 0..<C { d.append(m[r * m.rows / R, c * m.cols / C]) } }
    return Matrix(rows: R, cols: C, data: d)
}

func displayToken(_ t: String) -> String {
    t == "\n" ? "\\n" : (t == " " ? "_" : t)
}
