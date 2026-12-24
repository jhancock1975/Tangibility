import Foundation
import Testing
import TangibilityModel
import TangibilityEngine

private func shakespeare() throws -> String {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data/tinyshakespeare.txt")
    return try String(contentsOf: url, encoding: .utf8)
}

@Suite struct LearningTests {
    /// Release builds run the default spec for a few hundred steps; debug builds a small model briefly.
    @Test func lossFallsOnTinyShakespeare() throws {
        let text = try shakespeare()
        let tpl = TransformerTemplate()
        var spec = tpl.makeDefault()
        var steps = 300
        var cfg = TrainConfig()
        cfg.evalInterval = 0
        cfg.warmupSteps = 20
        #if DEBUG
        steps = 40
        spec = try tpl.apply(.setRepeat(kind: "block", count: 1), to: spec)
        spec = try tpl.apply(.setParam(componentID: "model", key: "n_embd", value: .int(32)), to: spec)
        spec = try tpl.apply(.setParam(componentID: "h.0.attn", key: "n_head", value: .int(2)), to: spec)
        spec = try tpl.apply(.setParam(componentID: "model", key: "block_size", value: .int(16)), to: spec)
        cfg.batchSize = 8
        cfg.learningRate = 3e-3
        #endif
        let s = try TrainingSession(spec: spec, corpus: text, config: cfg)
        let start = log(Float(s.tokenizer.vocab.count))
        var first: Float = 0, last: Float = 0
        for i in 0..<steps {
            let l = s.trainStep()
            if i == 0 { first = l }
            last = l
        }
        let val = s.evaluate()
        print("learning test: first \(first) last \(last) val \(val) (ln V = \(start))")
        #expect(abs(first - start) < 0.3)
        #if DEBUG
        #expect(val < start - 0.3)
        #else
        #expect(val < 2.6, "val loss \(val)")
        #endif
        #expect(s.record.trainLoss.count == steps)

        // frames are populated with real numbers
        let f = s.captureFrame()
        #expect(f.activations["lm_head"]?.cols == min(64, s.tokenizer.vocab.count))
        #expect(f.activations["h.0.mlp.act"] != nil)
        #expect(f.attention["h.0.attn"]?.first?.rows == f.tokens.count)
        #expect(f.gradNorms["wte"] ?? 0 > 0)
        #expect(f.predictions.count == f.tokens.count)
        var seen = 0
        let text2 = s.generate(prompt: "ROMEO:", maxNewTokens: 5) { fr in
            seen += 1
            #expect(fr.phase == .inference && fr.newTokenIndex == fr.tokens.count - 1)
            return true
        }
        #expect(seen == 5 && text2.hasPrefix("ROMEO:") && text2.count == 11)
    }

    /// Two checks of the same weights must agree, whatever was written in between, or runs can't be compared.
    @Test func validationUsesTheSameTextEveryTime() throws {
        let tpl = TransformerTemplate()
        var spec = try tpl.apply(.setRepeat(kind: "block", count: 1), to: tpl.makeDefault())
        spec = try tpl.apply(.setParam(componentID: "model", key: "n_embd", value: .int(32)), to: spec)
        spec = try tpl.apply(.setParam(componentID: "model", key: "block_size", value: .int(16)), to: spec)
        var cfg = TrainConfig()
        cfg.evalInterval = 0; cfg.batchSize = 4; cfg.evalBatches = 2
        func write(_ s: TrainingSession) -> String { s.generate(prompt: "ROMEO:", maxNewTokens: 8) { _ in true } }

        let text = try shakespeare()
        let a = try TrainingSession(spec: spec, corpus: text, config: cfg), first = a.evaluate()
        #expect(a.evaluate() == first)
        let written = write(a)
        #expect(a.evaluate() == first)

        // And checking doesn't change what it writes.
        let b = try TrainingSession(spec: spec, corpus: text, config: cfg)
        #expect(write(b) == written)
    }
}
