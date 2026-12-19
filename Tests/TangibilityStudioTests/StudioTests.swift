import Testing
import TangibilityModel
import TangibilityStudio

@Suite struct StudioTests {
    // Small corpus and model so the test is fast in debug.
    static let corpus = String(repeating: "the quick brown fox jumps over the lazy dog. ", count: 200)

    func small() throws -> Studio {
        let s = Studio(corpus: Self.corpus)
        try s.apply(.setParam(componentID: "model", key: "n_embd", value: .int(32)))
        try s.apply(.setParam(componentID: "model", key: "block_size", value: .int(16)))
        try s.apply(.setRepeat(kind: "block", count: 2))
        s.trainConfig.batchSize = 4
        return s
    }

    @Test func trainProducesFrameAndScene() throws {
        let s = try small()
        let f = try s.train(steps: 3)
        #expect(f.loss != nil)
        #expect(s.status().step == 3)
        let g = s.scene(time: 0)
        #expect(g.primitives.contains { $0.shape == .heatmap })
        #expect(!g.pulses.isEmpty)
    }

    @Test func editStartsNewRunAndDiffs() throws {
        let s = try small()
        try s.train(steps: 2)
        try s.apply(.setParam(componentID: "h.1.mlp.act", key: "fn", value: .choice("relu")))
        #expect(s.specChangedSinceRun)
        // The old frame isn't drawn on the new architecture.
        #expect(!s.scene(time: 0).primitives.contains { $0.shape == .heatmap })
        try s.train(steps: 2)
        let runs = s.compareRuns()
        #expect(runs.count == 2)
        #expect(runs[1].changes == ["Block 2 › MLP › Activation: Function gelu → relu"], "\(runs[1].changes)")
        #expect(runs[1].isCurrent && !runs[0].isCurrent)
    }

    @Test func pickExpandsAndInspects() throws {
        let s = try small()
        s.pick(componentID: "h.0.mlp", drillTarget: "h.0.mlp")
        #expect(s.view.expanded.contains("h.0.mlp"))
        #expect(s.outline().contains { $0.id == "h.0.mlp.act" })
        let i = try #require(s.inspector(for: "h.0.mlp"))
        #expect(i.fields.map(\.def.key) == ["mult"])
    }

    @Test func generateStreamsTokens() throws {
        let s = try small()
        try s.train(steps: 2)
        var n = 0
        let text = try s.generate(prompt: "the ", maxNewTokens: 5) { _ in n += 1; return true }
        #expect(n == 5)
        #expect(text.hasPrefix("the ") && text.count == 9)
    }
}
