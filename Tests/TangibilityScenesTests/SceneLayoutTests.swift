import Testing
import TangibilityModel
@testable import TangibilityScene

private let tmpl = TransformerTemplate()
private func spec() -> ModelSpec { tmpl.makeDefault() }
private func lay(_ s: ModelSpec, frame: Frame? = nil, view: ViewState = ViewState()) -> SceneGraph {
    SceneLayout.layout(spec: s, frame: frame, view: view)
}
private func ids(_ g: SceneGraph) -> Set<String> { Set(g.primitives.map(\.id)) }

@Suite struct SceneLayoutTests {
    @Test func deterministic() {
        let s = spec()
        let f = SyntheticFrame.make(spec: s)
        let v = ViewState(mode: .training, expanded: ["h.0.mlp", "h.1.attn"], selected: "h.2")
        #expect(lay(s, frame: f, view: v) == lay(s, frame: f, view: v))
    }

    @Test func uniqueIDs() {
        let s = spec()
        let f = SyntheticFrame.make(spec: s)
        var all = Set<String>()
        s.root.walk { c, _ in all.insert(c.id) }
        for view in [ViewState(), ViewState(mode: .training, expanded: all, selected: "h.0.attn"),
                     ViewState(mode: .inference, expanded: ["h.0"], selected: "wte")] {
            for fr in [nil, f] {
                let g = lay(s, frame: fr, view: view)
                #expect(g.primitives.count == ids(g).count)
                #expect(g.pulses.count == Set(g.pulses.map(\.id)).count)
            }
        }
    }

    @Test func everyComponentRepresented() {
        let s = spec()
        func represented(_ g: SceneGraph) -> Set<String> { Set(g.primitives.compactMap(\.componentID)) }
        // Collapsed: model, top-level parts, block parts.
        let g = lay(s)
        let rep = represented(g)
        s.root.walk { c, depth in
            if depth <= 2 { #expect(rep.contains(c.id), "missing \(c.id)") }
        }
        // Everything expanded: every component.
        var all = Set<String>()
        s.root.walk { c, _ in all.insert(c.id) }
        let gx = lay(s, view: ViewState(expanded: all))
        let repx = represented(gx)
        s.root.walk { c, _ in #expect(repx.contains(c.id), "missing \(c.id) when expanded") }
        // Drill targets are set for components with children (except the root).
        for p in gx.primitives where p.id == "h.0.platform" { #expect(p.drillTarget == "h.0") }
        #expect(g.primitives.first { $0.id == "h.0.attn.head.0" }?.drillTarget == "h.0.attn")
        #expect(g.primitives.first { $0.id == "h.0.mlp" }?.drillTarget == "h.0.mlp")
    }

    @Test func moreBlocksLongerCity() throws {
        let s = spec()
        let s2 = try tmpl.apply(.setRepeat(kind: "block", count: 8), to: s)
        let b1 = lay(s), b2 = lay(s2)
        #expect(b2.boundsMax.z - b2.boundsMin.z > b1.boundsMax.z - b1.boundsMin.z + 50)
        #expect(b2.viewpoints.count == b1.viewpoints.count + 4)
        #expect(b1.viewpoints.map(\.name).prefix(2) == ["Overview", "Input"])
        #expect(b1.viewpoints.last?.name == "Output")
    }

    @Test func variantsAreVisible() throws {
        let s = spec()
        let wide = try tmpl.apply(.setParam(componentID: "model", key: "n_embd", value: .int(256)), to: s)
        let w1 = lay(s).primitives.first { $0.id == "h.0.mlp" }!.scale.x
        #expect(lay(wide).primitives.first { $0.id == "h.0.mlp" }!.scale.x > w1)
        let heads8 = try tmpl.apply(.setParam(componentID: "h.0.attn", key: "n_head", value: .int(8)), to: s)
        func towers(_ g: SceneGraph) -> Int { g.primitives.filter { $0.id.hasPrefix("h.0.attn.head.") && !$0.id.contains("label") }.count }
        #expect(towers(lay(heads8)) == 8 && towers(lay(s)) == 4)
        let post = try tmpl.apply(.setParam(componentID: "h.0", key: "norm", value: .choice("post")), to: s)
        let pre = lay(s).primitives.first { $0.id == "h.0.ln_1.top" }!.position
        let pst = lay(post).primitives.first { $0.id == "h.0.ln_1.top" }!.position
        #expect(pre != pst)
    }

    @Test func residualOffRemovesTube() throws {
        let s = spec()
        #expect(ids(lay(s)).contains("h.0.res_attn"))
        let off = try tmpl.apply(.setParam(componentID: "h.0", key: "residual_attn", value: .bool(false)), to: s)
        let g = lay(off)
        #expect(!ids(g).contains("h.0.res_attn"))
        #expect(ids(g).contains("h.0.res_mlp"))
        #expect(ids(g).contains("h.1.res_attn"))
    }

    @Test func expandingMLPAddsChildren() {
        let s = spec()
        let f = SyntheticFrame.make(spec: s)
        let before = ids(lay(s, frame: f)), g = lay(s, frame: f, view: ViewState(expanded: ["h.0.mlp"]))
        let after = ids(g)
        for c in ["h.0.mlp.c_fc", "h.0.mlp.act", "h.0.mlp.c_proj"] {
            #expect(!before.contains(c) && after.contains(c))
            #expect(g.primitives.contains { $0.id == c + ".act.pos" || $0.id == c + ".act.neg" })
        }
        #expect(g.primitives.contains { $0.id == "h.0.mlp.explain" && ($0.text ?? "").contains("two-layer") })
        #expect(g.viewpoints.contains { $0.name.hasPrefix("Focus") })
        #expect(!(ids(lay(s)).contains("h.0.mlp.c_fc")))
    }

    @Test func frameDrivenShapes() {
        let s = spec()
        let f = SyntheticFrame.make(spec: s)
        let T = f.tokens.count
        let g = lay(s, frame: f, view: ViewState(mode: .training))
        let maps = g.primitives.filter { $0.shape == .heatmap }
        #expect(maps.count == 4 * 4)
        for m in maps { #expect(m.heatmap?.rows == T && m.heatmap?.cols == T) }
        #expect(g.primitives.filter { $0.id.hasPrefix("tok.") && !$0.id.hasSuffix("label") }.count == T)
        for p in g.primitives where p.shape == .cloud { #expect((p.points!.count / 4) <= 64 * 64) }
        #expect(g.primitives.contains { $0.id == "h.0.resid.pos" })
        #expect(g.primitives.contains { $0.id == "h.0.mlp.hidden.pos" })
        // Without a frame: structure only, nothing invented.
        let n = lay(s)
        #expect(!n.primitives.contains { $0.shape == .heatmap || $0.shape == .cloud })
        #expect(n.pulses.isEmpty)
    }

    @Test func pulses() {
        let s = spec()
        let tr = lay(s, frame: SyntheticFrame.make(spec: s), view: ViewState(mode: .training, time: 5))
        #expect(!tr.pulses.isEmpty && tr.pulses.allSatisfy { $0.startTime >= 5 && $0.duration >= 0.5 * 4 })
        let inf = lay(s, frame: SyntheticFrame.make(spec: s, phase: .inference), view: ViewState(mode: .inference))
        #expect(inf.pulses.count == 1)
        #expect(inf.pulses[0].text == "e")
        #expect(inf.pulses[0].path.last!.z > inf.boundsMax.z - 30)
    }

    @Test func selectionHighlight() {
        let g = lay(spec(), view: ViewState(selected: "h.0.mlp"))
        #expect(g.primitives.contains { $0.id == "sel.h.0.mlp" })
    }

    @Test func colormaps() {
        #expect(Colormap.diverging(-1).b > Colormap.diverging(-1).r)
        #expect(Colormap.diverging(1).r > Colormap.diverging(1).b)
        #expect(Colormap.sequential(1) == RGBA(1, 1, 1))
    }

    @Test func timeBudget() {
        let s = spec()
        let f = SyntheticFrame.make(spec: s)
        let clock = ContinuousClock()
        _ = lay(s)
        var best = Duration.seconds(10)
        var bestFrame = Duration.seconds(10)
        for _ in 0..<10 {
            best = min(best, clock.measure { _ = lay(s) })
            bestFrame = min(bestFrame, clock.measure { _ = lay(s, frame: f, view: ViewState(mode: .training)) })
        }
        print("layout best: no frame \(best), with frame \(bestFrame)")
        #expect(best < .milliseconds(5))
        #expect(bestFrame < .milliseconds(25))   // generous: debug builds, point clouds
    }
}
