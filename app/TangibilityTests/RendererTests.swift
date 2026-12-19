import XCTest
import simd
import TangibilityModel
import TangibilityScene
@testable import Tangibility

@MainActor
final class RendererTests: XCTestCase {
    func graph(expanded: Set<String> = [], source: Bool = true) -> SceneGraph {
        let spec = TransformerTemplate().makeDefault()
        let frame = source ? SyntheticFrame.make(spec: spec) : nil
        return SceneLayout.layout(spec: spec, frame: frame, view: ViewState(mode: .training, expanded: expanded))
    }

    func testEveryPrimitiveGetsAnEntity() {
        let r = SceneRenderer()
        let g = graph()
        r.apply(g)
        XCTAssertEqual(r.records.count, g.primitives.count)
        for p in g.primitives { XCTAssertNotNil(r.records[p.id], p.id) }
    }

    func testDiffAddsAndRemovesOnExpand() {
        let r = SceneRenderer()
        let a = graph(), b = graph(expanded: ["h.0.mlp"])
        r.apply(a)
        let before = Set(r.records.keys)
        r.apply(b)
        XCTAssertEqual(Set(r.records.keys), Set(b.primitives.map(\.id)))
        XCTAssertNotEqual(before, Set(r.records.keys))
        // entities of primitives present in both survive (same instance: diffed, not rebuilt)
        let keep = before.intersection(r.records.keys).first!
        r.apply(a)
        XCTAssertEqual(Set(r.records.keys), before)
        XCTAssertNotNil(r.records[keep])
    }

    func testHeatmapTextureUpdatedInPlace() throws {
        let r = SceneRenderer()
        var g = graph()
        r.apply(g)
        let i = try XCTUnwrap(g.primitives.firstIndex { $0.shape == .heatmap })
        let id = g.primitives[i].id
        let tex = try XCTUnwrap(r.records[id]?.heat)
        var m = try XCTUnwrap(g.primitives[i].heatmap)
        m.data = m.data.map { 1 - $0 }
        g.primitives[i].heatmap = m
        r.apply(g)
        XCTAssertTrue(r.records[id]?.heat === tex)
    }

    func testCloudIsOneEntity() {
        let r = SceneRenderer()
        let g = graph()
        r.apply(g)
        let clouds = g.primitives.filter { $0.shape == .cloud }
        XCTAssertFalse(clouds.isEmpty)
        for c in clouds { XCTAssertGreaterThan(r.records[c.id]?.pointCount ?? 0, 0) }
        XCTAssertLessThan(r.records.count, 3000)
    }

    func testCloudGeometryDecimates() throws {
        let pts: [Float] = (0..<100_000).flatMap { (i: Int) -> [Float] in [Float(i), 0, 0, 0.5] }
        let g = try XCTUnwrap(MeshBuilders.cloudGeometry(points: pts, size: 0.1))
        XCTAssertLessThanOrEqual(g.pointCount, MeshBuilders.maxCloudPoints)
        XCTAssertEqual(g.vertices.count, g.pointCount * 6 * 5)
        XCTAssertEqual(g.indices.count, g.pointCount * 24)
    }

    func testTubeGeometry() throws {
        let g = try XCTUnwrap(MeshBuilders.tubeGeometry(path: [[0, 2, 0], [0, 2, 10], [4, 2, 14]], radius: 0.5, sides: 8))
        XCTAssertEqual(g.positions.count, 3 * 9)
        XCTAssertEqual(g.indices.count, 2 * 8 * 6)
        for (p, n) in zip(g.positions.prefix(9), g.normals.prefix(9)) {
            XCTAssertEqual(simd_distance(p, SIMD3<Float>(0, 2, 0)), 0.5, accuracy: 1e-4)
            XCTAssertEqual(simd_length(n), 1, accuracy: 1e-4)
        }
        XCTAssertNil(MeshBuilders.tubeGeometry(path: [[1, 1, 1]], radius: 1))
    }

    func testPulsePathAndTiming() {
        let path = PulsePath(control: [Vec3(0, 0, 0), Vec3(0, 0, 10), Vec3(0, 0, 20)])
        XCTAssertEqual(path.length, 20, accuracy: 0.01)
        XCTAssertEqual(path.position(atFraction: 0.5).z, 10, accuracy: 0.05)
        let p = Pulse(id: "p", path: [], color: RGBA(1, 1, 1), size: 1, startTime: 2, duration: 4)
        XCTAssertNil(SceneRenderer.pulseFraction(p, at: 1, loop: false))
        XCTAssertEqual(SceneRenderer.pulseFraction(p, at: 4, loop: false)!, 0.5, accuracy: 1e-5)
        XCTAssertNil(SceneRenderer.pulseFraction(p, at: 7, loop: false))
        XCTAssertEqual(SceneRenderer.pulseFraction(p, at: 2 + 5 + 1, loop: true)!, 0.25, accuracy: 1e-5)
    }

    func testFlyCameraPinchAndOrbit() {
        let c = FlyCamera()
        c.set(position: [0, 2, -20], target: [0, 2, 0])
        XCTAssertEqual(c.forward.z, 1, accuracy: 1e-4)
        c.dolly(scale: 2)
        XCTAssertEqual(c.position.z, -10, accuracy: 1e-3)
        c.dolly(scale: 100)   // pushes through the focus point instead of stopping
        XCTAssertGreaterThan(c.position.z, -1)
        c.orbit(dx: 100, dy: 0)
        XCTAssertLessThan(c.yaw, 0)
    }

    func testColorEncoding() {
        XCTAssertEqual(srgbEncode(0), 0)
        XCTAssertEqual(srgbEncode(1), 1, accuracy: 1e-5)
        XCTAssertEqual(srgbEncode(0.5), 0.735, accuracy: 0.005)
    }

    func testStoreExpandOnTap() {
        let s = SceneStore()
        let before = s.graph?.primitives.count ?? 0
        s.tap(SceneHit(primitiveID: "h.0.mlp", componentID: "h.0.mlp", drillTarget: "h.0.mlp"))
        XCTAssertTrue(s.expanded.contains("h.0.mlp"))
        XCTAssertNotEqual(s.graph?.primitives.count, before)
        XCTAssertEqual(s.renderer.records.count, s.graph?.primitives.count)
    }
}
