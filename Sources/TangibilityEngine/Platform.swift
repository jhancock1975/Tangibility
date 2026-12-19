// Shared code imports only the standard library, FoundationEssentials and the platform libc.
// FoundationEssentials does not re-export libm on Wasm, so the few math functions the
// engine needs are reached through these wrappers.
#if canImport(Darwin)
import Darwin
#elseif canImport(WASILibc)
import WASILibc
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

@inline(__always) func fexp(_ x: Float) -> Float { expf(x) }
@inline(__always) func flog(_ x: Float) -> Float { logf(x) }
@inline(__always) func fcos(_ x: Float) -> Float { cosf(x) }
@inline(__always) func fpow(_ x: Float, _ y: Float) -> Float { powf(x, y) }
/// Exact GELU needs erf (PyTorch's nn.GELU default).
@inline(__always) func ferf(_ x: Float) -> Float { erff(x) }
@inline(__always) func dlog(_ x: Double) -> Double { log(x) }
@inline(__always) func dcos(_ x: Double) -> Double { cos(x) }
