import TangibilityModel

/// Frames with the right shapes but INVENTED numbers. For fixtures, tests and
/// renderer development only; never shown to users as model behavior.
public enum SyntheticFrame {
    struct RNG {
        var s: UInt64
        mutating func next() -> Float {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Float((s >> 40) & 0xFFFFFF) / Float(0x1000000)
        }
    }

    public static func make(spec: ModelSpec, text: String = "To be, or not to be, that is the", phase: Frame.Phase = .training) -> Frame {
        var rng = RNG(s: 42)
        let tokens = text.map { String($0) }
        let T = tokens.count
        let nEmbd = spec.root.params["n_embd"]?.intValue ?? 128
        let width = min(nEmbd, 64)
        func mat(_ rows: Int, _ cols: Int, scale: Float = 1) -> Matrix {
            var d = [Float](); d.reserveCapacity(rows * cols)
            for r in 0..<rows { for c in 0..<cols {
                let wave = (r % 5 == 0 ? 0.6 : 0.0) * (c % 7 < 3 ? 1 : -1)
                d.append((rng.next() * 2 - 1 + Float(wave)) * scale)
            } }
            return Matrix(rows: rows, cols: cols, data: d)
        }
        var acts: [String: Matrix] = ["wte": mat(T, width), "wpe": mat(T, width), "ln_f": mat(T, width), "lm_head": mat(T, 32)]
        var att: [String: [Matrix]] = [:]
        spec.root.walk { c, _ in
            switch c.kind {
            case "block": acts[c.id] = mat(T, width)
            case "layernorm": acts[c.id] = mat(T, width)
            case "attention":
                acts[c.id] = mat(T, width)
                let nh = c.params["n_head"]?.intValue ?? 4
                att[c.id] = (0..<nh).map { _ in
                    var d = [Float](repeating: 0, count: T * T)
                    for r in 0..<T {
                        var sum: Float = 0
                        for k in 0...r { let v = rng.next() * rng.next(); d[r * T + k] = v; sum += v }
                        for k in 0...r { d[r * T + k] /= sum }
                    }
                    return Matrix(rows: T, cols: T, data: d)
                }
            case "mlp": acts[c.id] = mat(T, width)
            case "linear":
                let hidden = c.id.hasSuffix("c_fc") ? 64 : (c.id.hasSuffix("c_attn") ? 64 : width)
                acts[c.id] = mat(T, hidden)
            case "activation": acts[c.id] = mat(T, 64, scale: 0.8)
            default: break
            }
        }
        let alphabet = Array("etaoinshrdlu ,")
        var preds: [[TokenGuess]] = []
        for _ in 0..<T {
            var ps = (0..<5).map { _ in rng.next() + 0.05 }
            ps.sort(by: >)
            let total = ps.reduce(0, +) * 1.2
            preds.append(ps.enumerated().map { TokenGuess(token: String(alphabet[($0.offset * 3 + Int(rng.next() * 3)) % alphabet.count]), probability: $0.element / total) })
        }
        var f = Frame(phase: phase, step: 0, tokens: tokens, newTokenIndex: phase == .inference ? T - 1 : nil,
                     activations: acts, attention: att, predictions: preds)
        let vocab = "\n !$&',-.3:;?ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".map { String($0) }
        let raw = vocab.map { _ in rng.next() * 8 - 4 }
        let w = raw.map { v -> Float in let q = 1 + v / 16; let q2 = q * q, q4 = q2 * q2, q8 = q4 * q4; return q8 * q8 }   // near enough to e^v
        let sum = w.reduce(0, +)
        f.nextScores = vocab.indices.map { TokenScore(token: vocab[$0], logit: raw[$0], probability: w[$0] / sum) }
        f.embeddingTable = mat(vocab.count, width)
        return f
    }
}
