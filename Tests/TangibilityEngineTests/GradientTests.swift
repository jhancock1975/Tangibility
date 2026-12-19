import Foundation
import Testing
@testable import TangibilityEngine

private let tol = 3e-3

@Suite struct GradientTests {
    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func matmulAllTransposes(_ flags: (Bool, Bool)) {
        let (ta, tb) = flags
        // op(A) is 5x7, op(B) is 7x6, batch 3
        let a = param(ta ? [3, 7, 5] : [3, 5, 7], seed: 1), b = param(tb ? [3, 6, 7] : [3, 7, 6], seed: 2)
        let r = gradCheck(inputs: [a, b]) { t, x in t.matmul(x[0], x[1], transA: ta, transB: tb, alpha: 0.7) }
        #expect(r.worst < tol, "worst \(r.worst)")
    }

    @Test func matmul2D() {
        let a = param([9, 4], seed: 3), b = param([4, 5], seed: 4)
        #expect(gradCheck(inputs: [a, b]) { t, x in t.matmul(x[0], x[1]) }.worst < tol)
    }

    @Test func addSameShape() {
        let a = param([4, 6], seed: 5), b = param([4, 6], seed: 6)
        #expect(gradCheck(inputs: [a, b]) { t, x in t.add(x[0], x[1]) }.worst < tol)
    }

    @Test func addBroadcastBiasRowAndPositions() {
        let a = param([6, 5], seed: 7), bias = param([5], seed: 8), pos = param([3, 5], seed: 9)
        #expect(gradCheck(inputs: [a, bias]) { t, x in t.add(x[0], x[1]) }.worst < tol)
        #expect(gradCheck(inputs: [a, pos]) { t, x in t.add(x[0], x[1]) }.worst < tol)
    }

    @Test func mul() {
        let a = param([4, 6], seed: 10), b = param([4, 6], seed: 11)
        #expect(gradCheck(inputs: [a, b]) { t, x in t.mul(x[0], x[1]) }.worst < tol)
    }

    @Test(arguments: [Activation.gelu, .relu, .silu])
    func activations(_ fn: Activation) {
        // Keep ReLU inputs away from the kink.
        let x = param([5, 7], seed: 12)
        for i in 0..<x.count where abs(x.data[i]) < 0.05 { x.data[i] = 0.3 }
        #expect(gradCheck(inputs: [x]) { t, v in t.activation(v[0], fn) }.worst < tol)
    }

    @Test func geluMatchesErfDefinition() {
        let tape = Tape(kernels: PortableKernels())
        let x = tape.constant([3], [-1, 0, 2])
        let y = tape.activation(x, .gelu).values()
        // Reference values of x * Phi(x) with the exact normal CDF.
        #expect(abs(y[0] - (-0.15865525)) < 1e-6)
        #expect(y[1] == 0)
        #expect(abs(y[2] - 1.9544997) < 1e-5)
    }

    @Test func dropout() {
        let x = param([6, 8], seed: 13)
        let r = gradCheck(inputs: [x]) { t, v in
            var rng = RNG(seed: 5)
            return t.dropout(v[0], p: 0.3, rng: &rng, training: true)
        }
        #expect(r.worst < tol)
        // Identity when not training.
        let tape = Tape(kernels: PortableKernels())
        var rng = RNG(seed: 1)
        #expect(tape.dropout(x, p: 0.5, rng: &rng, training: false) === x)
    }

    @Test func embedding() {
        let table = param([7, 5], seed: 14)
        #expect(gradCheck(inputs: [table]) { t, v in t.embedding(v[0], ids: [3, 1, 3, 6, 0, 1]) }.worst < tol)
    }

    @Test(arguments: [true, false])
    func layerNorm(_ withBias: Bool) {
        let x = param([5, 12], seed: 15), w = param([12], seed: 16), b = param([12], seed: 17)
        let inputs = withBias ? [x, w, b] : [x, w]
        let r = gradCheck(inputs: inputs) { t, v in t.layerNorm(v[0], weight: v[1], bias: withBias ? v[2] : nil) }
        #expect(r.worst < 5e-3, "worst \(r.worst)")
    }

    @Test func layerNormNormalises() {
        let tape = Tape(kernels: PortableKernels())
        let w = Tensor(parameter: [4]); w.set([1, 1, 1, 1])
        let y = tape.layerNorm(tape.constant([1, 4], [1, 2, 3, 4]), weight: w, bias: nil).values()
        #expect(abs(y.reduce(0, +)) < 1e-5)
        #expect(abs(y.map { $0 * $0 }.reduce(0, +) / 4 - 1) < 1e-3)
    }

    @Test(arguments: [false, true])
    func softmax(_ causal: Bool) {
        let x = param([2, 6, 6], seed: 18)
        #expect(gradCheck(inputs: [x]) { t, v in t.softmax(v[0], causal: causal) }.worst < tol)
    }

    @Test func causalMaskHidesTheFuture() {
        let tape = Tape(kernels: PortableKernels())
        let p = tape.softmax(tape.constant([1, 4, 4], randomValues(16, seed: 3)), causal: true).values()
        for r in 0..<4 {
            var s: Float = 0
            for c in 0..<4 { if c > r { #expect(p[r * 4 + c] == 0) }; s += p[r * 4 + c] }
            #expect(abs(s - 1) < 1e-5)
        }
    }

    @Test func splitAndMergeHeads() {
        let B = 2, T = 3, H = 2, C = 8
        let qkv = param([B * T, 3 * C], seed: 19)
        for part in 0..<3 {
            #expect(gradCheck(inputs: [qkv]) { t, v in t.splitHeads(v[0], part: part, B: B, T: T, H: H) }.worst < tol)
        }
        let h = param([B * H, T, C / H], seed: 20)
        #expect(gradCheck(inputs: [h]) { t, v in t.mergeHeads(v[0], B: B, T: T, H: H) }.worst < tol)
        // merge(split(v)) restores the value slice.
        let tape = Tape(kernels: PortableKernels())
        let back = tape.mergeHeads(tape.splitHeads(qkv, part: 2, B: B, T: T, H: H), B: B, T: T, H: H).values()
        for r in 0..<(B * T) { for c in 0..<C { #expect(back[r * C + c] == qkv.data[r * 3 * C + 2 * C + c]) } }
    }

    @Test func crossEntropy() {
        let logits = param([6, 9], seed: 21)
        let targets = [0, 8, 3, 3, 5, 1]
        let tape = Tape(kernels: PortableKernels())
        // value vs direct formula
        let loss = tape.crossEntropy(logits, targets: targets).scalar
        var ref = 0.0
        for r in 0..<6 {
            let row = (0..<9).map { Double(logits.data[r * 9 + $0]) }
            let lse = log(row.map { exp($0) }.reduce(0, +))
            ref += lse - row[targets[r]]
        }
        #expect(abs(Double(loss) - ref / 6) < 1e-5)
        #expect(gradCheck(inputs: [logits]) { t, v in t.crossEntropy(v[0], targets: targets) }.worst < tol)
    }

    @Test func attentionBlockEndToEnd() {
        // q,k,v from one packed projection through scaled causal attention.
        let B = 2, T = 5, H = 2, C = 8
        let qkv = param([B * T, 3 * C], seed: 22)
        let r = gradCheck(inputs: [qkv], maxPerInput: 80) { t, v in
            let q = t.splitHeads(v[0], part: 0, B: B, T: T, H: H)
            let k = t.splitHeads(v[0], part: 1, B: B, T: T, H: H)
            let val = t.splitHeads(v[0], part: 2, B: B, T: T, H: H)
            let p = t.softmax(t.matmul(q, k, transB: true, alpha: 0.5), causal: true)
            return t.mergeHeads(t.matmul(p, val), B: B, T: T, H: H)
        }
        #expect(r.worst < tol, "worst \(r.worst)")
    }
}
