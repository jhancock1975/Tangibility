#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import TangibilityModel

struct LayerNormParams { var weight: Tensor; var bias: Tensor? }
struct LinearParams { var weight: Tensor; var bias: Tensor? }   // weight is [out, in] like torch

/// Receives intermediate tensors during a forward pass (taps for Frames).
protocol ForwardProbe: AnyObject {
    func tap(_ id: String, _ t: Tensor)
    func tapAttention(_ id: String, probs: Tensor, heads: Int, T: Int)
}

struct NamedParam {
    var name: String          // nanoGPT state_dict name
    var owner: String         // Component id that owns it
    var tensor: Tensor
    var decay: Bool           // 2D weights only, like nanoGPT
}

/// Port of nanoGPT's GPT driven by a ModelSpec tree.
final class GPT {
    struct Block {
        var id: String
        var post: Bool
        var residualAttn: Bool, residualMLP: Bool
        var ln1: LayerNormParams?, ln2: LayerNormParams?
        var nHead: Int
        var cAttn: LinearParams, cProjAttn: LinearParams
        var mult: Int
        var act: Activation
        var cFc: LinearParams, cProjMLP: LinearParams
    }

    let nEmbd: Int, blockSize: Int, vocab: Int
    let dropoutP: Float
    let bias: Bool, tied: Bool
    let wte: Tensor, wpe: Tensor
    let lmHead: Tensor            // same object as wte when tied
    var blocks: [Block] = []
    var lnF: LayerNormParams?
    private(set) var params: [NamedParam] = []

    var parameterCount: Int {
        var n = 0
        for p in params { n += p.tensor.count }
        return n
    }

    init(spec: ModelSpec, vocab: Int, seed: UInt64 = 1337) throws {
        let issues = TransformerTemplate().validate(spec)
        if let e = issues.first(where: { $0.severity == .error }) { throw e }
        let root = spec.root
        nEmbd = root.params["n_embd"]?.intValue ?? 128
        blockSize = root.params["block_size"]?.intValue ?? 64
        dropoutP = Float(root.params["dropout"]?.doubleValue ?? 0)
        bias = root.params["bias"]?.boolValue ?? true
        tied = root.params["tie_weights"]?.boolValue ?? true
        self.vocab = vocab
        let C = nEmbd
        var rng = RNG(seed: seed)
        func normal(_ shape: [Int], std: Float) -> Tensor {
            let t = Tensor(parameter: shape)
            var v = [Float](repeating: 0, count: t.count)
            for i in 0..<v.count { v[i] = rng.normal() * std }
            t.set(v); return t
        }
        func ones(_ n: Int) -> Tensor { let t = Tensor(parameter: [n]); t.set([Float](repeating: 1, count: n)); return t }

        wte = normal([vocab, C], std: 0.02)
        wpe = normal([blockSize, C], std: 0.02)
        lmHead = tied ? wte : normal([vocab, C], std: 0.02)
        params.append(NamedParam(name: "transformer.wte.weight", owner: "wte", tensor: wte, decay: true))
        params.append(NamedParam(name: "transformer.wpe.weight", owner: "wpe", tensor: wpe, decay: true))

        let bs = root.children.filter { $0.kind == TransformerTemplate.Kind.block }
        let nLayer = bs.count
        let projStd = 0.02 / (2 * Float(nLayer)).squareRoot()
        let hasBias = bias

        func linear(_ name: String, _ owner: String, out: Int, inn: Int, std: Float) -> LinearParams {
            let w = normal([out, inn], std: std)
            params.append(NamedParam(name: name + ".weight", owner: owner, tensor: w, decay: true))
            var b: Tensor? = nil
            if hasBias {
                b = Tensor(parameter: [out])
                params.append(NamedParam(name: name + ".bias", owner: owner, tensor: b!, decay: false))
            }
            return LinearParams(weight: w, bias: b)
        }
        func layerNormParams(_ name: String, _ owner: String, enabled: Bool) -> LayerNormParams? {
            guard enabled else { return nil }
            let w = ones(C)
            params.append(NamedParam(name: name + ".weight", owner: owner, tensor: w, decay: false))
            var b: Tensor? = nil
            if hasBias {
                b = Tensor(parameter: [C])
                params.append(NamedParam(name: name + ".bias", owner: owner, tensor: b!, decay: false))
            }
            return LayerNormParams(weight: w, bias: b)
        }

        for (i, b) in bs.enumerated() {
            let p = b.id, np = "transformer.h.\(i)"
            // Build from the block's own subtree; ids inside follow the block's id.
            let attn = b.children.first { $0.kind == TransformerTemplate.Kind.attention }
            let mlp = b.children.first { $0.kind == TransformerTemplate.Kind.mlp }
            let lns = b.children.filter { $0.kind == TransformerTemplate.Kind.layerNorm }
            let nHead = attn?.params["n_head"]?.intValue ?? 4
            let mult = mlp?.params["mult"]?.intValue ?? 4
            let act = Activation(rawValue: mlp?.children.first { $0.kind == TransformerTemplate.Kind.activation }?
                .params["fn"]?.choiceValue ?? "gelu") ?? .gelu
            let ln1 = layerNormParams("\(np).ln_1", "\(p).ln_1", enabled: lns.first?.params["enabled"]?.boolValue ?? true)
            let cAttn = linear("\(np).attn.c_attn", "\(p).attn.c_attn", out: 3 * C, inn: C, std: 0.02)
            let cProjA = linear("\(np).attn.c_proj", "\(p).attn.c_proj", out: C, inn: C, std: projStd)
            let ln2 = layerNormParams("\(np).ln_2", "\(p).ln_2", enabled: lns.last?.params["enabled"]?.boolValue ?? true)
            let cFc = linear("\(np).mlp.c_fc", "\(p).mlp.c_fc", out: mult * C, inn: C, std: 0.02)
            let cProjM = linear("\(np).mlp.c_proj", "\(p).mlp.c_proj", out: C, inn: mult * C, std: projStd)
            blocks.append(Block(id: p, post: b.params["norm"]?.choiceValue == "post",
                                residualAttn: b.params["residual_attn"]?.boolValue ?? true,
                                residualMLP: b.params["residual_mlp"]?.boolValue ?? true,
                                ln1: ln1, ln2: ln2, nHead: nHead, cAttn: cAttn, cProjAttn: cProjA,
                                mult: mult, act: act, cFc: cFc, cProjMLP: cProjM))
        }
        let lnfEnabled = root.children.first { $0.id == "ln_f" }?.params["enabled"]?.boolValue ?? true
        lnF = layerNormParams("transformer.ln_f", "ln_f", enabled: lnfEnabled)
        if !tied { params.append(NamedParam(name: "lm_head.weight", owner: "lm_head", tensor: lmHead, decay: true)) }
    }

    // MARK: named parameter access (state_dict names)

    /// Loads values by nanoGPT state_dict name. With tied weights "lm_head.weight" is accepted and ignored.
    func loadParameters(_ named: [String: [Float]]) throws {
        for p in params {
            guard let v = named[p.name] else { throw SpecIssue(.error, "Missing parameter \(p.name).") }
            guard v.count == p.tensor.count else {
                throw SpecIssue(.error, "Parameter \(p.name) has \(v.count) values, expected \(p.tensor.count).")
            }
            p.tensor.set(v)
        }
    }
    func parameterValues() -> [String: [Float]] { Dictionary(uniqueKeysWithValues: params.map { ($0.name, $0.tensor.values()) }) }
    func gradientValues() -> [String: [Float]] { Dictionary(uniqueKeysWithValues: params.map { ($0.name, $0.tensor.gradValues()) }) }
    func zeroGrad() { for p in params { p.tensor.zeroGrad() } }

    // MARK: forward

    /// Logits [B*T, vocab] (and optional mean cross-entropy loss).
    func forward(_ tape: Tape, ids: [Int], B: Int, T: Int, targets: [Int]? = nil,
                 training: Bool, rng: inout RNG, probe: ForwardProbe? = nil) -> (logits: Tensor, loss: Tensor?) {
        precondition(T <= blockSize && ids.count == B * T)
        let pos = (0..<(B * T)).map { $0 % T }
        let tok = tape.embedding(wte, ids: ids)
        let pe = tape.embedding(wpe, ids: pos)
        probe?.tap("wte", tok); probe?.tap("wpe", pe)
        var x = tape.dropout(tape.add(tok, pe), p: dropoutP, rng: &rng, training: training)

        for blk in blocks {
            x = forwardBlock(tape, blk, x, B: B, T: T, training: training, rng: &rng, probe: probe)
            probe?.tap(blk.id, x)
        }
        if let f = lnF { x = tape.layerNorm(x, weight: f.weight, bias: f.bias) }
        probe?.tap("ln_f", x)
        let logits = tape.matmul(x, lmHead, transB: true)
        probe?.tap("lm_head", logits)
        let loss = targets.map { tape.crossEntropy(logits, targets: $0) }
        return (logits, loss)
    }

    private func linearOp(_ tape: Tape, _ x: Tensor, _ l: LinearParams) -> Tensor {
        let y = tape.matmul(x, l.weight, transB: true)
        return l.bias.map { tape.add(y, $0) } ?? y
    }

    private func norm(_ tape: Tape, _ x: Tensor, _ ln: LayerNormParams?) -> Tensor {
        ln.map { tape.layerNorm(x, weight: $0.weight, bias: $0.bias) } ?? x
    }

    private func forwardBlock(_ tape: Tape, _ b: Block, _ x: Tensor, B: Int, T: Int, training: Bool,
                              rng: inout RNG, probe: ForwardProbe?) -> Tensor {
        var x = x
        // attention sub-layer
        let aIn = b.post ? x : norm(tape, x, b.ln1)
        if !b.post { probe?.tap("\(b.id).ln_1", aIn) }
        let a = attention(tape, b, aIn, B: B, T: T, training: training, rng: &rng, probe: probe)
        probe?.tap("\(b.id).attn", a)
        x = b.residualAttn ? tape.add(x, a) : a
        if b.post { x = norm(tape, x, b.ln1); probe?.tap("\(b.id).ln_1", x) }
        // MLP sub-layer
        let mIn = b.post ? x : norm(tape, x, b.ln2)
        if !b.post { probe?.tap("\(b.id).ln_2", mIn) }
        let m = mlp(tape, b, mIn, training: training, rng: &rng, probe: probe)
        probe?.tap("\(b.id).mlp", m)
        x = b.residualMLP ? tape.add(x, m) : m
        if b.post { x = norm(tape, x, b.ln2); probe?.tap("\(b.id).ln_2", x) }
        return x
    }

    private func attention(_ tape: Tape, _ b: Block, _ x: Tensor, B: Int, T: Int, training: Bool,
                           rng: inout RNG, probe: ForwardProbe?) -> Tensor {
        let H = b.nHead, hd = nEmbd / H
        let qkv = linearOp(tape, x, b.cAttn)
        probe?.tap("\(b.id).attn.c_attn", qkv)
        let q = tape.splitHeads(qkv, part: 0, B: B, T: T, H: H)
        let k = tape.splitHeads(qkv, part: 1, B: B, T: T, H: H)
        let v = tape.splitHeads(qkv, part: 2, B: B, T: T, H: H)
        let scores = tape.matmul(q, k, transB: true, alpha: 1 / Float(hd).squareRoot())
        let probs = tape.softmax(scores, causal: true)
        probe?.tapAttention("\(b.id).attn", probs: probs, heads: H, T: T)
        let att = tape.dropout(probs, p: dropoutP, rng: &rng, training: training)
        let y = tape.mergeHeads(tape.matmul(att, v), B: B, T: T, H: H)
        let o = linearOp(tape, y, b.cProjAttn)
        return tape.dropout(o, p: dropoutP, rng: &rng, training: training)
    }

    private func mlp(_ tape: Tape, _ b: Block, _ x: Tensor, training: Bool, rng: inout RNG,
                     probe: ForwardProbe?) -> Tensor {
        let h = linearOp(tape, x, b.cFc)
        probe?.tap("\(b.id).mlp.c_fc", h)
        let a = tape.activation(h, b.act)
        probe?.tap("\(b.id).mlp.act", a)
        return tape.dropout(linearOp(tape, a, b.cProjMLP), p: dropoutP, rng: &rng, training: training)
    }
}
