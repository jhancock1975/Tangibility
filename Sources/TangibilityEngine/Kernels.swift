// Matrix-multiply backend. The portable implementation is cache blocked with
// packed panels and a 4x8 SIMD micro-kernel (SIMD4<Float> maps to NEON and to
// WebAssembly simd128). The iPhone app can supply an Accelerate-backed one.

public protocol Kernels: Sendable {
    /// C = alpha * op(A) * op(B) + beta * C, row-major, with C m x n.
    /// op(A) is m x k (A is stored k x m when `transA`); op(B) is k x n
    /// (B is stored n x k when `transB`). `lda`, `ldb`, `ldc` are row strides.
    func sgemm(transA: Bool, transB: Bool, m: Int, n: Int, k: Int, alpha: Float,
               a: UnsafePointer<Float>, lda: Int, b: UnsafePointer<Float>, ldb: Int,
               beta: Float, c: UnsafeMutablePointer<Float>, ldc: Int)
}

public struct PortableKernels: Kernels {
    final class Scratch: @unchecked Sendable {   // single-threaded reuse buffers
        var a: UnsafeMutablePointer<Float>, b: UnsafeMutablePointer<Float>
        var capA = 0, capB = 0
        let tile = UnsafeMutablePointer<Float>.allocate(capacity: 32)
        init() { a = .allocate(capacity: 1); b = .allocate(capacity: 1) }
        func reserve(a na: Int, b nb: Int) {
            if na > capA { a.deallocate(); a = .allocate(capacity: na); capA = na }
            if nb > capB { b.deallocate(); b = .allocate(capacity: nb); capB = nb }
        }
        deinit { a.deallocate(); b.deallocate(); tile.deallocate() }
    }
    let scratch = Scratch()
    static let MC = 128, KC = 256, NC = 512

    public init() {}

    public func sgemm(transA: Bool, transB: Bool, m: Int, n: Int, k: Int, alpha: Float,
                      a: UnsafePointer<Float>, lda: Int, b: UnsafePointer<Float>, ldb: Int,
                      beta: Float, c: UnsafeMutablePointer<Float>, ldc: Int) {
        if m == 0 || n == 0 { return }
        if beta != 1 {
            for i in 0..<m {
                let row = c + i * ldc
                if beta == 0 { for j in 0..<n { row[j] = 0 } } else { for j in 0..<n { row[j] *= beta } }
            }
        }
        if k == 0 || alpha == 0 { return }
        let MC = Self.MC, KC = Self.KC, NC = Self.NC
        let kcMax = min(KC, k), mcMax = min(MC, (m + 3) / 4 * 4), ncMax = min(NC, (n + 7) / 8 * 8)
        scratch.reserve(a: mcMax * kcMax, b: ncMax * kcMax)
        let ap = scratch.a, bp = scratch.b, tile = scratch.tile
        var jc = 0
        while jc < n {
            let nc = min(NC, n - jc)
            var pc = 0
            while pc < k {
                let kc = min(KC, k - pc)
                packB(bp, b, ldb, transB, pc, jc, kc, nc)
                var ic = 0
                while ic < m {
                    let mc = min(MC, m - ic)
                    packA(ap, a, lda, transA, ic, pc, mc, kc, alpha)
                    var jr = 0
                    while jr < nc {
                        let nr = min(8, nc - jr)
                        let bpanel = bp + (jr / 8) * kc * 8
                        var ir = 0
                        while ir < mc {
                            let mr = min(4, mc - ir)
                            micro(kc, ap + (ir / 4) * kc * 4, bpanel, c + (ic + ir) * ldc + jc + jr, ldc, mr, nr, tile)
                            ir += 4
                        }
                        jr += 8
                    }
                    ic += MC
                }
                pc += KC
            }
            jc += NC
        }
    }

    @inline(__always)
    private func packA(_ ap: UnsafeMutablePointer<Float>, _ a: UnsafePointer<Float>, _ lda: Int, _ trans: Bool,
                       _ i0: Int, _ p0: Int, _ mc: Int, _ kc: Int, _ alpha: Float) {
        var ir = 0
        while ir < mc {
            let dst = ap + (ir / 4) * kc * 4
            let rows = min(4, mc - ir)
            if !trans {
                for r in 0..<4 {
                    if r < rows {
                        let src = a + (i0 + ir + r) * lda + p0
                        for p in 0..<kc { dst[p &* 4 &+ r] = src[p] * alpha }
                    } else { for p in 0..<kc { dst[p &* 4 &+ r] = 0 } }
                }
            } else {
                for p in 0..<kc {
                    let src = a + (p0 + p) * lda + i0 + ir
                    for r in 0..<4 { dst[p &* 4 &+ r] = r < rows ? src[r] * alpha : 0 }
                }
            }
            ir += 4
        }
    }

    @inline(__always)
    private func packB(_ bp: UnsafeMutablePointer<Float>, _ b: UnsafePointer<Float>, _ ldb: Int, _ trans: Bool,
                       _ p0: Int, _ j0: Int, _ kc: Int, _ nc: Int) {
        var jr = 0
        while jr < nc {
            let dst = bp + (jr / 8) * kc * 8
            let cols = min(8, nc - jr)
            if !trans {
                for p in 0..<kc {
                    let src = b + (p0 + p) * ldb + j0 + jr
                    let d = dst + p &* 8
                    if cols == 8 { for q in 0..<8 { d[q] = src[q] } }
                    else { for q in 0..<8 { d[q] = q < cols ? src[q] : 0 } }
                }
            } else {
                for q in 0..<8 {
                    if q < cols {
                        let src = b + (j0 + jr + q) * ldb + p0
                        for p in 0..<kc { dst[p &* 8 &+ q] = src[p] }
                    } else { for p in 0..<kc { dst[p &* 8 &+ q] = 0 } }
                }
            }
            jr += 8
        }
    }

    @inline(__always)
    private func micro(_ kc: Int, _ ap: UnsafePointer<Float>, _ bp: UnsafePointer<Float>,
                       _ c: UnsafeMutablePointer<Float>, _ ldc: Int, _ mr: Int, _ nr: Int,
                       _ tile: UnsafeMutablePointer<Float>) {
        var c00 = SIMD4<Float>(), c01 = SIMD4<Float>(), c10 = SIMD4<Float>(), c11 = SIMD4<Float>()
        var c20 = SIMD4<Float>(), c21 = SIMD4<Float>(), c30 = SIMD4<Float>(), c31 = SIMD4<Float>()
        let bRaw = UnsafeRawPointer(bp)
        var pa = ap
        for p in 0..<kc {
            let b0 = bRaw.loadUnaligned(fromByteOffset: p &* 32, as: SIMD4<Float>.self)
            let b1 = bRaw.loadUnaligned(fromByteOffset: p &* 32 &+ 16, as: SIMD4<Float>.self)
            let a0 = SIMD4<Float>(repeating: pa[0]), a1 = SIMD4<Float>(repeating: pa[1])
            let a2 = SIMD4<Float>(repeating: pa[2]), a3 = SIMD4<Float>(repeating: pa[3])
            pa += 4
            #if arch(wasm32)
            c00 += a0 * b0; c01 += a0 * b1; c10 += a1 * b0; c11 += a1 * b1
            c20 += a2 * b0; c21 += a2 * b1; c30 += a3 * b0; c31 += a3 * b1
            #else
            c00.addProduct(a0, b0); c01.addProduct(a0, b1); c10.addProduct(a1, b0); c11.addProduct(a1, b1)
            c20.addProduct(a2, b0); c21.addProduct(a2, b1); c30.addProduct(a3, b0); c31.addProduct(a3, b1)
            #endif
        }
        if mr == 4 && nr == 8 {
            @inline(__always) func put(_ row: Int, _ x: SIMD4<Float>, _ y: SIMD4<Float>) {
                let r = UnsafeMutableRawPointer(c + row * ldc)
                r.storeBytes(of: r.loadUnaligned(as: SIMD4<Float>.self) + x, as: SIMD4<Float>.self)
                r.storeBytes(of: r.loadUnaligned(fromByteOffset: 16, as: SIMD4<Float>.self) + y,
                             toByteOffset: 16, as: SIMD4<Float>.self)
            }
            put(0, c00, c01); put(1, c10, c11); put(2, c20, c21); put(3, c30, c31)
        } else {
            let t = UnsafeMutableRawPointer(tile)
            t.storeBytes(of: c00, as: SIMD4<Float>.self); t.storeBytes(of: c01, toByteOffset: 16, as: SIMD4<Float>.self)
            t.storeBytes(of: c10, toByteOffset: 32, as: SIMD4<Float>.self); t.storeBytes(of: c11, toByteOffset: 48, as: SIMD4<Float>.self)
            t.storeBytes(of: c20, toByteOffset: 64, as: SIMD4<Float>.self); t.storeBytes(of: c21, toByteOffset: 80, as: SIMD4<Float>.self)
            t.storeBytes(of: c30, toByteOffset: 96, as: SIMD4<Float>.self); t.storeBytes(of: c31, toByteOffset: 112, as: SIMD4<Float>.self)
            for r in 0..<mr { for q in 0..<nr { c[r * ldc + q] += tile[r * 8 + q] } }
        }
    }
}
