// Shared code imports only the standard library and FoundationEssentials.
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Exact (erf based) GELU needs erf; libm provides it on every target we build for.
@inline(__always) func erff32(_ x: Float) -> Float { Float(erf(Double(x))) }
