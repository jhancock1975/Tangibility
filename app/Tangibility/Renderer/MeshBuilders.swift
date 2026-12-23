import RealityKit
import Metal
import simd
import TangibilityModel

/// Geometry generators. The pure parts (arrays in, arrays out) are unit tested.
enum MeshBuilders {
    // MARK: Tube

    struct TubeGeometry { var positions: [SIMD3<Float>]; var normals: [SIMD3<Float>]; var uvs: [SIMD2<Float>]; var indices: [UInt32] }

    /// Swept circle along `path`, parallel-transport frames, open ends.
    static func tubeGeometry(path: [SIMD3<Float>], radius: Float, sides: Int = 12) -> TubeGeometry? {
        var pts: [SIMD3<Float>] = []
        for p in path where pts.last.map({ simd_distance($0, p) > 1e-5 }) ?? true { pts.append(p) }
        guard pts.count >= 2 else { return nil }
        var tangents: [SIMD3<Float>] = []
        for i in 0..<pts.count {
            let a = pts[max(0, i - 1)], b = pts[min(pts.count - 1, i + 1)]
            tangents.append(simd_normalize(b - a))
        }
        var n0 = abs(tangents[0].y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        n0 = simd_normalize(n0 - tangents[0] * simd_dot(n0, tangents[0]))
        var g = TubeGeometry(positions: [], normals: [], uvs: [], indices: [])
        var normal = n0, dist: Float = 0
        for i in 0..<pts.count {
            if i > 0 {
                dist += simd_distance(pts[i], pts[i - 1])
                let proj = normal - tangents[i] * simd_dot(normal, tangents[i])
                normal = simd_length(proj) > 1e-5 ? simd_normalize(proj) : normal
            }
            let binormal = simd_cross(tangents[i], normal)
            for s in 0...sides {
                let a = Float(s) / Float(sides) * 2 * .pi
                let dir = normal * cos(a) + binormal * sin(a)
                g.positions.append(pts[i] + dir * radius)
                g.normals.append(dir)
                g.uvs.append(SIMD2(dist / 4, Float(s) / Float(sides)))
            }
        }
        let ring = sides + 1
        for i in 0..<(pts.count - 1) { for s in 0..<sides {
            let a = UInt32(i * ring + s), b = a + UInt32(ring)
            g.indices += [a, b, a + 1, a + 1, b, b + 1]
        } }
        return g
    }

    @MainActor static func tubeMesh(path: [Vec3], radius: Float) -> MeshResource? {
        guard let g = tubeGeometry(path: path.map(\.simd), radius: radius) else { return nil }
        var d = MeshDescriptor(name: "tube")
        d.positions = MeshBuffers.Positions(g.positions)
        d.normals = MeshBuffers.Normals(g.normals)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(g.uvs)
        d.primitives = .triangles(g.indices)
        return try? MeshResource.generate(from: [d])
    }

    // MARK: Heatmap quad (local XY, normal +Z, row 0 on top, column 0 on -x)

    @MainActor static func quadMesh() -> MeshResource? {
        var d = MeshDescriptor(name: "quad")
        d.positions = MeshBuffers.Positions([[-0.5, -0.5, 0], [0.5, -0.5, 0], [0.5, 0.5, 0], [-0.5, 0.5, 0]])
        d.normals = MeshBuffers.Normals([[0, 0, 1], [0, 0, 1], [0, 0, 1], [0, 0, 1]])
        // LowLevelTexture rows are not flipped on upload as images are, so row 0 is at v = 1: the top edge.
        d.textureCoordinates = MeshBuffers.TextureCoordinates([[0, 0], [1, 0], [1, 1], [0, 1]])
        d.primitives = .triangles([0, 1, 2, 0, 2, 3])
        return try? MeshResource.generate(from: [d])
    }

    // MARK: Cloud

    /// Octahedron per point: 6 vertices (position + uv), 8 triangles. uv.x = value for the color ramp.
    struct CloudGeometry {
        var vertices: [Float]      // x y z u v
        var indices: [UInt32]
        var pointCount: Int
        var boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>
    }
    static let maxCloudPoints = 24_000
    static let octaIndices: [UInt32] = [0, 2, 4, 2, 1, 4, 1, 3, 4, 3, 0, 4, 2, 0, 5, 1, 2, 5, 3, 1, 5, 0, 3, 5]

    static func cloudGeometry(points: [Float], size: Float, maxPoints: Int = maxCloudPoints) -> CloudGeometry? {
        let total = points.count / 4
        guard total > 0 else { return nil }
        let stride = max(1, (total + maxPoints - 1) / maxPoints)
        let n = (total + stride - 1) / stride
        var g = CloudGeometry(vertices: [], indices: [], pointCount: n, boundsMin: SIMD3(repeating: .infinity), boundsMax: SIMD3(repeating: -.infinity))
        g.vertices.reserveCapacity(n * 6 * 5); g.indices.reserveCapacity(n * 24)
        var k = 0, i = 0
        while i < total {
            let x = points[i * 4], y = points[i * 4 + 1], z = points[i * 4 + 2], v = max(0, min(1, points[i * 4 + 3]))
            let r = size * (0.5 + 0.6 * v) * 0.5 * (stride > 1 ? 1.3 : 1)
            let base = UInt32(k * 6)
            let c = SIMD3<Float>(x, y, z)
            g.boundsMin = simd_min(g.boundsMin, c - SIMD3(repeating: r)); g.boundsMax = simd_max(g.boundsMax, c + SIMD3(repeating: r))
            for o in [SIMD3<Float>(-r, 0, 0), [r, 0, 0], [0, -r, 0], [0, r, 0], [0, 0, -r], [0, 0, r]] {
                g.vertices += [x + o.x, y + o.y, z + o.z, v, 0.5]
            }
            for idx in octaIndices { g.indices.append(base + idx) }
            k += 1; i += stride
        }
        return g
    }

    @MainActor static func cloudMesh(points: [Float], size: Float) -> (MeshResource, Int)? {
        guard let g = cloudGeometry(points: points, size: size) else { return nil }
        var d = LowLevelMesh.Descriptor()
        d.vertexAttributes = [.init(semantic: .position, format: .float3, offset: 0),
                              .init(semantic: .uv0, format: .float2, offset: 12)]
        d.vertexLayouts = [.init(bufferIndex: 0, bufferStride: 20)]
        d.indexType = .uint32
        d.vertexCapacity = g.pointCount * 6
        d.indexCapacity = g.indices.count
        guard let mesh = try? LowLevelMesh(descriptor: d) else { return nil }
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
            g.vertices.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
        }
        mesh.withUnsafeMutableIndices { raw in
            g.indices.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
        }
        mesh.parts.replaceAll([LowLevelMesh.Part(indexCount: g.indices.count, topology: .triangle,
                                                bounds: BoundingBox(min: g.boundsMin, max: g.boundsMax))])
        guard let res = try? MeshResource(from: mesh) else { return nil }
        return (res, g.pointCount)
    }

    // MARK: Heatmap texture

    /// RGBA8 sRGB pixels for a matrix: Colormap.sequential(value) with a mild gamma lift.
    static func heatmapPixels(_ m: Matrix, colormap: (Float) -> RGBA) -> [UInt8] {
        var out = [UInt8](repeating: 255, count: m.rows * m.cols * 4)
        for i in 0..<(m.rows * m.cols) {
            let v = pow(max(0, min(1, m.data[i])), 0.6)
            let c = colormap(v)
            out[i * 4] = UInt8(srgbEncode(c.r) * 255 + 0.5)
            out[i * 4 + 1] = UInt8(srgbEncode(c.g) * 255 + 0.5)
            out[i * 4 + 2] = UInt8(srgbEncode(c.b) * 255 + 0.5)
        }
        return out
    }
}

/// A texture that is created once per (width, height) and rewritten in place.
@MainActor
final class HeatmapTexture {
    static let device = MTLCreateSystemDefaultDevice()
    static let queue = device?.makeCommandQueue()

    let texture: LowLevelTexture
    let resource: TextureResource
    let width: Int, height: Int

    init?(width: Int, height: Int) {
        guard width > 0, height > 0 else { return nil }
        var d = LowLevelTexture.Descriptor()
        d.textureType = .type2D; d.pixelFormat = .rgba8Unorm_srgb
        d.width = width; d.height = height; d.depth = 1; d.mipmapLevelCount = 1
        d.textureUsage = [.shaderRead, .shaderWrite]
        guard let t = try? LowLevelTexture(descriptor: d), let r = try? TextureResource(from: t) else { return nil }
        texture = t; resource = r; self.width = width; self.height = height
    }

    func write(_ pixels: [UInt8]) {
        guard let device = Self.device, let queue = Self.queue, pixels.count == width * height * 4,
              let cb = queue.makeCommandBuffer(),
              let buf = device.makeBuffer(bytes: pixels, length: pixels.count, options: .storageModeShared) else { return }
        let dst = texture.replace(using: cb)
        if let blit = cb.makeBlitCommandEncoder() {
            blit.copy(from: buf, sourceOffset: 0, sourceBytesPerRow: width * 4, sourceBytesPerImage: pixels.count,
                      sourceSize: MTLSize(width: width, height: height, depth: 1),
                      to: dst, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            blit.endEncoding()
        }
        cb.commit()
    }
}
