import Foundation
@testable import TangibilityEngine

func randomValues(_ n: Int, seed: UInt64, scale: Float = 1) -> [Float] {
    var r = RNG(seed: seed)
    return (0..<n).map { _ in r.normal() * scale }
}

func param(_ shape: [Int], seed: UInt64, scale: Float = 1) -> Tensor {
    let t = Tensor(parameter: shape)
    t.set(randomValues(t.count, seed: seed, scale: scale))
    return t
}

struct GradCheckResult { var worst: Double; var checked: Int }

/// Compares reverse-mode gradients of sum(out * r) with central differences, for every
/// input element up to `maxPerInput`. Returns the worst scaled error.
func gradCheck(inputs: [Tensor], eps: Float = 2e-3, maxPerInput: Int = 60,
               build: (Tape, [Tensor]) -> Tensor) -> GradCheckResult {
    let tape = Tape(kernels: PortableKernels())
    tape.reset()
    for t in inputs { t.zeroGrad() }
    let out = build(tape, inputs)
    let r = randomValues(out.count, seed: 999)
    tape.backward(out, seed: r)
    let analytic = inputs.map { $0.gradValues() }
    tape.reset()

    func loss() -> Double {
        tape.gradEnabled = false
        defer { tape.gradEnabled = true; tape.reset() }
        let o = build(tape, inputs)
        var s = 0.0
        for i in 0..<o.count { s += Double(o.data[i]) * Double(r[i]) }
        return s
    }

    var worst = 0.0, checked = 0
    for (k, t) in inputs.enumerated() {
        let stride = max(1, t.count / maxPerInput)
        for i in Swift.stride(from: 0, to: t.count, by: stride) {
            let orig = t.data[i]
            t.data[i] = orig + eps; let hi = loss()
            t.data[i] = orig - eps; let lo = loss()
            t.data[i] = orig
            let num = (hi - lo) / Double(2 * eps)
            let ana = Double(analytic[k][i])
            worst = max(worst, abs(num - ana) / max(1, abs(num), abs(ana)))
            checked += 1
        }
    }
    return GradCheckResult(worst: worst, checked: checked)
}
