#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

enum Activation: String { case gelu, relu, silu }

extension Tape {
    // MARK: matmul

    /// Batched C = alpha * op(A) op(B). Operands are [batch..., r, c] with equal batch dims.
    func matmul(_ a: Tensor, _ b: Tensor, transA: Bool = false, transB: Bool = false, alpha: Float = 1) -> Tensor {
        let ar = a.shape[a.shape.count - 2], ac = a.shape[a.shape.count - 1]
        let br = b.shape[b.shape.count - 2], bc = b.shape[b.shape.count - 1]
        let batch = a.count / (ar * ac)
        precondition(b.count / (br * bc) == batch && a.shape.dropLast(2) == b.shape.dropLast(2), "matmul batch mismatch")
        let M = transA ? ac : ar, K = transA ? ar : ac
        let K2 = transB ? bc : br, N = transB ? br : bc
        precondition(K == K2, "matmul inner dimension mismatch \(a.shape) x \(b.shape)")
        let out = make(a.shape.dropLast(2) + [M, N], parents: [a, b])
        let k = kernels
        let aS = ar * ac, bS = br * bc, cS = M * N
        for i in 0..<batch {
            k.sgemm(transA: transA, transB: transB, m: M, n: N, k: K, alpha: alpha,
                    a: a.data + i * aS, lda: ac, b: b.data + i * bS, ldb: bc, beta: 0, c: out.data + i * cS, ldc: N)
        }
        record(out) { o in
            let dC = o.grad!
            if let dA = a.grad {
                for i in 0..<batch {
                    if !transA {   // dA[M,K] += alpha dC[M,N] opB(B)^T
                        k.sgemm(transA: false, transB: !transB, m: M, n: K, k: N, alpha: alpha,
                                a: dC + i * cS, lda: N, b: b.data + i * bS, ldb: bc, beta: 1, c: dA + i * aS, ldc: ac)
                    } else {       // dA[K,M] += alpha opB(B) dC^T
                        k.sgemm(transA: transB, transB: true, m: K, n: M, k: N, alpha: alpha,
                                a: b.data + i * bS, lda: bc, b: dC + i * cS, ldb: N, beta: 1, c: dA + i * aS, ldc: ac)
                    }
                }
            }
            if let dB = b.grad {
                for i in 0..<batch {
                    if !transB {   // dB[K,N] += alpha opA(A)^T dC
                        k.sgemm(transA: !transA, transB: false, m: K, n: N, k: M, alpha: alpha,
                                a: a.data + i * aS, lda: ac, b: dC + i * cS, ldb: N, beta: 1, c: dB + i * bS, ldc: bc)
                    } else {       // dB[N,K] += alpha dC^T opA(A)
                        k.sgemm(transA: true, transB: transA, m: N, n: K, k: M, alpha: alpha,
                                a: dC + i * cS, lda: N, b: a.data + i * aS, ldb: ac, beta: 1, c: dB + i * bS, ldc: bc)
                    }
                }
            }
        }
        return out
    }

    // MARK: elementwise

    /// a + b where b's values repeat cyclically over a (bias rows, position tables).
    func add(_ a: Tensor, _ b: Tensor) -> Tensor {
        let n = a.count, bn = b.count
        precondition(n % bn == 0, "add: b must tile a")
        let out = make(a.shape, parents: [a, b])
        let ap = a.data, bp = b.data, op = out.data
        if bn == n { for i in 0..<n { op[i] = ap[i] + bp[i] } }
        else { for r in 0..<(n / bn) { let o = r * bn; for j in 0..<bn { op[o + j] = ap[o + j] + bp[j] } } }
        record(out) { o in
            let g = o.grad!
            if let da = a.grad { for i in 0..<n { da[i] += g[i] } }
            if let db = b.grad {
                for r in 0..<(n / bn) { let off = r * bn; for j in 0..<bn { db[j] += g[off + j] } }
            }
        }
        return out
    }

    func mul(_ a: Tensor, _ b: Tensor) -> Tensor {
        precondition(a.shape == b.shape, "mul: shape mismatch")
        let n = a.count
        let out = make(a.shape, parents: [a, b])
        for i in 0..<n { out.data[i] = a.data[i] * b.data[i] }
        record(out) { o in
            let g = o.grad!
            if let da = a.grad { for i in 0..<n { da[i] += g[i] * b.data[i] } }
            if let db = b.grad { for i in 0..<n { db[i] += g[i] * a.data[i] } }
        }
        return out
    }

    func activation(_ x: Tensor, _ fn: Activation) -> Tensor {
        let n = x.count
        let out = make(x.shape, parents: [x])
        let xp = x.data, op = out.data
        switch fn {
        case .relu: for i in 0..<n { op[i] = max(xp[i], 0) }
        case .gelu:
            let s: Float = 0.70710678118654752
            for i in 0..<n { let v = xp[i]; op[i] = 0.5 * v * (1 + ferf(v * s)) }
        case .silu: for i in 0..<n { let v = xp[i]; op[i] = v / (1 + fexp(-v)) }
        }
        record(out) { o in
            let g = o.grad!, dx = x.grad!
            switch fn {
            case .relu: for i in 0..<n where xp[i] > 0 { dx[i] += g[i] }
            case .gelu:
                let s: Float = 0.70710678118654752, c: Float = 0.3989422804014327
                for i in 0..<n {
                    let v = xp[i]
                    dx[i] += g[i] * (0.5 * (1 + ferf(v * s)) + v * c * fexp(-0.5 * v * v))
                }
            case .silu:
                for i in 0..<n { let v = xp[i], sg = 1 / (1 + fexp(-v)); dx[i] += g[i] * sg * (1 + v * (1 - sg)) }
            }
        }
        return out
    }

    func dropout(_ x: Tensor, p: Float, rng: inout RNG, training: Bool) -> Tensor {
        guard training, p > 0 else { return x }
        let n = x.count
        let keep = 1 / (1 - p)
        var mask = ContiguousArray<Float>(repeating: 0, count: n)
        for i in 0..<n { mask[i] = rng.uniform() < p ? 0 : keep }
        let out = make(x.shape, parents: [x])
        for i in 0..<n { out.data[i] = x.data[i] * mask[i] }
        record(out) { o in
            let g = o.grad!, dx = x.grad!
            for i in 0..<n { dx[i] += g[i] * mask[i] }
        }
        return out
    }

    // MARK: lookup

    /// Rows of `table` ([V, C]) selected by ids.
    func embedding(_ table: Tensor, ids: [Int]) -> Tensor {
        let C = table.cols, N = ids.count
        let out = make([N, C], parents: [table])
        for i in 0..<N { (out.data + i * C).update(from: table.data + ids[i] * C, count: C) }
        record(out) { o in
            let g = o.grad!, dt = table.grad!
            for i in 0..<N {
                let d = dt + ids[i] * C, s = g + i * C
                for j in 0..<C { d[j] += s[j] }
            }
        }
        return out
    }

    // MARK: normalisation

    func layerNorm(_ x: Tensor, weight: Tensor, bias: Tensor?, eps: Float = 1e-5) -> Tensor {
        let C = x.cols, N = x.rows
        let out = make(x.shape, parents: [x, weight] + (bias.map { [$0] } ?? []))
        var means = ContiguousArray<Float>(repeating: 0, count: N), rstds = ContiguousArray<Float>(repeating: 0, count: N)
        let w = weight.data
        for r in 0..<N {
            let xr = x.data + r * C, orow = out.data + r * C
            var m: Float = 0
            for j in 0..<C { m += xr[j] }
            m /= Float(C)
            var v: Float = 0
            for j in 0..<C { let d = xr[j] - m; v += d * d }
            let rs = 1 / (v / Float(C) + eps).squareRoot()
            means[r] = m; rstds[r] = rs
            if let b = bias { for j in 0..<C { orow[j] = (xr[j] - m) * rs * w[j] + b.data[j] } }
            else { for j in 0..<C { orow[j] = (xr[j] - m) * rs * w[j] } }
        }
        record(out) { o in
            let g = o.grad!
            let dx = x.grad, dw = weight.grad, db = bias?.grad
            for r in 0..<N {
                let xr = x.data + r * C, gr = g + r * C
                let m = means[r], rs = rstds[r]
                var s1: Float = 0, s2: Float = 0   // mean(g*w), mean(g*w*xhat)
                for j in 0..<C {
                    let xh = (xr[j] - m) * rs, gw = gr[j] * w[j]
                    s1 += gw; s2 += gw * xh
                    dw?[j] += gr[j] * xh
                    db?[j] += gr[j]
                }
                s1 /= Float(C); s2 /= Float(C)
                if let dx = dx {
                    let dr = dx + r * C
                    for j in 0..<C {
                        let xh = (xr[j] - m) * rs
                        dr[j] += rs * (gr[j] * w[j] - s1 - xh * s2)
                    }
                }
            }
        }
        return out
    }

    // MARK: attention pieces

    /// Softmax over the last dim. With `causal`, x is [.., T, T] and row r only sees columns <= r
    /// (masked entries get probability 0).
    func softmax(_ x: Tensor, causal: Bool = false) -> Tensor {
        let C = x.cols, N = x.rows
        let out = make(x.shape, parents: [x])
        for r in 0..<N {
            let xr = x.data + r * C, o = out.data + r * C
            let lim = causal ? (r % C) + 1 : C
            var mx = -Float.infinity
            for j in 0..<lim { mx = max(mx, xr[j]) }
            var s: Float = 0
            for j in 0..<lim { let e = fexp(xr[j] - mx); o[j] = e; s += e }
            let inv = 1 / s
            for j in 0..<lim { o[j] *= inv }
            for j in lim..<C { o[j] = 0 }
        }
        record(out) { o in
            let g = o.grad!, dx = x.grad!
            for r in 0..<N {
                let p = o.data + r * C, gr = g + r * C, d = dx + r * C
                var dot: Float = 0
                for j in 0..<C { dot += gr[j] * p[j] }
                for j in 0..<C { d[j] += p[j] * (gr[j] - dot) }
            }
        }
        return out
    }

    /// part (0=q,1=k,2=v) of a packed [B*T, 3C] projection as [B*H, T, hd].
    func splitHeads(_ qkv: Tensor, part: Int, B: Int, T: Int, H: Int) -> Tensor {
        let C = qkv.cols / 3, hd = C / H
        precondition(qkv.rows == B * T && C % H == 0)
        let out = make([B * H, T, hd], parents: [qkv])
        for b in 0..<B { for h in 0..<H { for t in 0..<T {
            let src = qkv.data + (b * T + t) * 3 * C + part * C + h * hd
            (out.data + ((b * H + h) * T + t) * hd).update(from: src, count: hd)
        } } }
        record(out) { o in
            let g = o.grad!, dq = qkv.grad!
            for b in 0..<B { for h in 0..<H { for t in 0..<T {
                let d = dq + (b * T + t) * 3 * C + part * C + h * hd, s = g + ((b * H + h) * T + t) * hd
                for j in 0..<hd { d[j] += s[j] }
            } } }
        }
        return out
    }

    /// [B*H, T, hd] -> [B*T, H*hd].
    func mergeHeads(_ x: Tensor, B: Int, T: Int, H: Int) -> Tensor {
        let hd = x.cols, C = H * hd
        let out = make([B * T, C], parents: [x])
        for b in 0..<B { for h in 0..<H { for t in 0..<T {
            (out.data + (b * T + t) * C + h * hd).update(from: x.data + ((b * H + h) * T + t) * hd, count: hd)
        } } }
        record(out) { o in
            let g = o.grad!, dx = x.grad!
            for b in 0..<B { for h in 0..<H { for t in 0..<T {
                let d = dx + ((b * H + h) * T + t) * hd, s = g + (b * T + t) * C + h * hd
                for j in 0..<hd { d[j] += s[j] }
            } } }
        }
        return out
    }

    // MARK: loss

    /// Mean cross-entropy of logits [N, V] against integer targets.
    func crossEntropy(_ logits: Tensor, targets: [Int]) -> Tensor {
        let V = logits.cols, N = logits.rows
        precondition(targets.count == N)
        let out = make([1], parents: [logits])
        var total: Double = 0
        for r in 0..<N {
            let l = logits.data + r * V
            var mx = -Float.infinity
            for j in 0..<V { mx = max(mx, l[j]) }
            var s: Float = 0
            for j in 0..<V { s += fexp(l[j] - mx) }
            total += Double(flog(s) + mx - l[targets[r]])
        }
        out.data[0] = Float(total / Double(N))
        record(out) { o in
            let scale = o.grad![0] / Float(N), dl = logits.grad!
            for r in 0..<N {
                let l = logits.data + r * V, d = dl + r * V
                var mx = -Float.infinity
                for j in 0..<V { mx = max(mx, l[j]) }
                var s: Float = 0
                for j in 0..<V { s += fexp(l[j] - mx) }
                let inv = 1 / s
                for j in 0..<V { d[j] += (fexp(l[j] - mx) * inv - (j == targets[r] ? 1 : 0)) * scale }
            }
        }
        return out
    }
}
