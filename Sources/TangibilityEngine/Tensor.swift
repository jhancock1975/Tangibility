#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Float32 row-major tensor with an optional gradient buffer.
/// Parameters own their memory; tape-made tensors borrow pooled buffers
/// that return to the pool on `Tape.reset()`.
final class Tensor {
    let shape: [Int]
    let count: Int
    private(set) var data: UnsafeMutablePointer<Float>
    private(set) var grad: UnsafeMutablePointer<Float>?
    var requiresGrad: Bool
    var backwardFn: ((Tensor) -> Void)?
    private let owned: Bool

    /// A persistent parameter (zero data, zero grad).
    init(parameter shape: [Int]) {
        self.shape = shape
        count = shape.reduce(1, *)
        data = .allocate(capacity: max(count, 1)); data.initialize(repeating: 0, count: max(count, 1))
        let g = UnsafeMutablePointer<Float>.allocate(capacity: max(count, 1)); g.initialize(repeating: 0, count: max(count, 1))
        grad = g
        requiresGrad = true
        owned = true
    }

    fileprivate init(shape: [Int], data: UnsafeMutablePointer<Float>, grad: UnsafeMutablePointer<Float>?) {
        self.shape = shape; count = shape.reduce(1, *)
        self.data = data; self.grad = grad
        requiresGrad = grad != nil
        owned = false
    }

    deinit {
        if owned { data.deallocate(); grad?.deallocate() }
    }

    var rows: Int { shape.count >= 2 ? count / shape[shape.count - 1] : 1 }
    var cols: Int { shape.last ?? 1 }

    func zeroGrad() { grad?.update(repeating: 0, count: count) }

    func values() -> [Float] { Array(UnsafeBufferPointer(start: data, count: count)) }
    func gradValues() -> [Float] { grad.map { Array(UnsafeBufferPointer(start: $0, count: count)) } ?? [] }
    func set(_ v: [Float]) {
        precondition(v.count == count, "size mismatch")
        v.withUnsafeBufferPointer { data.update(from: $0.baseAddress!, count: count) }
    }
    var scalar: Float { data[0] }

    fileprivate func releaseBuffers(to pool: BufferPool) {
        pool.give(data, count); data = BufferPool.dummy
        if let g = grad { pool.give(g, count); grad = nil }
    }
    func ensureGrad() { precondition(grad != nil, "tensor has no gradient buffer") }
}

/// Recycles activation buffers across steps so the hot loop does not allocate.
final class BufferPool {
    nonisolated(unsafe) static let dummy = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private var free: [Int: [UnsafeMutablePointer<Float>]] = [:]
    func take(_ n: Int) -> UnsafeMutablePointer<Float> {
        if var list = free[n], let p = list.popLast() { free[n] = list; return p }
        return .allocate(capacity: max(n, 1))
    }
    func give(_ p: UnsafeMutablePointer<Float>, _ n: Int) { free[n, default: []].append(p) }
    deinit { for (_, l) in free { for p in l { p.deallocate() } } }
}

/// Records tensors (and backward closures when gradients are on) in creation order.
final class Tape {
    let kernels: any Kernels
    var gradEnabled = true
    private var nodes: [Tensor] = []
    private let pool = BufferPool()

    init(kernels: any Kernels) { self.kernels = kernels }

    /// Output tensor with uninitialised data; gradient buffer zeroed when needed.
    func make(_ shape: [Int], parents: [Tensor]) -> Tensor {
        let n = shape.reduce(1, *)
        let needs = gradEnabled && parents.contains { $0.requiresGrad }
        var g: UnsafeMutablePointer<Float>? = nil
        if needs { g = pool.take(n); g!.update(repeating: 0, count: n) }
        let t = Tensor(shape: shape, data: pool.take(n), grad: g)
        nodes.append(t)
        return t
    }

    /// A constant (no-gradient) tensor holding the given values.
    func constant(_ shape: [Int], _ values: [Float]) -> Tensor {
        let t = make(shape, parents: [])
        t.set(values)
        return t
    }

    /// Attach a backward closure if the output needs gradients.
    @inline(__always) func record(_ out: Tensor, _ fn: @escaping (Tensor) -> Void) {
        if out.requiresGrad { out.backwardFn = fn }
    }

    /// Reverse pass from a scalar loss, or from any output seeded with `seed` (used by gradient checks).
    func backward(_ loss: Tensor, seed: [Float]? = nil) {
        precondition(loss.grad != nil, "backward needs an output that requires grad")
        if let seed { precondition(seed.count == loss.count); loss.grad!.update(from: seed, count: loss.count) }
        else { precondition(loss.count == 1, "backward needs a scalar loss"); loss.grad![0] = 1 }
        for t in nodes.reversed() { if let f = t.backwardFn { f(t) } }
    }

    /// Returns all buffers to the pool. Tensors made by this tape are invalid afterwards.
    func reset() {
        for t in nodes { t.backwardFn = nil; t.releaseBuffers(to: pool) }
        nodes.removeAll(keepingCapacity: true)
    }
}
