import Foundation
import Testing
import TangibilityModel
@testable import TangibilityEngine

/// Loads PyTorch (nanoGPT-style) weights and checks logits, loss and every parameter gradient.
struct Fixture: Decodable {
    struct BlockCfg: Decodable {
        var norm: String; var residual_attn: Bool; var residual_mlp: Bool
        var ln_1: Bool; var ln_2: Bool; var n_head: Int; var mult: Int; var act: String
    }
    struct Config: Decodable {
        var n_embd: Int; var block_size: Int; var bias: Bool; var tie: Bool; var ln_f: Bool
        var blocks: [BlockCfg]
    }
    var name: String
    var config: Config
    var vocab: Int, B: Int, T: Int
    var ids: [Int], targets: [Int]
    var params: [String: [Float]]
    var logits: [Float]
    var loss: Float
    var grads: [String: [Float]]

    static let names = ["base", "post_relu", "residual_off", "nobias_untied_silu", "mixed"]
    static func load(_ name: String) throws -> Fixture {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: dir.appendingPathComponent("\(name).json")))
    }

    func spec() throws -> ModelSpec {
        let tpl = TransformerTemplate()
        var s = tpl.makeDefault()
        s = try tpl.apply(.setRepeat(kind: "block", count: config.blocks.count), to: s)
        func set(_ id: String, _ k: String, _ v: ParamValue) throws { s = try tpl.apply(.setParam(componentID: id, key: k, value: v), to: s) }
        try set("model", "n_embd", .int(config.n_embd)); try set("model", "block_size", .int(config.block_size))
        try set("model", "bias", .bool(config.bias)); try set("model", "tie_weights", .bool(config.tie))
        try set("ln_f", "enabled", .bool(config.ln_f))
        for (i, b) in config.blocks.enumerated() {
            let p = "h.\(i)"
            try set(p, "norm", .choice(b.norm)); try set(p, "residual_attn", .bool(b.residual_attn))
            try set(p, "residual_mlp", .bool(b.residual_mlp))
            try set("\(p).ln_1", "enabled", .bool(b.ln_1)); try set("\(p).ln_2", "enabled", .bool(b.ln_2))
            try set("\(p).attn", "n_head", .int(b.n_head)); try set("\(p).mlp", "mult", .int(b.mult))
            try set("\(p).mlp.act", "fn", .choice(b.act))
        }
        return s
    }
}

@Suite struct ParityTests {
    /// |a-b| <= rtol*|b| + atol*max|b|
    func close(_ a: [Float], _ b: [Float], rtol: Float = 1e-4, atol: Float = 1e-5) -> (ok: Bool, worst: Float) {
        guard a.count == b.count else { return (false, .infinity) }
        let scale = b.reduce(0) { max($0, abs($1)) }
        var worst: Float = 0
        for i in 0..<a.count { worst = max(worst, abs(a[i] - b[i]) / (rtol * abs(b[i]) + atol * scale)) }
        return (worst <= 1, worst)
    }

    @Test(arguments: Fixture.names)
    func forwardAndBackwardMatchPyTorch(_ name: String) throws {
        let f = try Fixture.load(name)
        let model = try GPT(spec: f.spec(), vocab: f.vocab, seed: 1)
        try model.loadParameters(f.params)
        #expect(model.parameterCount == f.params.values.reduce(0) { $0 + $1.count })

        let tape = Tape(kernels: PortableKernels())
        var rng = RNG(seed: 0)
        let (logits, loss) = model.forward(tape, ids: f.ids, B: f.B, T: f.T, targets: f.targets, training: true, rng: &rng)
        let lg = close(logits.values(), f.logits)
        #expect(lg.ok, "\(name) logits worst \(lg.worst)")
        #expect(abs(loss!.scalar - f.loss) <= 1e-4 * f.loss, "\(name) loss \(loss!.scalar) vs \(f.loss)")

        model.zeroGrad()
        tape.backward(loss!)
        let got = model.gradientValues()
        #expect(Set(got.keys) == Set(f.grads.keys))
        for (pname, want) in f.grads {
            let r = close(got[pname] ?? [], want)
            #expect(r.ok, "\(name) \(pname) grad worst \(r.worst)")
        }
    }

    @Test func parameterNamesFollowNanoGPT() throws {
        let m = try GPT(spec: TransformerTemplate().makeDefault(), vocab: 30)
        let names = Set(m.parameterValues().keys)
        #expect(names.contains("transformer.h.3.mlp.c_proj.bias"))
        #expect(names.contains("transformer.ln_f.weight"))
        #expect(!names.contains("lm_head.weight"))   // tied
        // nanoGPT parameter count with n_embd 128, 4 layers, block 64, vocab 30, bias, tied
        let C = 128, L = 4
        let perBlock = 2 * (2 * C) + (C * 3 * C + 3 * C) + (C * C + C) + (C * 4 * C + 4 * C) + (4 * C * C + C)
        #expect(m.parameterCount == 30 * C + 64 * C + L * perBlock + 2 * C)
    }
}
