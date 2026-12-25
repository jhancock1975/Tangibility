import XCTest
import simd
import TangibilityEngine
import TangibilityModel
import TangibilityScene
@testable import Tangibility

@MainActor
final class RoomTests: XCTestCase {
    func graph(inside: Bool = true) -> SceneGraph {
        let spec = TransformerTemplate().makeDefault()
        var v = ViewState(mode: .training); v.inside = inside
        return SceneLayout.layout(spec: spec, frame: SyntheticFrame.make(spec: spec), view: v)
    }

    func standing() throws -> (SceneRenderer, RoomState) {
        let r = SceneRenderer(room: .simulated)
        r.apply(graph())
        r.tickRoom(0.016)
        let s = try XCTUnwrap(r.room)
        XCTAssertNotNil(s.placement)
        return (r, s)
    }

    /// Where a model point is drawn, taken from the entity transform rather than the placement maths.
    func drawn(_ r: SceneRenderer, _ m: Vec3) -> SIMD3<Float> { r.content.convert(position: m.simd, to: nil) }

    func testTheSpotIsUnderfootAndTheModelRunsAhead() throws {
        let (r, s) = try standing()
        let spot = try XCTUnwrap(r.standpoint("Input")).position
        XCTAssertLessThan(simd_distance(drawn(r, spot), s.foot.simd), 1e-3)
        let ahead = drawn(r, Vec3(spot.x, spot.y, spot.z + 3))
        XCTAssertLessThan(simd_distance(ahead, s.foot.simd + [0, 0, -3]), 1e-3)
    }

    func testTurningAndWalkingLeaveTheModelWhereItIs() throws {
        let (r, s) = try standing()
        let before = r.content.transform
        var pose = simd_float4x4(simd_quatf(angle: 1.2, axis: [0, 1, 0]))
        pose.columns.3 = [0.8, 0, -0.5, 1]
        s.session.simulatedPose = pose
        r.tickRoom(0.016)
        XCTAssertLessThan(simd_distance(before.translation, r.content.transform.translation), 1e-3)
        XCTAssertLessThan(abs((before.rotation.inverse * r.content.transform.rotation).angle), 1e-3)
        XCTAssertLessThan(simd_distance(r.cameraEntity.position(relativeTo: nil), [0.8, 0, -0.5]), 1e-3)
    }

    func testALetterLightsItsRowOnlyWhileItIsThere() throws {
        let (r, _) = try standing()
        let hot = r.records.keys.filter { $0.hasPrefix("room.table.hot.") }
        XCTAssertFalse(hot.isEmpty)
        func lit() -> Set<String> { Set(hot.filter { r.records[$0]!.entity.isEnabled }) }
        XCTAssertTrue(lit().isEmpty)
        var seen = Set<String>(), most = 0
        for _ in 0..<200 { r.tick(0.03); seen.formUnion(lit()); most = max(most, lit().count) }
        XCTAssertGreaterThan(seen.count, 2)      // T, o, space, b, e...
        XCTAssertLessThan(most, 6)
    }

    func testChangedTextReplacesTheOldText() throws {
        let r = SceneRenderer(room: .simulated)
        var g = graph()
        r.apply(g)
        let i = try XCTUnwrap(g.primitives.firstIndex { $0.id == "room.out.char" })
        let before = try XCTUnwrap(r.records["room.out.char"]).entity.children.count
        g.primitives[i].text = "Q"
        r.apply(g)
        XCTAssertEqual(r.records["room.out.char"]?.entity.children.count, before)
    }

    func testWhileWritingTheCaptionKeepsUpWithTheWall() throws {
        let r = SceneRenderer(room: .simulated)
        let spec = TransformerTemplate().makeDefault()
        var v = ViewState(mode: .inference); v.inside = true
        var f = SyntheticFrame.make(spec: spec, phase: .inference)
        r.apply(SceneLayout.layout(spec: spec, frame: f, view: v))
        r.tick(0.02)
        let s = try XCTUnwrap(r.room)
        s.placement?.stand(at: try XCTUnwrap(r.standpoint("The pick")).position, foot: s.foot)
        var body = ""
        r.onRoomFocus = { body = $0.panel?.body ?? "" }
        for _ in 0..<40 { r.tick(0.02) }
        for t in ["Q", "z"] {
            f.tokens[f.tokens.count - 1] = t
            r.apply(SceneLayout.layout(spec: spec, frame: f, view: v))
            for _ in 0..<15 { r.tick(0.02) }
            XCTAssertTrue(body.contains("picked “\(t)”"), body)
        }
    }

    func testTheStickWalksWhereYouLookAndStopsAtTheWall() throws {
        let (r, s) = try standing()
        func at() -> Vec3 { s.placement!.model(s.foot) }
        let start = at()
        s.drive = [0, 1, 0]
        for _ in 0..<50 { r.tick(0.02) }
        XCTAssertEqual(at().z - start.z, 1.7, accuracy: 0.05)
        XCTAssertEqual(at().x, start.x, accuracy: 0.01)
        s.drive = [1, 0, 0]          // right is -X in the hall
        for _ in 0..<200 { r.tick(0.02) }
        XCTAssertEqual(at().x, -1.55, accuracy: 0.01)
        s.drive = .zero
        let rest = at()
        for _ in 0..<20 { r.tick(0.02) }
        XCTAssertEqual(at().z, rest.z, accuracy: 1e-3)
        r.restartRoom(); r.tick(0.02)
        XCTAssertEqual(at().z, start.z, accuracy: 1e-3)
        XCTAssertEqual(at().x, start.x, accuracy: 1e-3)
    }

    func testTurningThenRecentringFacesDownTheHallAgain() throws {
        let (r, s) = try standing()
        func ahead() -> SIMD3<Float> { let p = s.placement!; return p.model((s.eye + s.facing).vec3).simd - p.model(s.eye.vec3).simd }
        r.turn(by: 90)
        XCTAssertLessThan(ahead().x, -0.99)      // the right-hand wall
        r.recenterRoom(); r.tick(0.02)
        XCTAssertGreaterThan(ahead().z, 0.99)
    }

    func testTurnHints() {
        let eye = Vec3(0, 1.5, 0), down = Vec3(0, 0, 1)
        func h(_ t: Vec3, _ d: Vec3? = nil) -> TurnHint { SceneRenderer.hint(from: eye, looking: d ?? down, to: t) }
        XCTAssertEqual(h(Vec3(0, 1.5, 3)), .ahead)
        XCTAssertEqual(h(Vec3(-2, 1.5, 0)), .right)
        XCTAssertEqual(h(Vec3(2, 1.5, 0)), .left)
        XCTAssertEqual(h(Vec3(0, 1.5, -3)), .behind)
        XCTAssertEqual(h(Vec3(0, 3.5, 0.2)), .up)
        XCTAssertEqual(h(Vec3(-2, 1.5, -0.5), Vec3(1, 0, -1)), .left)   // the short way, across the back
    }

    func testTheHintAgreesWithTheTurnButtons() throws {
        let (r, _) = try standing()
        r.tourTarget = "table.r"
        r.stand(at: "Look-up table")
        for _ in 0..<90 { r.tick(0.02) }
        XCTAssertEqual(r.turnHint, .right)
        for _ in 0..<3 { r.turn(by: 30) }
        r.tick(0.02)
        XCTAssertEqual(r.turnHint, .ahead)
    }

    func testGlassesShowTheSameSpotFromTwoEyes() throws {
        let (r, s) = try standing()
        // Held like a remote: pointing 40 degrees down, which should count as level.
        s.session.simulatedPose = simd_float4x4(simd_quatf(angle: -0.7, axis: [1, 0, 0]))
        r.tick(0.02)
        r.setGlasses(true)
        let eyes = [-0.03, 0.03].map { SceneRenderer(following: r, eyeOffset: Float($0)) }
        r.tick(0.02); for e in eyes { e.tick(0.02) }
        XCTAssertFalse(r.content.isEnabled)
        for e in eyes {
            XCTAssertTrue(e.content.isEnabled)
            XCTAssertEqual(e.records.count, r.records.count)
            XCTAssertLessThan(simd_distance(e.content.position, r.content.position), 1e-4)
            XCTAssertEqual(e.cameraEntity.convert(direction: [0, 0, -1], to: nil).y, 0, accuracy: 1e-3)
        }
        let gap = eyes[1].cameraEntity.position(relativeTo: nil) - eyes[0].cameraEntity.position(relativeTo: nil)
        XCTAssertEqual(gap.x, 0.06, accuracy: 1e-3)      // right eye is on the right
        r.setGlasses(false); r.tick(0.02)
        XCTAssertTrue(r.content.isEnabled)
    }

    func testDoubleWidthScreensAreStereo() {
        XCTAssertTrue(GlassesLink.isStereo(pixels: CGSize(width: 3840, height: 1080)))
        XCTAssertTrue(GlassesLink.isStereo(pixels: CGSize(width: 3840, height: 1200)))
        XCTAssertFalse(GlassesLink.isStereo(pixels: CGSize(width: 1920, height: 1080)))
        XCTAssertFalse(GlassesLink.isStereo(pixels: CGSize(width: 5120, height: 1440)))
    }

    func testTheDrawnBarsFollowTheChances() throws {
        let (r, _) = try standing()
        let spec = TransformerTemplate().makeDefault()
        var v = ViewState(mode: .training); v.inside = true
        var f = SyntheticFrame.make(spec: spec)
        func drawnLengths(_ t: Float) throws -> [Float] {
            f.nextScores = TrainingSession.rescored(try XCTUnwrap(f.nextScores), temperature: t)
            let g = SceneLayout.layout(spec: spec, frame: f, view: v)
            r.apply(g)
            let bars = g.primitives.filter { $0.id.hasPrefix("room.chance.") && $0.shape == .box }
            XCTAssertGreaterThan(bars.count, 5)
            func drawn(_ b: Primitive) throws -> Float {
                try XCTUnwrap(r.content.findEntity(named: b.id), b.id).visualBounds(relativeTo: r.content).extents.z
            }
            let giveUp = Date().addingTimeInterval(5)      // they ease to their new length in real time
            while Date() < giveUp, try bars.contains(where: { try abs(drawn($0) - $0.scale.z) > 0.002 }) {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            for b in bars { XCTAssertEqual(try drawn(b), b.scale.z, accuracy: 0.002, b.id) }
            return try bars.map(drawn)
        }
        let daring = try drawnLengths(1.5), safe = try drawnLengths(0.1)
        XCTAssertLessThan(safe.reduce(0, +), daring.reduce(0, +) * 0.8)
    }

    func testTheTourIsInTheApp() throws {
        let t = try XCTUnwrap(Guide.bundled().hallTour)
        XCTAssertEqual(t.steps.count, 16)
        XCTAssertTrue(t.steps.contains { $0.action == "write" })
    }

    func testLabelsTurnTowardThePerson() throws {
        let (r, s) = try standing()
        r.updateLabels()
        let l = try XCTUnwrap(r.records["room.h.0.attn.l.title"]).entity
        let n = l.convert(direction: [0, 0, 1], to: nil), d = simd_normalize(s.eye - l.position(relativeTo: nil))
        XCTAssertGreaterThan(simd_dot(simd_normalize(n), d), 0.999)
    }

    func testPartsAddedBeforeTheHallIsShownAreFullSize() throws {
        let r = SceneRenderer(room: .simulated)
        var v = ViewState(); v.inside = true
        r.apply(SceneLayout.layout(spec: TransformerTemplate().makeDefault(), frame: nil, view: v))
        r.apply(graph())
        XCTAssertEqual(try XCTUnwrap(r.records["room.tok.0"]).entity.scale.x, 0.2, accuracy: 1e-3)
    }

    func testPointingAtALetterDrawsWhatItLooksBackAt() throws {
        let (r, s) = try standing()
        var body = ""
        r.onRoomFocus = { body = $0.panel?.body ?? "" }
        let look = try XCTUnwrap(graph().lookBacks.first)
        func point(at i: Int) {
            s.placement?.stand(at: Vec3(0, 0, look.z(of: i, side: 1)), foot: s.foot)
            let down = atan2(s.eye.y - s.foot.y - LookBack.y, 2)
            s.session.simulatedPose = simd_float4x4(simd_quatf(angle: .pi / 2, axis: [0, 1, 0]) * simd_quatf(angle: -down, axis: [1, 0, 0]))
            for _ in 0..<40 { r.tick(0.02) }
        }
        func lines() -> [Primitive] { r.records.values.map(\.prim).filter { $0.id.hasPrefix("look.") && $0.shape == .tube } }
        XCTAssertTrue(r.overlayPrims.isEmpty)       // nothing until you get there
        for i in [20, 5] {
            point(at: i)
            XCTAssertTrue(body.contains("letter \(i + 1) of \(look.letters.count)"), body)
            XCTAssertFalse(lines().isEmpty)
            XCTAssertTrue(lines().allSatisfy { abs($0.path!.first!.z - look.z(of: i, side: $0.id.hasPrefix("look.l") ? 1 : -1)) < 1e-3 })
        }
        let before = r.overlayVersion      // a new frame has new weights
        r.apply(graph()); r.tick(0.02)
        XCTAssertGreaterThan(r.overlayVersion, before)
        XCTAssertFalse(lines().isEmpty)
        let eye = SceneRenderer(following: r, eyeOffset: 0)
        r.tick(0.02); eye.tick(0.02)
        XCTAssertEqual(eye.records.count, r.records.count)
        s.placement?.stand(at: Vec3(0, 0, -5), foot: s.foot); r.tick(0.02)
        XCTAssertFalse(r.records.keys.contains { $0.hasPrefix("look.") })
    }

    func testLookingAtAHeadExplainsIt() throws {
        let (r, s) = try standing()
        var seen: [RoomFocus] = []
        r.onRoomFocus = { seen.append($0) }
        let head = try XCTUnwrap(graph().panels.first { $0.id == "h.0.attn.head.1" })
        s.placement?.stand(at: Vec3(0, 0, (head.min.z + head.max.z) / 2), foot: s.foot)
        s.session.simulatedPose = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: [0, 1, 0]))   // turn right
        for _ in 0..<40 { r.tick(0.02) }
        XCTAssertEqual(seen.last?.panel?.id, head.id)
        XCTAssertEqual(r.graph?.standpoints[seen.last?.stop ?? 0].name, "Block 1 attention")
    }

    /// Heat maps are one-sided: each must face into the hall or you would see nothing.
    func testAttentionMapsFaceThePerson() throws {
        let (r, _) = try standing()
        for m in graph().primitives where m.shape == .heatmap {
            let e = try XCTUnwrap(r.records[m.id]).entity
            let n = e.convert(direction: [0, 0, 1], to: r.content)
            XCTAssertLessThan(n.x * m.position.x, 0, m.id)
        }
    }
}
