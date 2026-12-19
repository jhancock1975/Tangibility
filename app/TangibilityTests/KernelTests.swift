import XCTest
import TangibilityEngine
import TangibilityModel
import TangibilityStudio
@testable import Tangibility

final class KernelTests: XCTestCase {
    func randomMatrix(_ n: Int, _ seed: inout UInt64) -> [Float] {
        (0..<n).map { _ in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float((seed >> 40) & 0xFFFF) / 32768 - 1 }
    }

    func run(_ k: any Kernels, tA: Bool, tB: Bool, m: Int, n: Int, kk: Int, alpha: Float, beta: Float,
             a: [Float], b: [Float], c0: [Float], lda: Int, ldb: Int, ldc: Int) -> [Float] {
        var c = c0
        a.withUnsafeBufferPointer { ap in b.withUnsafeBufferPointer { bp in c.withUnsafeMutableBufferPointer { cp in
            k.sgemm(transA: tA, transB: tB, m: m, n: n, k: kk, alpha: alpha, a: ap.baseAddress!, lda: lda,
                    b: bp.baseAddress!, ldb: ldb, beta: beta, c: cp.baseAddress!, ldc: ldc)
        } } }
        return c
    }

    func testAccelerateMatchesPortable() {
        var seed: UInt64 = 7
        let shapes = [(1, 1, 1), (3, 5, 7), (17, 33, 9), (64, 128, 64), (100, 37, 211), (130, 260, 70), (4, 8, 1)]
        for (m, n, k) in shapes {
            for tA in [false, true] { for tB in [false, true] {
                for (alpha, beta) in [(Float(1), Float(0)), (0.5, 1), (2, 0.25)] {
                    let lda = (tA ? m : k) + 3, ldb = (tB ? k : n) + 2, ldc = n + 5   // padded strides
                    let aRows = tA ? k : m, bRows = tB ? n : k
                    let a = randomMatrix(aRows * lda, &seed), b = randomMatrix(bRows * ldb, &seed), c0 = randomMatrix(m * ldc, &seed)
                    let ref = run(PortableKernels(), tA: tA, tB: tB, m: m, n: n, kk: k, alpha: alpha, beta: beta, a: a, b: b, c0: c0, lda: lda, ldb: ldb, ldc: ldc)
                    let got = run(AccelerateKernels(), tA: tA, tB: tB, m: m, n: n, kk: k, alpha: alpha, beta: beta, a: a, b: b, c0: c0, lda: lda, ldb: ldb, ldc: ldc)
                    for i in 0..<m { for j in 0..<n {
                        XCTAssertEqual(got[i * ldc + j], ref[i * ldc + j], accuracy: 2e-3 * Float(k).squareRoot() + 1e-4,
                                       "\(m)x\(n)x\(k) tA=\(tA) tB=\(tB) a=\(alpha) b=\(beta) [\(i),\(j)]")
                    } }
                    // padding must be untouched
                    for i in 0..<m { for j in n..<ldc { XCTAssertEqual(got[i * ldc + j], c0[i * ldc + j]) } }
                }
            } }
        }
    }

    func testZeroK() {
        var c: [Float] = [1, 2, 3, 4]
        let a: [Float] = [0], b: [Float] = [0]
        a.withUnsafeBufferPointer { ap in b.withUnsafeBufferPointer { bp in c.withUnsafeMutableBufferPointer { cp in
            AccelerateKernels().sgemm(transA: false, transB: false, m: 2, n: 2, k: 0, alpha: 1, a: ap.baseAddress!, lda: 1, b: bp.baseAddress!, ldb: 2, beta: 0.5, c: cp.baseAddress!, ldc: 2)
        } } }
        XCTAssertEqual(c, [0.5, 1, 1.5, 2])
    }

    /// Prints ms per training step for both backends on the default spec.
    func testStepTimingAccelerateVsPortable() throws {
        let corpus = Persistence.bundledCorpus()
        let tiny = ProcessInfo.processInfo.environment["TIMING_FULL"] == nil
        for (name, k) in [("Accelerate", AccelerateKernels() as any Kernels), ("Portable", PortableKernels() as any Kernels)] {
            let s = Studio(corpus: corpus, kernels: k)
            if tiny {
                try s.apply(.setRepeat(kind: "block", count: 2))
                try s.apply(.setParam(componentID: "model", key: "n_embd", value: .int(64)))
                try s.apply(.setParam(componentID: "model", key: "block_size", value: .int(32)))
            }
            try s.startRun()
            _ = try s.train(steps: 1)
            let t0 = Date()
            _ = try s.train(steps: 5)
            let ms = Date().timeIntervalSince(t0) * 1000 / 5
            print("TIMING \(name) \(tiny ? "2 blocks n_embd 64 ctx 32" : "default spec"): \(String(format: "%.1f", ms)) ms/step")
        }
    }
}
