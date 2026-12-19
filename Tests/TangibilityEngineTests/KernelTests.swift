import Testing
@testable import TangibilityEngine

@Suite struct KernelTests {
    func naive(_ ta: Bool, _ tb: Bool, _ m: Int, _ n: Int, _ k: Int, _ alpha: Float,
               _ a: [Float], _ lda: Int, _ b: [Float], _ ldb: Int, _ beta: Float, _ c: [Float], _ ldc: Int) -> [Float] {
        var out = c
        for i in 0..<m { for j in 0..<n {
            var s = 0.0
            for p in 0..<k {
                let av = ta ? a[p * lda + i] : a[i * lda + p]
                let bv = tb ? b[j * ldb + p] : b[p * ldb + j]
                s += Double(av) * Double(bv)
            }
            out[i * ldc + j] = alpha * Float(s) + beta * c[i * ldc + j]
        } }
        return out
    }

    @Test(arguments: [(1, 1, 1), (3, 5, 7), (4, 8, 16), (13, 9, 33), (64, 64, 32), (70, 130, 300), (17, 515, 260)])
    func sgemmMatchesNaive(_ dims: (Int, Int, Int)) {
        let (m, n, k) = dims
        let kern = PortableKernels()
        for (ta, tb) in [(false, false), (true, false), (false, true), (true, true)] {
            for (alpha, beta) in [(Float(1), Float(0)), (0.5, 1), (2, -0.5)] {
                let lda = (ta ? m : k) + 1, ldb = (tb ? k : n) + 2, ldc = n + 3     // padded strides
                let a = randomValues((ta ? k : m) * lda, seed: 1), b = randomValues((tb ? n : k) * ldb, seed: 2)
                var c = randomValues(m * ldc, seed: 3)
                let want = naive(ta, tb, m, n, k, alpha, a, lda, b, ldb, beta, c, ldc)
                a.withUnsafeBufferPointer { ap in b.withUnsafeBufferPointer { bp in c.withUnsafeMutableBufferPointer { cp in
                    kern.sgemm(transA: ta, transB: tb, m: m, n: n, k: k, alpha: alpha, a: ap.baseAddress!, lda: lda,
                               b: bp.baseAddress!, ldb: ldb, beta: beta, c: cp.baseAddress!, ldc: ldc)
                } } }
                var worst: Float = 0
                for i in 0..<m { for j in 0..<n {
                    worst = max(worst, abs(c[i * ldc + j] - want[i * ldc + j]) / max(1, abs(want[i * ldc + j])))
                } }
                // padding columns must be untouched
                for i in 0..<m { for j in n..<ldc { #expect(c[i * ldc + j] == want[i * ldc + j]) } }
                #expect(worst < 1e-4, "m\(m) n\(n) k\(k) ta\(ta) tb\(tb): \(worst)")
            }
        }
    }
}
