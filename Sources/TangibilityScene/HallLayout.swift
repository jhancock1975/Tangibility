import TangibilityModel

/// The inside of the model, at life size: a hall to stand in and walk down. Used by room mode.
///
/// Floor at y = 0, runs along +Z, walls at x = +-halfWidth (+X is on your left facing +Z).
/// Each block is two bays: attention (every head's map as a panel at eye height, both walls), then
/// MLP (hidden activations on the left wall, what the block passes on to the right). LayerNorms are
/// arches you walk through; the residual stream runs overhead. The last bays turn the final notes into
/// a character: every vocabulary entry has a lane that carries its logit, then its chance, to the end wall.
enum HallLayout {
    static let halfWidth: Float = 2.0, height: Float = 3.6, streamY: Float = 3.0
    static let attnBay: Float = 3.4, mlpBay: Float = 3.0, endBay: Float = 3.2
    /// Input: a gap to stand back and read the text, then the embedding table, then the text as numbers (endBay).
    static let textBay: Float = 2.4, tableBay: Float = 3.4
    /// Output: scores, then chances, then the pick.
    static let laneBay: Float = 3.0, pickBay: Float = 3.4

    struct Bays { var a0: Float, a1: Float, m1: Float }

    /// One horizontal lane per vocabulary entry, first half on the left wall. Shared by the embedding
    /// table and the output so a character is at the same place on the way in and on the way out.
    struct Lanes {
        let perWall: Int, height: Float
        init(count: Int) { perWall = max(1, (count + 1) / 2); height = min(0.12, 2.2 / Float(perWall)) }
        func at(_ i: Int) -> (side: Float, y: Float) { (i < perWall ? 1 : -1, 2.52 - (Float(i % perWall) + 0.5) * height) }
    }

    /// Where token `i`'s column is in the bay before block 1. First letter on the viewer's left.
    static func columnZ(_ i: Int, _ count: Int, _ side: Float) -> Float {
        let u = (Float(i) + 0.5) / Float(max(1, count)) * (endBay - 0.3)
        return side > 0 ? -endBay + 0.15 + u : -0.15 - u
    }

    static func layout(spec: ModelSpec, frame: Frame?, view: ViewState) -> SceneGraph {
        let K = TransformerTemplate.Kind.self
        let b = Builder(), W = halfWidth, sy = streamY
        var panels: [HallPanel] = []
        let root = spec.root
        let blocks = root.children.filter { $0.kind == K.block }
        func act(_ id: String) -> Matrix? { frame?.activations[id] }

        /// Dark translucent wall: the room shows through, the data stands out. side +1 = left (+X).
        func wall(_ id: String, _ side: Float, _ z0: Float, _ z1: Float, comp: String) {
            let on = view.selected == comp
            b.box("room.\(id).wall", Vec3(side * (W + 0.05), height / 2, (z0 + z1) / 2), Vec3(0.03, height, z1 - z0), .glow,
                  on ? RGBA(0.02, 0.32, 0.30, 0.65) : RGBA(0.005, 0.03, 0.045, 0.6), comp: comp)
        }
        func explain(_ id: String, _ title: String, _ body: String, _ side: Float, _ z0: Float, _ z1: Float,
                     _ y0: Float = 0, _ y1: Float = height) {
            panels.append(HallPanel(id: id, title: title, body: body, min: Vec3(side * W - 0.06, y0, z0), max: Vec3(side * W + 0.06, y1, z1)))
        }
        /// Tokens run along the wall, channels run up it, each point leans out by its value.
        func activations(_ id: String, _ m: Matrix?, _ side: Float, _ z0: Float, _ z1: Float, comp: String) {
            let n = b.prims.count
            b.cloud("room.\(id)", m, origin: Vec3(side * W, 0.35, (z0 + z1) / 2), width: z1 - z0 - 0.3, extent: 2.1,
                    orient: .vertical, amp: 0.18, pointSize: 0.034, comp: comp)
            for i in n..<b.prims.count {
                // The city's clouds are read from behind; from inside, the first letter goes on the left.
                if var q = b.prims[i].points { for k in stride(from: 0, to: q.count, by: 4) { q[k] = -q[k] }; b.prims[i].points = q }
                b.prims[i].rotation = Vec3(0, -side * Float.pi / 2, 0); b.prims[i].lod = 0
            }
        }
        func title(_ id: String, _ text: String, _ side: Float, _ z: Float, comp: String) {
            b.label("room.\(id).title", text, Vec3(side * (W - 0.12), 2.72, z), size: 0.15, comp: comp)
        }
        func arch(_ c: Component?, _ z: Float) {
            guard let c else { return }
            let on = c.params["enabled"]?.boolValue ?? true
            let mat: Material = on ? .marble : .glass, col = on ? Colormap.marble : Colormap.glassTint
            for (k, s) in [("l", Float(1)), ("r", Float(-1))] {
                b.box("room.\(c.id).\(k)", Vec3(s * W, height / 2, z), Vec3(0.24, height, 0.24), mat, col, comp: c.id)
            }
            b.box("room.\(c.id).top", Vec3(0, height + 0.12, z), Vec3(2 * W + 0.24, 0.24, 0.24), mat, col, comp: c.id)
            b.label("room.\(c.id).title", on ? c.name : "\(c.name) (off)", Vec3(0, height - 0.22, z), size: 0.12, comp: c.id)
        }
        func stream(_ id: String, _ z0: Float, _ z1: Float, comp: String) {
            b.tube("room.\(id)", [Vec3(0, sy, z0), Vec3(0, sy, z1)], radius: 0.13, comp: comp)
        }
        /// A branch from the stream to a wall, or back.
        func branch(_ id: String, _ side: Float, from z: Float, to w: Vec3, comp: String) {
            b.tube("room.\(id)", [Vec3(0, sy, z), Vec3(side * W * 0.5, sy - 0.03, (z * 2 + w.z) / 3), Vec3(side * W * 0.9, sy - 0.2, w.z), w],
                   radius: 0.03, comp: comp)
        }

        // MARK: Input
        let tokens = frame?.tokens ?? []
        let t1 = -endBay, t0 = t1 - tableBay, back = t0 - textBay, cols = 16
        let vocab = (frame?.nextScores ?? []).map(\.token)
        // While writing, the text already ends with the new letter, which the blocks haven't read yet.
        let read = frame?.newTokenIndex.map { Array(tokens.prefix($0)) } ?? tokens
        var lookBacks: [LookBack] = []
        b.box("room.input.wall", Vec3(0, height / 2, back - 0.05), Vec3(2 * W, height, 0.03), .glow, RGBA(0.005, 0.03, 0.045, 0.6), comp: "model")
        b.label("room.input.title", "Input", Vec3(0, 2.72, back + 0.12), size: 0.22, comp: "model")
        var tiles: [Vec3] = []
        for (i, t) in tokens.enumerated() {
            // Read from inside the hall, facing the wall (-Z), so x grows to the right.
            let p = Vec3((Float(i % cols) - Float(cols - 1) / 2) * 0.235, 2.35 - Float(i / cols) * 0.3, back)
            tiles.append(p)
            let new = i == frame?.newTokenIndex
            b.box("room.tok.\(i)", p, Vec3(0.2, 0.25, 0.03), .glow, new ? RGBA(0.5, 0.36, 0.06) : RGBA(0.03, 0.22, 0.22), comp: "wte")
            b.label("room.tok.\(i).label", displayToken(t), Vec3(p.x, p.y, back + 0.05), size: 0.13, comp: "wte")
        }
        for (id, side) in [("wte", Float(1)), ("wpe", Float(-1))] {
            wall(id, side, t1, 0, comp: id)
            activations("\(id).act", act(id), side, t1, 0, comp: id)
            title(id, id == "wte" ? "The text as numbers" : "Positions as numbers", side, t1 / 2, comp: id)
            // Lit while a letter arrives in its column.
            for i in tokens.indices {
                b.box("room.\(id).hot.\(i)", Vec3(side * (W - 0.02), 1.4, columnZ(i, tokens.count, side)), Vec3(0.02, 2.2, max(0.03, (endBay - 0.3) / Float(tokens.count))),
                      .glow, RGBA(1, 0.78, 0.25, 0.5), comp: id)
            }
        }
        stream("stream.in", t1 + 0.4, 0, comp: "wte")

        // The look-up table: a lane per character, in the same place as its score lane at the far end.
        let table = Lanes(count: vocab.count)
        for (k, s) in [("l", Float(1)), ("r", Float(-1))] {
            wall("table.\(k)", s, t0, t1, comp: "wte")
            title("table.\(k)", root.find("wte")?.name ?? "Token embedding", s, (t0 + t1) / 2, comp: "wte")
            explain("table.\(k)", "The look-up table: letters to numbers", HallGuide.table(vocab.count, tied: root.params["tie_weights"]?.boolValue ?? true), s, t0, t1)
        }
        if let m = frame?.embeddingTable, m.rows == vocab.count, m.cols > 0 {
            let peak = max(1e-9, m.data.map { abs($0) }.max() ?? 0), x0 = t0 + 0.4, dz = (tableBay - 0.6) / Float(m.cols)
            for (k, s) in [("l", Float(1)), ("r", Float(-1))] {
                var pos: [Float] = [], neg: [Float] = []
                for r in 0..<m.rows where table.at(r).side == s {
                    for c in 0..<m.cols {
                        let v = m[r, c] / peak
                        if abs(v) < 0.03 { continue }
                        let p: [Float] = [0, table.at(r).y, x0 + (Float(c) + 0.5) * dz, abs(v)]
                        if v > 0 { pos += p } else { neg += p }
                    }
                }
                for (n, pts, sign) in [("pos", pos, Float(0.85)), ("neg", neg, Float(-0.85))] where !pts.isEmpty {
                    let e = min(dz, table.height) * 0.95
                    b.add(Primitive(id: "room.table.\(k).\(n)", shape: .cloud, material: .glow, position: Vec3(s * (W - 0.02), 0, 0),
                                    scale: Vec3(e, e, e), color: Colormap.diverging(sign), emissive: 1.5, componentID: "wte", points: pts))
                }
            }
        }
        for (r, t) in vocab.enumerated() {
            let (s, y) = table.at(r)
            b.label("room.table.\(r).char", displayToken(t), Vec3(s * (W - 0.06), y, t0 + 0.25), size: table.height * 0.8, comp: "wte")
            b.box("room.table.hot.\(r)", Vec3(s * (W - 0.03), y, (t0 + t1) / 2), Vec3(0.03, table.height * 1.1, tableBay - 0.3), .glow,
                  RGBA(1, 0.78, 0.25, 0.55), comp: "wte")
        }

        panels.append(HallPanel(id: "input", title: "The text it is reading", body: HallGuide.input(tokens.count, new: frame?.newTokenIndex.map { tokens[$0] }),
                                min: Vec3(-W, 0, back - 0.1), max: Vec3(W, height, back)))
        explain("wte", "The text, as numbers", HallGuide.wte, 1, t1, 0)
        explain("wpe", "Where each letter sits", HallGuide.wpe, -1, t1, 0)

        // MARK: Blocks
        var stands = [("Input", t0 - 0.2), ("Look-up table", t0 + 1.4), ("Text as numbers", t1 + 1.2)].map {
            Viewpoint(name: $0.0, position: Vec3(0, 0, $0.1), target: Vec3(0, 1.5, 0))
        }
        var bays: [Bays] = []
        var z: Float = 0
        for (i, blk) in blocks.enumerated() {
            let id = blk.id
            let attn = blk.children.first { $0.kind == K.attention }, mlp = blk.children.first { $0.kind == K.mlp }
            let norms = blk.children.filter { $0.kind == K.layerNorm }
            let post = blk.params["norm"]?.choiceValue == "post"
            let g = Bays(a0: z, a1: z + attnBay, m1: z + attnBay + mlpBay)
            bays.append(g); z = g.m1
            arch(norms.first, post ? g.a1 - 0.2 : g.a0)
            arch(norms.count > 1 ? norms[1] : nil, post ? g.m1 - 0.2 : g.a1)
            let bn = "Block \(i + 1)"
            stands.append(Viewpoint(name: "\(bn) attention", position: Vec3(0, 0, g.a0 + 0.9), target: Vec3(0, 1.5, g.a1)))
            stands.append(Viewpoint(name: "\(bn) neurons", position: Vec3(0, 0, g.a1 + 0.9), target: Vec3(0, 1.5, g.m1)))

            if blk.params["residual_attn"]?.boolValue ?? true { stream("\(id).res_attn", g.a0, g.a1, comp: id) }
            if blk.params["residual_mlp"]?.boolValue ?? true { stream("\(id).res_mlp", g.a1, g.m1, comp: id) }
            for (k, zz) in [("attn", g.a1), ("mlp", g.m1)] {
                b.box("room.\(id).add_\(k)", Vec3(0, sy, zz), Vec3(0.36, 0.36, 0.36), .glow, Colormap.lightLiquid, emissive: 1, shape: .sphere, comp: id)
            }

            if let attn {
                let n = max(1, attn.params["n_head"]?.intValue ?? 4), maps = frame?.attention[attn.id]
                let perSide = (n + 1) / 2, rows = perSide > 2 ? 2 : 1, across = (perSide + rows - 1) / rows
                // The squares hang above the line of text and its arches (LookBack).
                let slot = (attnBay - 0.4) / Float(across), size = min(rows == 1 ? 1.15 : 0.56, slot - 0.1)
                var heads: [LookBack.Head] = []
                for s in [Float(1), Float(-1)] {
                    wall("\(attn.id).\(s > 0 ? "l" : "r")", s, g.a0, g.a1, comp: attn.id)
                    title("\(attn.id).\(s > 0 ? "l" : "r")", "\(bn) attention", s, (g.a0 + g.a1) / 2, comp: attn.id)
                    branch("\(attn.id).out.\(s > 0 ? "l" : "r")", s, from: g.a1, to: Vec3(s * W, 2.5, g.a1 - 0.35), comp: attn.id)
                }
                for h in 0..<n {
                    let s: Float = h % 2 == 0 ? 1 : -1, k = h / 2
                    let zz = g.a0 + 0.2 + slot * (Float(k % across) + 0.5)
                    let y: Float = rows == 1 ? 1.95 : (k / across == 0 ? 2.24 : 2.24 - size - 0.12)
                    let c = Vec3(s * (W - 0.02), y, zz)
                    explain("\(attn.id).head.\(h)", "\(bn), head \(h + 1): what it looks back at", HallGuide.head(maps.flatMap { h < $0.count ? $0[h] : nil }, read),
                            s, zz - slot / 2, zz + slot / 2, y - size / 2 - 0.1, y + size / 2 + 0.05)
                    if let maps, h < maps.count {
                        b.add(Primitive(id: "room.\(attn.id).head.\(h).map", shape: .heatmap, material: .glow, position: c,
                                        rotation: Vec3(0, -s * Float.pi / 2, 0), scale: Vec3(size, size, 1),
                                        color: Colormap.sequential(1), emissive: 1, componentID: attn.id, heatmap: capped(maps[h])))
                        if maps[h].rows == read.count, maps[h].cols == read.count {
                            heads.append(.init(index: h, panel: "\(attn.id).head.\(h)", side: s, y: y, z: zz, size: size, weights: maps[h]))
                        }
                    }
                    b.label("room.\(attn.id).head.\(h).label", "head \(h + 1)", Vec3(s * (W - 0.1), y - size / 2 - 0.06, zz), size: 0.08, comp: attn.id)
                    b.prims[b.prims.count - 1].color = Colormap.head(k)
                    if k / across == 0 { branch("\(attn.id).in.\(h)", s, from: g.a0, to: Vec3(s * W, y + size / 2, zz), comp: attn.id) }
                }
                if !heads.isEmpty {
                    let look = LookBack(id: attn.id, z0: g.a0, z1: g.a1, letters: read, heads: heads)
                    lookBacks.append(look)
                    for s in [Float(1), Float(-1)] where heads.contains(where: { $0.side == s }) {
                        let panel = look.rowPanel(s)
                        explain(panel, "Who is it looking back at?", look.caption(read.count - 1, on: panel) ?? "", s, g.a0, g.a1, 0.2, 1.25)
                    }
                }
            }
            if let mlp {
                let mid = (g.a1 + g.m1) / 2
                wall(mlp.id, 1, g.a1, g.m1, comp: mlp.id)
                activations("\(mlp.id).hidden", act(mlp.id + ".act"), 1, g.a1, g.m1, comp: mlp.id)
                title(mlp.id, "\(bn) neurons", 1, mid, comp: mlp.id)
                branch("\(mlp.id).in", 1, from: g.a1, to: Vec3(W, 2.5, g.a1 + 0.5), comp: mlp.id)
                branch("\(mlp.id).out", 1, from: g.m1, to: Vec3(W, 2.5, g.m1 - 0.35), comp: mlp.id)
                wall(id, -1, g.a1, g.m1, comp: id)
                activations("\(id).resid", act(id), -1, g.a1, g.m1, comp: id)
                explain(mlp.id, "\(bn): its neurons at work", HallGuide.mlp, 1, g.a1, g.m1)
                explain(id, "\(bn): what it passes on", HallGuide.passedOn(i + 1 < blocks.count ? "block \(i + 2)" : "the final guess"), -1, g.a1, g.m1)
                title(id, "\(bn) result", -1, mid, comp: id)
            }
        }

        // MARK: Output
        let z1 = z + laneBay, z2 = z1 + laneBay, end = z2 + pickBay
        let scores = frame?.nextScores ?? []
        let picked = frame?.newTokenIndex.map { tokens[$0] }
        let last = frame?.newTokenIndex == 0 ? tokens.first : read.last
        arch(root.find("ln_f"), z)
        stream("stream.out", z, z + 0.5, comp: "ln_f")
        for (k, s) in [("l", Float(1)), ("r", Float(-1))] {
            wall("lm_head.scores.\(k)", s, z, z1, comp: "lm_head")
            wall("lm_head.chances.\(k)", s, z1, z2, comp: "lm_head")
            wall("lm_head.pick.\(k)", s, z2, end, comp: "lm_head")
            title("lm_head.scores.\(k)", "Scores (logits)", s, (z + z1) / 2, comp: "lm_head")
            title("lm_head.chances.\(k)", "Chances (softmax)", s, (z1 + z2) / 2, comp: "lm_head")
            branch("lm_head.in.\(k)", s, from: z + 0.4, to: Vec3(s * W, 2.5, z + 1.7), comp: "lm_head")
            explain("scores.\(k)", "A score for every character", HallGuide.scores(scores, after: last), s, z, z1)
            explain("chances.\(k)", "Scores become chances", HallGuide.chances(scores), s, z1, z2)
        }
        // One lane per character, same height in both bays. First half of the vocabulary on the left.
        let lanes = Lanes(count: scores.count), laneH = lanes.height
        let peak = max(1e-6, scores.map { abs($0.logit) }.max() ?? 1)
        let best = scores.indices.sorted { scores[$0].probability > scores[$1].probability }.prefix(5)
        // The favourite's bar spans the bay; the others are in proportion.
        let topChance = max(1e-6, scores.map(\.probability).max() ?? 1)
        func chanceLength(_ s: TokenScore) -> Float { max(0.004, s.probability / topChance * 1.9) }
        for (i, sc) in scores.enumerated() {
            let (s, y) = lanes.at(i), x = s * (W - 0.01), hot = best.contains(i), text = laneH * 0.8
            let len = max(0.004, abs(sc.logit) / peak * 1.1), mid = z + 1.7
            b.box("room.score.\(i)", Vec3(x, y, mid + (sc.logit < 0 ? -len : len) / 2), Vec3(0.03, laneH * 0.7, len), .glow,
                  Colormap.diverging(sc.logit < 0 ? -0.85 : 0.85), comp: "lm_head")
            b.label("room.score.\(i).char", displayToken(sc.token), Vec3(s * (W - 0.06), y, z + 0.35), size: text, comp: "lm_head")
            let p = chanceLength(sc)
            b.box("room.chance.\(i)", Vec3(x, y, z1 + 0.45 + p / 2), Vec3(0.03, laneH * 0.7, p), .glow,
                  hot ? Colormap.newTokenGlow : RGBA(0.10, 0.45, 0.45), comp: "lm_head")
            b.label("room.chance.\(i).char", displayToken(sc.token), Vec3(s * (W - 0.06), y, z1 + 0.25), size: text, comp: "lm_head")
            if hot {
                b.label("room.chance.\(i).pct", HallGuide.percent(sc.probability), Vec3(s * (W - 0.06), y, z1 + 0.45 + p + 0.16), size: text, comp: "lm_head")
            }
        }

        // End wall. Facing +Z, +X is on the left: favourites left to right, each fed by its lane.
        b.box("room.out.wall", Vec3(0, height / 2, end + 0.05), Vec3(2 * W, height, 0.03), .glow, RGBA(0.005, 0.03, 0.045, 0.6), comp: "lm_head")
        for (k, i) in best.enumerated() {
            let sc = scores[i], (s, y) = lanes.at(i), won = picked == sc.token
            let h = max(0.02, sc.probability * 0.8), x = 1.4 - Float(k) * 0.7
            b.box("room.out.bar.\(k)", Vec3(x, 0.35 + h / 2, end - 0.06), Vec3(0.42, h, 0.08), .glow,
                  won ? Colormap.newTokenGlow : RGBA(0.10, 0.45, 0.45), emissive: 0.5, comp: "lm_head")
            b.label("room.out.bar.\(k).label", "\(displayToken(sc.token)) \(HallGuide.percent(sc.probability))", Vec3(x, 0.35 + h + 0.12, end - 0.12), size: 0.13, comp: "lm_head")
            let from = z1 + 0.45 + chanceLength(sc)
            b.tube("room.out.line.\(k)", [Vec3(s * (W - 0.02), y, min(from + 0.35, z2)), Vec3(s * (W - 0.02), y, z2 + 0.6), Vec3(x, 0.35 + h, end - 0.08)],
                   radius: won ? 0.02 : 0.008, color: won ? Colormap.newTokenGlow : Colormap.lightLiquid, comp: "lm_head")
        }
        if let shown = picked ?? best.first.map({ scores[$0].token }) {
            b.label("room.out.title", picked == nil ? "Favourite for the next character" : "Picked", Vec3(0, 2.72, end - 0.12), size: 0.16, comp: "lm_head")
            b.label("room.out.char", displayToken(shown), Vec3(0, 2.15, end - 0.14), size: 0.6, comp: "lm_head")
            let text = (picked == nil ? tokens : tokens.dropLast()).suffix(22).map(displayToken).joined()
            b.label("room.out.text", picked == nil ? text + " ?" : text + displayToken(shown), Vec3(0, 1.55, end - 0.12), size: 0.15, comp: "lm_head")
        }
        stands.append(Viewpoint(name: "Scores", position: Vec3(0, 0, z + 1.2), target: Vec3(0, 1.5, end)))
        stands.append(Viewpoint(name: "Chances", position: Vec3(0, 0, z1 + 1.2), target: Vec3(0, 1.5, end)))
        stands.append(Viewpoint(name: "The pick", position: Vec3(0, 0, z2 + 0.4), target: Vec3(0, 1.5, end)))
        panels.append(HallPanel(id: "output", title: picked == nil ? "Its guess for the next character" : "The character it picked",
                                body: picked.map { HallGuide.picked($0, scores) } ?? HallGuide.guess(scores, after: last),
                                min: Vec3(-W, 0, end - 0.15), max: Vec3(W, height, end + 0.1)))
        panels.append(HallPanel(id: "stream", title: "The main line", body: HallGuide.stream,
                                min: Vec3(-0.3, sy - 0.3, back), max: Vec3(0.3, sy + 0.3, z + 0.5)))

        // The edges of the floor, so the hall sits on the real one.
        for (k, s) in [("l", Float(1)), ("r", Float(-1))] {
            b.tube("room.edge.\(k)", [Vec3(s * W, 0.02, back), Vec3(s * W, 0.02, end)], radius: 0.02, comp: nil)
        }

        var g = SceneGraph(primitives: b.prims, pulses: pulses(frame, time: view.time, tiles: tiles, vocab: vocab, bays: bays, lanes: z, end: end), viewpoints: [],
                          boundsMin: Vec3(-W, 0, back), boundsMax: Vec3(W, height, end), standpoints: stands)
        g.panels = panels
        g.lookBacks = lookBacks
        return g
    }

    /// Learning: letters leave the text, become their column of numbers, ride the stream and dip past you
    /// into each bay. Writing: the picked letter flies back to the text, then rides through to the scores.
    private static func pulses(_ frame: Frame?, time: Double, tiles: [Vec3], vocab: [String], bays: [Bays], lanes z: Float, end: Float) -> [Pulse] {
        guard let frame, !tiles.isEmpty else { return [] }
        let sy = streamY - 0.25, W = halfWidth, T = tiles.count
        let lanes = Lanes(count: vocab.count), row = Dictionary(vocab.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let t1 = -endBay, t0 = t1 - tableBay
        func entering(_ i: Int) -> [Vec3] {
            var p = [tiles[i], Vec3(tiles[i].x * 0.8, tiles[i].y, tiles[i].z + 0.5)]
            if let r = row[frame.tokens[i]] {
                let (s, y) = lanes.at(r), x = s * (W - 0.12)
                p += [Vec3(x, y, t0 + 0.25), Vec3(x, y, (t0 + t1) / 2), Vec3(x, y, t1 - 0.25)]
                if s < 0 { p.append(Vec3(0, 2.3, t1 + 0.2)) }
            }
            return p + [Vec3(W - 0.12, 1.6, columnZ(i, T, 1)), Vec3(W - 0.12, 1.3, columnZ(i, T, 1)), Vec3(0, sy, -0.2)]
        }
        /// Lights the letter's row in the table, then its column and its position's column together.
        func lit(_ i: Int, _ p: Pulse) -> Pulse {
            var p = p
            p.lights = (row[frame.tokens[i]].map { [PulseLight(at: "room.table.hot.\($0)", ids: ["room.table.hot.\($0)"])] } ?? [])
                + [PulseLight(at: "room.wte.hot.\(i)", ids: ["room.wte.hot.\(i)", "room.wpe.hot.\(i)"])]
            return p
        }
        if let new = frame.newTokenIndex {
            guard new < T else { return [] }
            let t = displayToken(frame.tokens[new]), key = Int(time * 1000)
            let back = [Vec3(0, 2.15, end - 0.3), Vec3(0, 2.4, end - 1.5), Vec3(0, 2.4, z), Vec3(0, 2.4, 0), Vec3(0, 2.2, tiles[new].z + 1.5), Vec3(tiles[new].x, tiles[new].y, tiles[new].z + 0.1)]
            let on = entering(new) + bays.map { Vec3(0, sy, $0.a1) } + [Vec3(0, sy, z), Vec3(0, 1.8, z + 1.5)]
            return [Pulse(id: "room.back.\(key)", path: back, color: Colormap.newTokenGlow, size: 0.2, startTime: time + 0.5, duration: 1.4, text: t),
                    lit(new, Pulse(id: "room.on.\(key)", path: on, color: Colormap.newTokenGlow, size: 0.2, startTime: time + 1.9, duration: 3.6, text: t))]
        }
        // Every letter in turn: off the text, along its row of the table, into its column.
        let gap = 0.8
        let reading = (0..<T).map { i in
            var p = lit(i, Pulse(id: "room.read.\(i)", path: Array(entering(i).dropLast()), color: Colormap.newTokenGlow, size: 0.12,
                                 startTime: Double(i) * gap, duration: 4, text: displayToken(frame.tokens[i])))
            p.period = Double(T) * gap
            return p
        }
        let n = min(6, T), duration = Double(bays.count) * 3 + 5
        return reading + (0..<n).map { k in
            let i = k * T / n, s: Float = k % 2 == 0 ? 1 : -1
            var p = [Vec3(W - 0.35, 1.4, columnZ(i, T, 1)), Vec3(0, sy, -0.2)]
            for g in bays {
                p += [Vec3(0, sy, g.a0 + 0.2), Vec3(s * (W - 0.45), 1.6, (g.a0 + g.a1) / 2), Vec3(0, sy, g.a1),
                      Vec3(W - 0.45, 1.5, (g.a1 + g.m1) / 2), Vec3(0, sy, g.m1 - 0.1)]
            }
            p.append(Vec3(s * (W - 0.4), 1.6, z + 1.2))
            return Pulse(id: "room.pulse.\(i)", path: p, color: Colormap.tokenGlow, size: 0.12,
                         startTime: Double(k) * duration / Double(n), duration: duration, text: displayToken(frame.tokens[i]))
        }
    }
}
