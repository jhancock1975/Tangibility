import TangibilityModel

/// Shared 3D layout. Pure and deterministic; renderers draw the result literally.
///
/// Conventions (see also Primitives.swift): right-handed, +Y up, meters, ground y = 0
/// (platforms top at y = 0.6, the residual canal runs at y = 2 along x = 0).
/// The model flows along +Z, input at z = 0. A viewer looking down +Z has +X on the LEFT;
/// tokens (time) run along X with token 0 at +X so they read left to right.
/// - heatmap: quad in local XY, rotated pi about Y so it faces -Z (the viewer coming down the
///   city). Row 0 of the matrix is the TOP row, column 0 the LEFT column as that viewer sees it.
///   Values are 0...1; map with Colormap.sequential (low end Colormap.sequentialLow, high end = primitive color).
/// - cloud: `points` = x,y,z,value per instance in local space, value = |activation| / max in 0...1
///   (use it for size/brightness). Sign is split into two clouds ("<id>.pos" gold, "<id>.neg" indigo)
///   whose `color` is already final. scale.x = instance edge length.
/// - tube: radius = scale.x. label: text height = scale.x, camera-facing, centered on position.
/// - Primitives with lod >= 1 may be dropped on weak devices (clouds 1, minor labels 1).
public enum SceneLayout {
    public static func layout(spec: ModelSpec, frame: Frame?, view: ViewState) -> SceneGraph {
        if view.inside, spec.template == "transformer" { return HallLayout.layout(spec: spec, frame: frame, view: view) }
        var L = Layout(spec: spec, frame: frame, view: view)
        return L.run()
    }
}

private func clampF(_ v: Float, _ lo: Float, _ hi: Float) -> Float { max(lo, min(hi, v)) }

private struct BlockGeo {
    var z0: Float, a0: Float, a1: Float, m0: Float, m1: Float, end: Float
}

private struct Layout {
    let spec: ModelSpec, frame: Frame?, view: ViewState
    let b = Builder()
    let template: (any ModelTemplate)?
    init(spec: ModelSpec, frame: Frame?, view: ViewState) {
        self.spec = spec; self.frame = frame; self.view = view
        template = Templates.named(spec.template)
    }

    func explain(_ c: Component) -> String { template?.explain(kind: c.kind) ?? "" }
    func act(_ id: String) -> Matrix? { frame?.activations[id] }

    static let attX: Float = -10, mlpX: Float = 10, canalY: Float = 2, top: Float = 0.6

    mutating func run() -> SceneGraph {
        let root = spec.root
        let blocks = root.children.filter { $0.kind == TransformerTemplate.Kind.block }
        guard spec.template == "transformer", !blocks.isEmpty else { return fallback() }

        let nEmbd = root.params["n_embd"]?.intValue ?? 128
        let blockSize = root.params["block_size"]?.intValue ?? 64
        let tie = root.params["tie_weights"]?.boolValue ?? true
        let e = clampF(Float(nEmbd) / 128, 0.25, 2.0)
        let tokens = frame?.tokens ?? []
        let hasFrame = frame != nil
        let cy = Self.canalY, top = Self.top

        var geos: [BlockGeo] = []
        var viewpoints: [Viewpoint] = []
        var tileCenters: [Vec3] = []

        // MARK: Plaza
        b.box("plaza.platform", Vec3(0, 0.3, -3), Vec3(32, 0.6, 18), .marble, Colormap.marble, comp: "model")
        b.label("plaza.label", "Input", Vec3(0, 3.2, -5.5), size: 1.4, comp: "model")
        let cols = max(1, min(tokens.count, 16))
        let newIdx = frame?.newTokenIndex
        for (i, t) in tokens.enumerated() {
            let r = i / cols, c = i % cols
            let rowCount = min(cols, tokens.count - r * cols)
            let x = Float(rowCount - 1) / 2 * 1.25 - Float(c) * 1.25
            let center = Vec3(x, 0.8, -Float(r) * 1.4)
            tileCenters.append(center)
            let isNew = i == newIdx
            b.box("tok.\(i)", center, Vec3(1.0, 0.2, 1.0), .glow,
                  isNew ? Colormap.newTokenGlow : Colormap.tokenGlow, emissive: isNew ? 2.5 : 1.2, comp: "wte")
            b.label("tok.\(i).label", displayToken(t), Vec3(x, 1.5, center.z), size: 0.8, comp: "wte",
                    lod: tokens.count > 32 ? 1 : 0)
        }
        if tokens.isEmpty {
            b.label("plaza.hint", "Input tokens appear here", Vec3(0, 1.4, 0), size: 0.8, comp: "model", lod: 1)
        }

        let wteH = 2.2 + e
        b.box("wte", Vec3(-6, top + wteH / 2, 4), Vec3(2.5 + 2.5 * e, wteH, 3), .marble, Colormap.marble, comp: "wte")
        let wpeH = 1.2 + 1.5 * clampF(Float(blockSize) / 64, 0.25, 2)
        b.box("wpe", Vec3(6, top + wpeH / 2, 4), Vec3(2.5 + 1.5 * e, wpeH, 3), .marble, Colormap.marble, comp: "wpe")
        b.anchors["wte"] = (Vec3(-6, 2, 4), Vec3(4, 3, 3)); b.anchors["wpe"] = (Vec3(6, 2, 4), Vec3(4, 3, 3))
        b.label("wte.label", root.find("wte")?.name ?? "Token embedding", Vec3(-6, top + wteH + 1, 4), comp: "wte")
        b.label("wpe.label", root.find("wpe")?.name ?? "Position embedding", Vec3(6, top + wpeH + 1, 4), comp: "wpe")
        b.cloud("wte.act", act("wte"), origin: Vec3(-6, top + wteH + 0.4, 2.5), width: 2.5 + 2.5 * e, extent: 3,
                orient: .horizontal, amp: 0.4, pointSize: 0.12, comp: "wte")
        b.cloud("wpe.act", act("wpe"), origin: Vec3(6, top + wpeH + 0.4, 2.5), width: 2.5 + 1.5 * e, extent: 3,
                orient: .horizontal, amp: 0.4, pointSize: 0.12, comp: "wpe")
        b.tube("plaza.to_wte", [Vec3(0, 1.0, 0.5), Vec3(-3, 1.4, 2), Vec3(-6 + (1.25 + 1.25 * e), 1.6, 3)],
               radius: 0.12, comp: "wte")
        b.tube("plaza.to_wpe", [Vec3(0, 1.0, 0.5), Vec3(3, 1.4, 2), Vec3(6 - (1.25 + 0.75 * e), 1.6, 3)],
               radius: 0.12, comp: "wpe")
        b.tube("canal.start", [Vec3(-6 + (1.25 + 1.25 * e), cy, 5.5), Vec3(-3, cy, 8), Vec3(0, cy, 8)],
               radius: 0.3, comp: "wte")
        b.tube("canal.start2", [Vec3(6 - (1.25 + 0.75 * e), cy, 5.5), Vec3(3, cy, 8), Vec3(0, cy, 8)],
               radius: 0.3, comp: "wpe")

        // MARK: Blocks
        var z = Float(16)
        var prevEnd: Float = 8
        for (bi, blk) in blocks.enumerated() {
            let g = layoutBlock(blk, index: bi, z0: z, prevEnd: prevEnd, e: e, hasFrame: hasFrame)
            geos.append(g)
            prevEnd = g.end
            z = g.end + 3
        }

        // MARK: Output
        let lastEnd = geos.last!.end
        let zf = lastEnd + 4
        let towerZ = zf + 10
        let towerH = 8 + 5 * e
        b.box("out.platform", Vec3(0, 0.3, (lastEnd + towerZ + 4) / 2 + 1), Vec3(36, 0.6, towerZ + 6 - lastEnd), .marble,
              Colormap.marble, comp: "model")
        let lnf = root.find("ln_f")
        b.tube("canal.out", [Vec3(0, cy, lastEnd), Vec3(0, cy, towerZ - 2.5)], radius: 0.5, comp: "ln_f")
        b.gate("ln_f", center: Vec3(0, cy, zf), axis: .z, enabled: lnf?.params["enabled"]?.boolValue ?? true, comp: "ln_f")
        b.label("ln_f.label", lnf?.name ?? "Final LayerNorm", Vec3(0, 6.2, zf), comp: "ln_f")
        b.box("lm_head", Vec3(0, top + towerH / 2, towerZ), Vec3(5, towerH, 5), .marble, Colormap.marble, comp: "lm_head")
        b.box("lm_head.cap", Vec3(0, top + towerH + 0.3, towerZ), Vec3(3, 0.6, 3), .crystal, Colormap.crystal,
              emissive: 0.8, comp: "lm_head")
        b.label("lm_head.label", root.find("lm_head")?.name ?? "Output head", Vec3(0, top + towerH + 2, towerZ), size: 1.2, comp: "lm_head")
        b.anchors["lm_head"] = (Vec3(0, towerH / 2, towerZ), Vec3(5, towerH, 5))
        if tie {
            b.tube("tie", [Vec3(-6, top + wteH, 4), Vec3(-6, 9, 4), Vec3(-16, 9, 8), Vec3(-16, 9, towerZ), Vec3(-2.5, 9, towerZ)],
                   radius: 0.1, color: Colormap.crystal, emissive: 0.8, comp: "lm_head", lod: 1)
            b.label("tie.label", "tied weights", Vec3(-16, 10, (towerZ + 8) / 2), size: 0.7, comp: "lm_head", lod: 1)
        }
        if let preds = frame?.predictions, !preds.isEmpty {
            let n = min(3, preds.count)
            for j in 0..<n {
                let p = preds.count - 1 - j
                let pz = zf + 6.5 - Float(j) * 2.4
                if p < tokens.count {
                    b.label("pred.\(p).ctx", "after " + displayToken(tokens[p]), Vec3(2.2, 1.4, pz), size: 0.6,
                            comp: "lm_head", lod: j == 0 ? 0 : 1)
                }
                for (k, g) in preds[p].prefix(5).enumerated() {
                    let h = max(0.15, g.probability * 6)
                    let x = 4 + Float(k) * 2
                    b.box("pred.\(p).\(k)", Vec3(x, top + h / 2, pz), Vec3(1.2, h, 1.2), .glow,
                          Colormap.newTokenGlow, emissive: 1.5, comp: "lm_head")
                    let pct = Int(g.probability * 100)
                    b.label("pred.\(p).\(k).label", k == 0 ? "\(displayToken(g.token)) \(pct)%" : displayToken(g.token),
                            Vec3(x, top + h + 0.7, pz), size: 0.7, comp: "lm_head", lod: (k == 0 && j == 0) ? 0 : 1)
                }
            }
        }

        // MARK: Ground
        let zMin: Float = -30, zMax = towerZ + 50
        b.box("ground", Vec3(0, -0.1, (zMin + zMax) / 2), Vec3(240, 0.2, zMax - zMin), .ground, Colormap.ground, comp: "model")

        // MARK: Pulses
        let pulses = makePulses(geos: geos, tileCenters: tileCenters, towerZ: towerZ, zf: zf, towerH: towerH)

        // MARK: Viewpoints
        let total = towerZ
        viewpoints.append(Viewpoint(name: "Overview", position: Vec3(46, 26 + total * 0.1, -22), target: Vec3(0, 3, total * 0.5)))
        viewpoints.append(Viewpoint(name: "Input", position: Vec3(8, 6, -14), target: Vec3(0, 2, 4)))
        for (i, g) in geos.enumerated() {
            viewpoints.append(Viewpoint(name: "Block \(i + 1)", position: Vec3(26, 13, g.z0 - 8),
                                        target: Vec3(0, 3, (g.z0 + g.end) / 2)))
        }
        viewpoints.append(Viewpoint(name: "Output", position: Vec3(12, 12, zf - 10), target: Vec3(0, 8, towerZ)))
        for id in view.expanded.sorted() {
            guard let a = b.anchors[id], let c = root.find(id) else { continue }
            let r = max(a.size.x, a.size.y, a.size.z)
            viewpoints.append(Viewpoint(name: "Focus: \(c.name)",
                                        position: Vec3(a.center.x + r * 0.5 + 6, a.center.y + r * 0.5 + 5, a.center.z - r - 6),
                                        target: a.center))
        }

        // MARK: Selection highlight
        if let sel = view.selected {
            var extra: [Primitive] = []
            for p in b.prims where p.componentID == sel && (p.shape == .box || p.shape == .cylinder || p.shape == .sphere) && p.material != .ground && p.material != .glow {
                var h = p
                h.id = "sel." + p.id
                h.material = .glow
                h.color = Colormap.highlight
                h.emissive = 2
                h.scale = Vec3(p.scale.x * 1.08 + 0.15, p.scale.y * 1.08 + 0.15, p.scale.z * 1.08 + 0.15)
                h.drillTarget = p.drillTarget
                extra.append(h)
            }
            b.prims += extra
        }

        let (lo, hi) = bounds(b.prims)
        return SceneGraph(primitives: b.prims, pulses: pulses, viewpoints: viewpoints, boundsMin: lo, boundsMax: hi)
    }

    // MARK: Block

    mutating func layoutBlock(_ blk: Component, index bi: Int, z0: Float, prevEnd: Float, e: Float, hasFrame: Bool) -> BlockGeo {
        let K = TransformerTemplate.Kind.self
        let id = blk.id
        let cy = Self.canalY, top = Self.top, attX = Self.attX, mlpX = Self.mlpX
        let bExp = view.expanded.contains(id)
        let attn = blk.children.first { $0.kind == K.attention }
        let mlp = blk.children.first { $0.kind == K.mlp }
        let lns = blk.children.filter { $0.kind == K.layerNorm }
        let ln1 = lns.first, ln2 = lns.count > 1 ? lns[1] : nil
        let aExp = attn.map { view.expanded.contains($0.id) } ?? false
        let mExp = mlp.map { view.expanded.contains($0.id) } ?? false
        let post = blk.params["norm"]?.choiceValue == "post"
        let resA = blk.params["residual_attn"]?.boolValue ?? true
        let resM = blk.params["residual_mlp"]?.boolValue ?? true
        let nHead = max(1, attn?.params["n_head"]?.intValue ?? 4)
        let mult = max(1, mlp?.params["mult"]?.intValue ?? 4)

        let AL: Float = aExp ? 18 : 10, ML: Float = mExp ? 20 : 10, extra: Float = bExp ? 8 : 0
        let a0 = z0 + 1, a1 = a0 + AL
        let m0 = a1 + 3 + extra / 2, m1 = m0 + ML
        let end = m1 + 3 + extra / 2
        let len = end - z0
        let geo = BlockGeo(z0: z0, a0: a0, a1: a1, m0: m0, m1: m1, end: end)
        let hasF = hasFrame

        // Platform and title.
        b.box("\(id).platform", Vec3(0, top / 2, z0 + len / 2), Vec3(36, top, len), .marble, Colormap.marble,
              comp: id, drill: id)
        b.anchors[id] = (Vec3(0, 4, z0 + len / 2), Vec3(36, 8, len))
        let normName = post ? "post-norm" : "pre-norm"
        b.label("\(id).label", "\(blk.name) · \(normName)", Vec3(-15, 3.2, z0 + 1.5), size: 1.1, comp: id)
        if bExp {
            b.box("\(id).hull", Vec3(0, top + 5.5, z0 + len / 2), Vec3(35, 11, len - 0.5), .glass, RGBA(0.75, 0.88, 0.95, 0.10),
                  comp: id, drill: id, lod: 1)
            b.label("\(id).explain", explain(blk), Vec3(0, 12.5, z0 + len / 2), size: 0.9, comp: id)
        }

        // Residual stream: continuous canal pieces plus conditional bypass tubes.
        b.tube("\(id).stream.in", [Vec3(0, cy, prevEnd), Vec3(0, cy, a0)], radius: 0.5, comp: id)
        if resA { b.tube("\(id).res_attn", [Vec3(0, cy, a0), Vec3(0, cy, a1)], radius: 0.5, comp: id) }
        b.tube("\(id).stream.mid", [Vec3(0, cy, a1), Vec3(0, cy, m0)], radius: 0.5, comp: id)
        if resM { b.tube("\(id).res_mlp", [Vec3(0, cy, m0), Vec3(0, cy, m1)], radius: 0.5, comp: id) }
        b.tube("\(id).stream.out", [Vec3(0, cy, m1), Vec3(0, cy, end)], radius: 0.5, comp: id)
        b.box("\(id).add_attn", Vec3(0, cy, a1), Vec3(1.2, 1.2, 1.2), .glow, Colormap.lightLiquid, emissive: 2,
              shape: .sphere, comp: id)
        b.box("\(id).add_mlp", Vec3(0, cy, m1), Vec3(1.2, 1.2, 1.2), .glow, Colormap.lightLiquid, emissive: 2,
              shape: .sphere, comp: id)

        // Residual-stream activation strip at the end of the block.
        b.cloud("\(id).resid", act(id), origin: Vec3(0, 4.8, m1 + 2.2), width: 12, extent: 4, orient: .vertical,
                amp: 0.6, pointSize: 0.16, comp: id)

        // Attention branch.
        let attW = max(Float(min(nHead, 4)) * 2.2, 4)
        let aEntry = Vec3(attX, cy + 0.2, a0 + 1), aExit = Vec3(attX, cy + 0.2, a1 - 1)
        b.tube("\(id).attn.in", [Vec3(0, cy, a0), Vec3(-4, cy, a0), aEntry], radius: 0.22, comp: attn?.id ?? id)
        b.tube("\(id).attn.out", [aExit, Vec3(-4, cy, a1), Vec3(0, cy, a1)], radius: 0.22, comp: attn?.id ?? id)
        if let ln1 {
            let on = ln1.params["enabled"]?.boolValue ?? true
            if post { b.gate(ln1.id, center: Vec3(0, cy, a1 + 1.1), axis: .z, enabled: on, comp: ln1.id) }
            else { b.gate(ln1.id, center: Vec3(-4, cy, a0), axis: .x, enabled: on, comp: ln1.id) }
            b.label("\(ln1.id).label", on ? ln1.name : "\(ln1.name) (off)",
                    Vec3(post ? 0 : -4, 6.2, post ? a1 + 1.1 : a0), size: 0.6, comp: ln1.id, lod: 1)
        }
        if let attn {
            b.label("\(attn.id).label", attn.name, Vec3(attX, 11 + (aExp ? 0 : 0), (a0 + a1) / 2 - (aExp ? 6 : 0)),
                    size: 1.0, comp: attn.id)
            b.anchors[attn.id] = (Vec3(attX, 3, (a0 + a1) / 2), Vec3(attW, 6, AL))
            layoutAttention(attn, hasFrame: hasF, nHead: nHead, a0: a0, a1: a1, e: e, expanded: aExp, attW: attW)
        }

        // MLP branch.
        let w = 3 + 4 * clampF(e, 0.25, 2)
        let hh = 1.0 + 0.7 * Float(mult)
        b.tube("\(id).mlp.in", [Vec3(0, cy, m0), Vec3(3, cy, m0), Vec3(mlpX - w / 2, cy, m0 + 2.5)], radius: 0.22, comp: mlp?.id ?? id)
        b.tube("\(id).mlp.out", [Vec3(mlpX - w / 2, cy, m1 - 2.5), Vec3(3, cy, m1), Vec3(0, cy, m1)], radius: 0.22, comp: mlp?.id ?? id)
        if let ln2 {
            let on = ln2.params["enabled"]?.boolValue ?? true
            if post { b.gate(ln2.id, center: Vec3(0, cy, m1 + 1.1), axis: .z, enabled: on, comp: ln2.id) }
            else { b.gate(ln2.id, center: Vec3(3, cy, m0), axis: .x, enabled: on, comp: ln2.id) }
            b.label("\(ln2.id).label", on ? ln2.name : "\(ln2.name) (off)",
                    Vec3(post ? 0 : 3, 6.2, post ? m1 + 1.1 : m0), size: 0.6, comp: ln2.id, lod: 1)
        }
        if let mlp {
            layoutMLP(mlp, m0: m0, m1: m1, w: w, hh: hh, e: e, expanded: mExp)
        }
        return geo
    }

    mutating func layoutAttention(_ attn: Component, hasFrame: Bool, nHead: Int, a0: Float, a1: Float, e: Float,
                                  expanded: Bool, attW: Float) {
        let id = attn.id, top = Self.top, attX = Self.attX
        let cols = min(nHead, 4), rows = (nHead + cols - 1) / cols
        let rowStart = expanded ? a0 + 6.5 : a0 + 2.2
        let comp = expanded ? "\(id).heads" : id
        let attMats = frame?.attention[id]
        for h in 0..<nHead {
            let r = h / cols, c = h % cols
            let x = attX + (Float(c) - Float(cols - 1) / 2) * 2.2
            let zr = rowStart + Float(r) * 2.2
            let H = 2.6 + 0.9 * Float(r) + 0.5 * e
            b.box("\(id).head.\(h)", Vec3(x, top + H / 2, zr), Vec3(1.6, H, 1.6), .crystal, Colormap.crystal,
                  emissive: hasFrame ? 0.6 : 0.25, shape: .cylinder, comp: comp, drill: expanded ? nil : id)
            b.label("\(id).head.\(h).label", "head \(h + 1)", Vec3(x, top + H + 0.6, zr), size: 0.5, comp: comp, lod: 1)
            if let attMats, h < attMats.count {
                let m = capped(attMats[h])
                b.add(Primitive(id: "\(id).head.\(h).map", shape: .heatmap, material: .glow,
                                position: Vec3(x, top + H - 0.85, zr - 0.85), rotation: Vec3(0, Float.pi, 0),
                                scale: Vec3(1.4, 1.4, 1), color: Colormap.sequential(1), emissive: 1.0,
                                componentID: comp, drillTarget: expanded ? nil : id, heatmap: m))
            }
        }
        _ = rows
        if expanded {
            let cattn = attn.children.first { $0.kind == TransformerTemplate.Kind.linear && $0.id.hasSuffix("c_attn") }
            let cproj = attn.children.first { $0.kind == TransformerTemplate.Kind.linear && $0.id.hasSuffix("c_proj") }
            let heads = attn.children.first { $0.kind == TransformerTemplate.Kind.heads }
            let sw = max(attW, 5)
            if let cattn {
                let zc = a0 + 2
                b.box(cattn.id, Vec3(attX, top + 0.9, zc), Vec3(sw, 1.8, 1.6), .glass, Colormap.glassTint, comp: cattn.id)
                b.label("\(cattn.id).label", cattn.name, Vec3(attX, top + 3.8, zc), size: 0.8, comp: cattn.id)
                b.cloud("\(cattn.id).act", act(cattn.id), origin: Vec3(attX, top + 2.2, zc - 0.8), width: sw, extent: 1.6,
                        orient: .horizontal, amp: 0.5, pointSize: 0.1, comp: cattn.id)
                b.anchors[cattn.id] = (Vec3(attX, top + 1, zc), Vec3(sw, 2, 2))
            }
            if let heads {
                b.label("\(heads.id).label", heads.name, Vec3(attX + attW / 2 + 2.6, 5.5, rowStart + 2.2), size: 0.8, comp: heads.id)
                b.anchors[heads.id] = (Vec3(attX, 3, rowStart + 3), Vec3(attW, 5, 9))
            }
            if let cproj {
                let zc = a1 - 2
                b.box(cproj.id, Vec3(attX, top + 0.9, zc), Vec3(sw, 1.8, 1.6), .glass, Colormap.glassTint, comp: cproj.id)
                b.label("\(cproj.id).label", cproj.name, Vec3(attX, top + 3.8, zc), size: 0.8, comp: cproj.id)
                b.cloud("\(cproj.id).act", act(cproj.id), origin: Vec3(attX, top + 2.2, zc - 0.8), width: sw, extent: 1.6,
                        orient: .horizontal, amp: 0.5, pointSize: 0.1, comp: cproj.id)
                b.anchors[cproj.id] = (Vec3(attX, top + 1, zc), Vec3(sw, 2, 2))
            }
            b.tube("\(id).flow", [Vec3(attX - attW / 2 - 1.2, 1.3, a0 + 2), Vec3(attX - attW / 2 - 1.2, 1.3, a1 - 2)],
                   radius: 0.15, comp: id)
            b.label("\(id).explain", explain(attn), Vec3(attX, 14, (a0 + a1) / 2), size: 0.9, comp: id)
        }
    }

    mutating func layoutMLP(_ mlp: Component, m0: Float, m1: Float, w: Float, hh: Float, e: Float, expanded: Bool) {
        let id = mlp.id, top = Self.top, mlpX = Self.mlpX
        let mid = (m0 + m1) / 2
        if !expanded {
            b.box(id, Vec3(mlpX, top + hh / 2, mid), Vec3(w, hh, 6), .marble, Colormap.marble, comp: id, drill: id)
            b.label("\(id).label", mlp.name, Vec3(mlpX, top + hh + 2.2, mid), size: 1.0, comp: id)
            b.anchors[id] = (Vec3(mlpX, top + hh / 2, mid), Vec3(w, hh, 6))
            let actID = id + ".act"
            b.cloud("\(id).hidden", act(actID), origin: Vec3(mlpX, top + hh + 0.6, mid - 3), width: w, extent: 6,
                    orient: .horizontal, amp: 0.7, pointSize: 0.14, comp: id)
            return
        }
        let stages = mlp.children
        let n = stages.count
        let hBase: Float = 1.7
        var maxH: Float = 0
        for (i, c) in stages.enumerated() {
            let zc = m0 + 2.5 + Float(i) * (m1 - m0 - 5) / Float(max(1, n - 1))
            let isAct = c.kind == TransformerTemplate.Kind.activation
            let isOut = i == n - 1 && !isAct
            let H = isOut ? hBase : hh
            maxH = max(maxH, H)
            b.box(c.id, Vec3(mlpX, top + H / 2, zc), Vec3(w, H, isAct ? 2.2 : 3.6), isAct ? .crystal : .glass,
                  isAct ? Colormap.crystal : Colormap.glassTint, emissive: isAct ? 0.5 : 0, comp: c.id)
            b.label("\(c.id).label", c.name, Vec3(mlpX, top + H + 2.4, zc), size: 0.8, comp: c.id)
            b.cloud("\(c.id).act", act(c.id), origin: Vec3(mlpX, top + H + 0.6, zc - 1.8), width: w, extent: 3.6,
                    orient: .horizontal, amp: 0.6, pointSize: 0.12, comp: c.id)
            b.anchors[c.id] = (Vec3(mlpX, top + H / 2, zc), Vec3(w, H, 3.6))
        }
        b.tube("\(id).flow", [Vec3(mlpX - w / 2 - 1.2, 1.3, m0 + 2.5), Vec3(mlpX - w / 2 - 1.2, 1.3, m1 - 2.5)],
               radius: 0.15, comp: id)
        b.label("\(id).explain", mlp.name + ": " + explain(mlp), Vec3(mlpX, top + maxH + 6, mid), size: 0.9, comp: id)
        b.anchors[id] = (Vec3(mlpX, top + maxH / 2, mid), Vec3(w, maxH, m1 - m0))
    }

    // MARK: Pulses

    func makePulses(geos: [BlockGeo], tileCenters: [Vec3], towerZ: Float, zf: Float, towerH: Float) -> [Pulse] {
        guard let frame, !tileCenters.isEmpty else { return [] }
        let cy = Self.canalY, attX = Self.attX, mlpX = Self.mlpX
        func path(from start: Vec3, viaWTE: Bool) -> [Vec3] {
            var p: [Vec3] = [start, Vec3(start.x, 1.2, 0.8), Vec3(viaWTE ? -6 : 6, 2.6, 4), Vec3(0, cy, 8)]
            for g in geos {
                p += [Vec3(0, cy, g.a0), Vec3(-4, cy, g.a0), Vec3(attX, 3, (g.a0 + g.a1) / 2), Vec3(-4, cy, g.a1), Vec3(0, cy, g.a1),
                      Vec3(0, cy, g.m0), Vec3(3, cy, g.m0), Vec3(mlpX, 3, (g.m0 + g.m1) / 2), Vec3(3, cy, g.m1), Vec3(0, cy, g.m1)]
            }
            p += [Vec3(0, cy, zf), Vec3(0, cy, towerZ - 2.5), Vec3(0, 6 + towerH * 0.6, towerZ)]
            return p
        }
        let dur = Double(geos.count) * 0.8 + 1.5
        var out: [Pulse] = []
        switch view.mode {
        case .training:
            guard frame.phase == .training else { return [] }
            let n = min(6, tileCenters.count)
            for k in 0..<n {
                let i = k * tileCenters.count / n
                out.append(Pulse(id: "pulse.\(i)", path: path(from: tileCenters[i], viaWTE: true), color: Colormap.tokenGlow,
                                 size: 0.45, startTime: view.time + Double(k) * 0.25, duration: dur,
                                 text: displayToken(frame.tokens[i])))
            }
        case .inference:
            guard let ni = frame.newTokenIndex, ni >= 0, ni < tileCenters.count else { return [] }
            out.append(Pulse(id: "pulse.new", path: path(from: tileCenters[ni], viaWTE: true), color: Colormap.newTokenGlow,
                             size: 0.8, startTime: view.time, duration: dur, text: displayToken(frame.tokens[ni])))
        case .architecture:
            break
        }
        return out
    }

    // MARK: Bounds and fallback

    func bounds(_ prims: [Primitive]) -> (Vec3, Vec3) {
        var lo = Vec3(Float.greatestFiniteMagnitude, Float.greatestFiniteMagnitude, Float.greatestFiniteMagnitude)
        var hi = Vec3(-Float.greatestFiniteMagnitude, -Float.greatestFiniteMagnitude, -Float.greatestFiniteMagnitude)
        func grow(_ x: Float, _ y: Float, _ z: Float) {
            lo.x = min(lo.x, x); lo.y = min(lo.y, y); lo.z = min(lo.z, z)
            hi.x = max(hi.x, x); hi.y = max(hi.y, y); hi.z = max(hi.z, z)
        }
        for p in prims where p.id != "ground" {
            switch p.shape {
            case .tube:
                let r = p.scale.x
                for q in p.path ?? [] { grow(q.x - r, q.y - r, q.z - r); grow(q.x + r, q.y + r, q.z + r) }
            case .cloud:
                var i = 0
                let pts = p.points ?? []
                while i + 3 < pts.count {
                    grow(p.position.x + pts[i], p.position.y + pts[i + 1], p.position.z + pts[i + 2]); i += 4
                }
            case .label:
                grow(p.position.x, p.position.y, p.position.z)
            default:
                let s = p.scale
                grow(p.position.x - s.x / 2, p.position.y - s.y / 2, p.position.z - s.z / 2)
                grow(p.position.x + s.x / 2, p.position.y + s.y / 2, p.position.z + s.z / 2)
            }
        }
        if lo.x > hi.x { return (.zero, .zero) }
        return (lo, hi)
    }

    /// Non-transformer specs: a plain row of slabs, one per top-level component.
    mutating func fallback() -> SceneGraph {
        var z: Float = 0
        for c in spec.root.children {
            b.box(c.id, Vec3(0, 1, z), Vec3(6, 2, 4), .marble, Colormap.marble, comp: c.id, drill: c.children.isEmpty ? nil : c.id)
            b.label("\(c.id).label", c.name, Vec3(0, 3.2, z), comp: c.id)
            z += 7
        }
        b.box("ground", Vec3(0, -0.1, z / 2), Vec3(80, 0.2, z + 60), .ground, Colormap.ground, comp: spec.root.id)
        let (lo, hi) = bounds(b.prims)
        return SceneGraph(primitives: b.prims, pulses: [],
                          viewpoints: [Viewpoint(name: "Overview", position: Vec3(14, 10, -12), target: Vec3(0, 1, z / 2))],
                          boundsMin: lo, boundsMax: hi)
    }
}
