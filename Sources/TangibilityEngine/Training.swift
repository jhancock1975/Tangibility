#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import TangibilityModel

public struct TrainConfig: Sendable {
    public var batchSize = 16
    public var learningRate: Float = 1e-3
    public var minLearningRate: Float = 1e-4
    public var warmupSteps = 100
    public var decaySteps = 5000
    public var weightDecay: Float = 0.1
    public var beta1: Float = 0.9
    public var beta2: Float = 0.99
    public var gradClip: Float = 1.0
    public var evalInterval = 100
    public var evalBatches = 8
    public var seed: UInt64 = 1337
    public init() {}
}

/// Collects a Frame's activations and attention while a forward pass runs.
final class FrameProbe: ForwardProbe {
    var activations: [String: Matrix] = [:]
    var attention: [String: [Matrix]] = [:]
    var logits: Matrix?          // full-width logits for the first sequence
    static let maxWidth = 64

    func tap(_ id: String, _ t: Tensor) {
        activations[id] = Self.downsample(t)
        if id == "lm_head" { logits = Matrix(rows: t.rows, cols: t.cols, data: t.values()) }
    }

    func tapAttention(_ id: String, probs: Tensor, heads: Int, T: Int) {
        // First sequence of the batch only.
        attention[id] = (0..<heads).map { h in
            Matrix(rows: T, cols: T, data: Array(UnsafeBufferPointer(start: probs.data + h * T * T, count: T * T)))
        }
    }

    /// First sequence only, columns averaged in groups down to at most 64.
    static func downsample(_ t: Tensor) -> Matrix {
        let w = t.cols
        let rows = t.rows
        guard w > maxWidth else { return Matrix(rows: rows, cols: w, data: t.values()) }
        let T = rows   // callers capture B = 1
        var out = [Float](repeating: 0, count: T * maxWidth)
        for r in 0..<T {
            for g in 0..<maxWidth {
                let lo = g * w / maxWidth, hi = (g + 1) * w / maxWidth
                var s: Float = 0
                for j in lo..<hi { s += t.data[r * w + j] }
                out[r * maxWidth + g] = s / Float(hi - lo)
            }
        }
        return Matrix(rows: T, cols: maxWidth, data: out)
    }
}

public final class TrainingSession {
    public let parameterCount: Int
    public private(set) var step = 0
    public var record: RunRecord
    public let config: TrainConfig
    public let tokenizer: CharTokenizer

    let model: GPT
    private let tape: Tape
    private let train: [Int], val: [Int]
    private var rng: RNG
    /// Sampling stays random across generate() calls (the web asks for one token per call).
    private var sampleRNG: RNG
    private var evalSeed: UInt64
    private var adamM: [UnsafeMutablePointer<Float>] = [], adamV: [UnsafeMutablePointer<Float>] = []
    private var lastLoss: Float?, lastValLoss: Float?, lastLR: Float?, lastTPS: Float?
    private var lastGradNorms: [String: Float] = [:]
    private let probeIds: [Int]

    public init(spec: ModelSpec, corpus: String, config: TrainConfig = .init(),
                kernels: any Kernels = PortableKernels()) throws {
        let tok = CharTokenizer(corpus: corpus)
        let ids = tok.encode(corpus)
        let model = try GPT(spec: spec, vocab: tok.vocab.count, seed: config.seed)
        let cut = ids.count * 9 / 10
        train = Array(ids[..<cut]); val = Array(ids[cut...])
        guard train.count > model.blockSize + 1, val.count > model.blockSize + 1 else {
            throw SpecIssue(.error, "The training text is too short for a context length of \(model.blockSize).")
        }
        self.model = model; self.config = config; tokenizer = tok
        tape = Tape(kernels: kernels)
        rng = RNG(seed: config.seed ^ 0xA5A5)
        sampleRNG = RNG(seed: config.seed &* 0x9E37 ^ 0x5A17)
        evalSeed = config.seed ^ 0x5EED
        probeIds = Array(val[..<model.blockSize])
        parameterCount = model.parameterCount
        record = RunRecord(id: "run-\(config.seed)", label: "Run", spec: spec, parameterCount: model.parameterCount)
        for p in model.params {
            let m = UnsafeMutablePointer<Float>.allocate(capacity: p.tensor.count); m.initialize(repeating: 0, count: p.tensor.count)
            let v = UnsafeMutablePointer<Float>.allocate(capacity: p.tensor.count); v.initialize(repeating: 0, count: p.tensor.count)
            adamM.append(m); adamV.append(v)
        }
    }

    deinit { for p in adamM { p.deallocate() }; for p in adamV { p.deallocate() } }

    // MARK: training

    func learningRate(at it: Int) -> Float {
        let c = config
        if it < c.warmupSteps { return c.learningRate * Float(it + 1) / Float(c.warmupSteps + 1) }
        if it > c.decaySteps || c.decaySteps <= c.warmupSteps { return c.minLearningRate }
        let ratio = Float(it - c.warmupSteps) / Float(c.decaySteps - c.warmupSteps)
        let coeff = 0.5 * (1 + fcos(Float.pi * ratio))
        return c.minLearningRate + coeff * (c.learningRate - c.minLearningRate)
    }

    private func batch(from data: [Int], B: Int, T: Int, rng: inout RNG) -> (x: [Int], y: [Int]) {
        var x = [Int](repeating: 0, count: B * T), y = x
        for b in 0..<B {
            let o = rng.below(data.count - T - 1)
            for t in 0..<T { x[b * T + t] = data[o + t]; y[b * T + t] = data[o + t + 1] }
        }
        return (x, y)
    }

    /// One AdamW step. Returns the training loss. Every `evalInterval` steps it also
    /// runs `evaluate()`.
    @discardableResult
    public func trainStep() -> Float {
        let t0 = ContinuousClock.now
        let B = config.batchSize, T = model.blockSize
        tape.reset(); tape.gradEnabled = true
        model.zeroGrad()
        let (x, y) = batch(from: train, B: B, T: T, rng: &rng)
        let (_, lossT) = model.forward(tape, ids: x, B: B, T: T, targets: y, training: true, rng: &rng)
        let loss = lossT!.scalar
        tape.backward(lossT!)
        tape.reset()

        // gradient norms per owning component, then global clip
        var owners: [String: Double] = [:]
        var total: Double = 0
        for p in model.params {
            var s: Double = 0
            let g = p.tensor.grad!
            for i in 0..<p.tensor.count { let v = Double(g[i]); s += v * v }
            owners[p.owner, default: 0] += s; total += s
        }
        lastGradNorms = owners.mapValues { Float($0.squareRoot()) }
        if model.tied, let w = lastGradNorms["wte"] { lastGradNorms["lm_head"] = w }
        let norm = Float(total.squareRoot())
        let clipScale: Float = (config.gradClip > 0 && norm > config.gradClip) ? config.gradClip / (norm + 1e-6) : 1

        let lr = learningRate(at: step)
        let t = Float(step + 1)
        let bc1 = 1 - fpow(config.beta1, t), bc2 = 1 - fpow(config.beta2, t)
        let b1 = config.beta1, b2 = config.beta2
        for (idx, p) in model.params.enumerated() {
            let w = p.tensor.data, g = p.tensor.grad!, m = adamM[idx], v = adamV[idx]
            let wd = p.decay ? config.weightDecay : 0
            for i in 0..<p.tensor.count {
                let gi = g[i] * clipScale
                m[i] = b1 * m[i] + (1 - b1) * gi
                v[i] = b2 * v[i] + (1 - b2) * gi * gi
                let mhat = m[i] / bc1, vhat = v[i] / bc2
                w[i] -= lr * wd * w[i]
                w[i] -= lr * mhat / (vhat.squareRoot() + 1e-8)
            }
        }
        step += 1
        lastLoss = loss; lastLR = lr
        record.trainLoss.append(LossPoint(step: step, loss: loss))
        let d = t0.duration(to: .now)
        let secs = Double(d.components.seconds) + Double(d.components.attoseconds) * 1e-18
        if secs > 0 { lastTPS = Float(Double(B * T) / secs) }
        if config.evalInterval > 0 && step % config.evalInterval == 0 { _ = evaluate() }
        return loss
    }

    /// Mean validation loss over `evalBatches` fixed batches (same batches every call).
    @discardableResult
    public func evaluate() -> Float {
        let B = config.batchSize, T = model.blockSize
        var r = RNG(seed: evalSeed)
        var dummy = RNG(seed: 0)
        tape.gradEnabled = false
        defer { tape.gradEnabled = true }
        var total: Float = 0
        let n = max(config.evalBatches, 1)
        for _ in 0..<n {
            tape.reset()
            let (x, y) = batch(from: val, B: B, T: T, rng: &sampleRNG)
            let (_, l) = model.forward(tape, ids: x, B: B, T: T, targets: y, training: false, rng: &dummy)
            total += l!.scalar
        }
        tape.reset()
        let mean = total / Float(n)
        lastValLoss = mean
        record.valLoss.append(LossPoint(step: step, loss: mean))
        return mean
    }

    // MARK: frames

    private func predictions(_ logits: Matrix, temperature: Float = 1) -> [[TokenGuess]] {
        (0..<logits.rows).map { r in
            let row = logits.data[(r * logits.cols)..<((r + 1) * logits.cols)]
            let mx = row.max() ?? 0
            var sum: Float = 0
            let e = row.map { v -> Float in let x = fexp(v - mx); sum += x; return x }
            let top = e.enumerated().sorted { $0.element > $1.element }.prefix(5)
            return top.map { TokenGuess(token: tokenizer.display($0.offset), probability: $0.element / sum) }
        }
    }

    private func runProbe(ids: [Int]) -> FrameProbe {
        let probe = FrameProbe()
        tape.reset(); tape.gradEnabled = false
        var dummy = RNG(seed: 0)
        _ = model.forward(tape, ids: ids, B: 1, T: ids.count, training: false, rng: &dummy, probe: probe)
        tape.reset(); tape.gradEnabled = true
        return probe
    }

    /// Forward pass on the fixed probe sequence (first block_size characters of the validation split).
    public func captureFrame() -> Frame {
        let probe = runProbe(ids: probeIds)
        var f = Frame(phase: .training, step: step, loss: lastLoss, valLoss: lastValLoss,
                     learningRate: lastLR, tokensPerSecond: lastTPS,
                     tokens: probeIds.map { tokenizer.display($0) },
                     activations: probe.activations, attention: probe.attention,
                     predictions: probe.logits.map { predictions($0) } ?? [],
                     gradNorms: lastGradNorms)
        f.nextScores = probe.logits.map { nextScores($0) }
        f.embeddingTable = embeddingTable()
        return f
    }

    /// Samples text one character at a time, emitting an inference Frame per new token.
    /// Each Frame's activations cover the context the token was predicted from (at most
    /// block_size tokens); `tokens` is that context plus the new token, whose index is
    /// `newTokenIndex`. Return false from `onToken` to stop. Returns prompt + generated text.
    /// `temperature` is read again for every token, so it can change while writing.
    @discardableResult
    public func generate(prompt: String, maxNewTokens: Int, temperature: @autoclosure () -> Float = 0.8, topK: Int? = 20,
                         onToken: (Frame) -> Bool) -> String {
        var ids = tokenizer.encode(prompt)
        if ids.isEmpty { ids = [tokenizer.encode("\n").first ?? 0] }
        let table = embeddingTable()     // fixed while generating
        for _ in 0..<maxNewTokens {
            let ctx = Array(ids.suffix(model.blockSize)), temperature = temperature()
            let probe = runProbe(ids: ctx)
            let lg = probe.logits!
            let V = lg.cols
            var row = Array(lg.data[((ctx.count - 1) * V)..<(ctx.count * V)])
            let next = Self.sample(&row, temperature: temperature, topK: topK, rng: &sampleRNG)
            ids.append(next)
            var frame = Frame(phase: .inference, step: step, loss: nil, valLoss: lastValLoss,
                              tokens: (ctx + [next]).map { tokenizer.display($0) }, newTokenIndex: ctx.count,
                              activations: probe.activations, attention: probe.attention,
                              predictions: predictions(lg))
            frame.nextScores = nextScores(lg, temperature: temperature, topK: topK)
            frame.embeddingTable = table
            if !onToken(frame) { break }
        }
        let text = tokenizer.decode(ids)
        record.samples.append(text)
        return text
    }

    /// Unnormalised softmax of the logits after temperature and top-k (both applied in place).
    static func weights(_ logits: inout [Float], temperature: Float, topK: Int?) -> [Float] {
        for i in logits.indices { logits[i] /= temperature }
        if let k = topK, k < logits.count {
            let kth = logits.sorted(by: >)[k - 1]
            for i in logits.indices where logits[i] < kth { logits[i] = -Float.infinity }
        }
        let mx = logits.max()!
        return logits.map { fexp($0 - mx) }
    }

    func embeddingTable() -> Matrix? {
        model.params.first { $0.owner == "wte" }.map { FrameProbe.downsample($0.tensor) }
    }

    /// The last row of `logits` as a score and a chance per character.
    func nextScores(_ logits: Matrix, temperature: Float = 1, topK: Int? = nil) -> [TokenScore] {
        let raw = Array(logits.data[((logits.rows - 1) * logits.cols)...])
        return zip(raw.indices, Self.chances(raw, temperature: temperature, topK: topK)).map {
            TokenScore(token: tokenizer.display($0), logit: raw[$0], probability: $1)
        }
    }

    /// The same scores with the chances `generate` would draw from at this temperature.
    public static func rescored(_ s: [TokenScore], temperature: Float, topK: Int? = 20) -> [TokenScore] {
        guard !s.isEmpty else { return s }
        return zip(s, chances(s.map(\.logit), temperature: temperature, topK: topK)).map {
            TokenScore(token: $0.token, logit: $0.logit, probability: $1)
        }
    }

    private static func chances(_ raw: [Float], temperature: Float, topK: Int?) -> [Float] {
        let p: [Float]
        if temperature <= 0 {
            let best = raw.indices.max { raw[$0] < raw[$1] }
            p = raw.indices.map { $0 == best ? 1 : 0 }
        } else { var l = raw; p = weights(&l, temperature: temperature, topK: topK) }
        let sum = p.reduce(0, +)
        return p.map { $0 / sum }
    }

    static func sample(_ logits: inout [Float], temperature: Float, topK: Int?, rng: inout RNG) -> Int {
        if temperature <= 0 { return logits.enumerated().max { $0.element < $1.element }!.offset }
        var p = weights(&logits, temperature: temperature, topK: topK)
        let sum = p.reduce(0, +)
        let u = rng.uniform() * sum
        var acc: Float = 0
        for i in p.indices { acc += p[i]; if u < acc { return i } }
        p.removeAll()
        return logits.count - 1
    }
}
