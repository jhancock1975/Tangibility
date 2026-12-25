import Testing
import TangibilityModel
@testable import TangibilityScene

private func close(_ a: Vec3, _ b: Vec3) -> Bool { abs(a.x - b.x) < 1e-3 && abs(a.y - b.y) < 1e-3 && abs(a.z - b.z) < 1e-3 }

@Suite struct RoomPlacementTests {
    let foot = Vec3(1, -1.4, 2), spot = Vec3(0, 0, 30)

    @Test func modelRunsTheWayThePersonFaces() throws {
        // ARKit's camera starts out looking down -Z.
        let p = try #require(RoomPlacement(anchor: foot, origin: spot, facing: Vec3(0, -0.3, -1)))
        #expect(close(p.world(spot), foot))
        #expect(close(p.world(Vec3(0, 0, 33)), Vec3(1, -1.4, -1)))   // 3 m deeper is 3 m ahead
        #expect(close(p.world(Vec3(-2, 0, 30)), Vec3(3, -1.4, 2)))   // -X is on the right
    }

    @Test func roundTripsAtAnyHeading() throws {
        for f in [Vec3(1, 0, 0), Vec3(-0.6, 0.2, 0.8), Vec3(0.3, 0, -2)] {
            let p = try #require(RoomPlacement(anchor: foot, origin: spot, facing: f))
            let m = Vec3(-10, 5, 44)
            #expect(close(p.model(p.world(m)), m))
        }
    }

    @Test func turningRightBringsTheRightWallAhead() throws {
        var p = try #require(RoomPlacement(anchor: foot, origin: spot, facing: Vec3(0, 0, -1)))
        let before = p.model(foot)
        p.turnRight(sin: 1, cos: 0, foot: foot)                        // 90 degrees
        #expect(close(p.model(foot), before))
        #expect(close(p.world(Vec3(-2, 0, 30)), Vec3(1, -1.4, 0)))     // was on the right, now 2 m ahead (-Z)
    }

    @Test func movingStopsAtTheWalls() throws {
        let g = SceneGraph(primitives: [], pulses: [], viewpoints: [], boundsMin: Vec3(-2, 0, 0), boundsMax: Vec3(2, 3, 40))
        var p = try #require(RoomPlacement(anchor: foot, origin: spot, facing: Vec3(0, 0, -1)))
        p.move(Vec3(0, 0, -1), foot: foot, within: g)
        #expect(close(p.model(foot), Vec3(0, 0, 31)))
        p.move(Vec3(9, 0, 0), foot: foot, within: g)
        #expect(close(p.model(foot), Vec3(-1.55, 0, 31)))
        // Walked through the wall for real: the stick can only bring you back.
        let out = Vec3(foot.x + 3, foot.y, foot.z)
        let x = p.model(out).x
        p.move(Vec3(1, 0, 0), foot: out, within: g)
        #expect(abs(p.model(out).x - x) < 1e-3)
        p.move(Vec3(-1, 0, 0), foot: out, within: g)
        #expect(p.model(out).x > x + 0.9)
    }

    @Test func pointingStraightDownHasNoHeading() {
        #expect(RoomPlacement(anchor: foot, origin: spot, facing: Vec3(0.02, -1, 0.02)) == nil)
    }
}

@Suite struct HallLayoutTests {
    func hall(_ spec: ModelSpec = TransformerTemplate().makeDefault(), selected: String? = nil) -> SceneGraph {
        var v = ViewState(mode: .training, selected: selected)
        v.inside = true
        return SceneLayout.layout(spec: spec, frame: SyntheticFrame.make(spec: spec), view: v)
    }

    @Test func standpointsRunFromInputToOutputWithinTheWalls() {
        let g = hall()
        #expect(g.standpoints.map(\.name) == ["Input", "Look-up table", "Text as numbers"] + (1...4).flatMap { ["Block \($0) attention", "Block \($0) neurons"] } + ["Scores", "Chances", "The pick"])
        let z = g.standpoints.map(\.position.z)
        #expect(z == z.sorted())
        #expect(g.standpoints.allSatisfy { $0.position.y == 0 && $0.position.x == 0 })
    }

    @Test func aPersonCanWalkTheWholeHall() {
        // Nothing solid within 60 cm of the centre line, below 2.1 m.
        for p in hall().primitives where [.box, .cylinder, .sphere].contains(p.shape) && p.position.z > -8.9 && !p.id.hasPrefix("room.out.") {
            let clear = abs(p.position.x) - p.scale.x / 2 > 0.6 || p.position.y - p.scale.y / 2 > 2.1
            #expect(clear, "\(p.id) is in the way")
        }
    }

    @Test func everyBlockSurroundsYouWithRealData() {
        let spec = TransformerTemplate().makeDefault(), g = hall(spec)
        #expect(Set(g.primitives.map(\.id)).count == g.primitives.count)
        for blk in spec.root.children where blk.kind == TransformerTemplate.Kind.block {
            let mine = g.primitives.filter { $0.id.hasPrefix("room.\(blk.id).") }
            let heads = blk.children.first { $0.kind == TransformerTemplate.Kind.attention }?.params["n_head"]?.intValue ?? 0
            let maps = mine.filter { $0.shape == .heatmap }
            #expect(maps.count == heads)
            #expect(maps.contains { $0.position.x > 0 } && maps.contains { $0.position.x < 0 })
            let clouds = mine.filter { $0.shape == .cloud }
            #expect(clouds.contains { $0.position.x > 0 } && clouds.contains { $0.position.x < 0 })
        }
        #expect(g.primitives.allSatisfy { $0.lod == 0 })   // walls must not drop out when frames get slow
    }

    @Test func whatYouLookAtIsWhatIsExplained() throws {
        let g = hall()
        let eye = Vec3(0, 1.5, g.standpoints[4].position.z)     // block 1 neurons
        #expect(g.panel(from: eye, direction: Vec3(1, 0, 0))?.id == "h.0.mlp")
        #expect(g.panel(from: eye, direction: Vec3(-1, 0, 0))?.id == "h.0")
        #expect(g.panel(from: eye, direction: Vec3(0, 1, 0))?.id == "stream")
        #expect(g.panel(from: eye, direction: Vec3(0, 0, 1)) == nil)    // down the hall: too far to be "that"
        #expect(g.stop(at: eye) == 4)
        #expect(g.panels.allSatisfy { !$0.body.isEmpty })
    }

    @Test func captionsQuoteTheRealNumbers() {
        // Last of three letters looks hardest at the first.
        let m = Matrix(rows: 3, cols: 3, data: [1, 0, 0, 0.4, 0.6, 0, 0.7, 0.1, 0.2])
        let s = HallGuide.head(m, ["a", " ", "c"])
        #expect(s.contains("“c”, looks hardest at “a”, 2 back (70%)"))
        let sc = [TokenScore(token: "x", logit: -1.25, probability: 0.1), TokenScore(token: " ", logit: 2, probability: 0.314)]
        #expect(HallGuide.head(m, ["a", " ", "c"], 1).contains("letter 2, a space, looks hardest at itself (60%)"))
        let row = HallGuide.lookBack(["a", " ", "c"], 1, [.init(index: 2, panel: "", side: 1, y: 0, z: 0, size: 1, weights: m)])
        #expect(row.contains("a space, letter 2 of 3") && row.contains("Head 3 looks hardest") && row.contains("The letter after it is greyed out"))
        #expect(HallGuide.guess(sc, after: "e").contains("a space (31%)"))
        #expect(HallGuide.scores(sc, after: "e").contains("a space 2.0, “x” −1.3"))
        #expect(HallGuide.picked("x", sc).contains("10% chance"))
    }

    @Test func aLetterLooksOnlyBackAndOnlyAtRealWeights() throws {
        let g = hall(), look = try #require(g.lookBacks.first), T = look.letters.count
        #expect(g.lookBacks.count == 4 && look.heads.count == 4)
        for letter in [0, 1, 12, T - 1] {
            let prims = look.primitives(for: letter)
            #expect(Set(prims.map(\.id)).count == prims.count)
            let lines = prims.filter { $0.shape == .tube }
            #expect(lines.isEmpty == (letter == 0))
            for h in look.heads {
                for (r, s) in look.strongest(h, from: letter).enumerated() {
                    #expect(s.letter < letter && s.weight == h.weights[letter, s.letter])
                    let line = try #require(lines.first { $0.id.hasSuffix("line.\(h.index).\(r)") }), path = try #require(line.path)
                    #expect(abs(line.scale.x - max(0.0015, s.weight * LookBack.radius)) < 1e-6)
                    #expect(abs(path.first!.z - look.z(of: letter, side: h.side)) < 1e-4 && abs(path.last!.z - look.z(of: s.letter, side: h.side)) < 1e-4)
                    #expect(path.allSatisfy { $0.y < h.y - h.size / 2 })      // clear of the squares
                }
            }
            for i in 0..<T {     // grey means later, nothing else
                let c = try #require(prims.first { $0.id == "look.l.letter.\(i)" }).color
                if i != letter { #expect((c.g < 0.2) == (i > letter)) }
            }
        }
    }

    @Test func pointingPicksTheLetterThere() throws {
        let g = hall(), look = try #require(g.lookBacks.first), T = look.letters.count
        for side in [Float(1), Float(-1)] {
            for i in [0, 7, T - 1] {
                let eye = Vec3(0, 1.5, look.z(of: i, side: side))
                let hit = try #require(g.gaze(from: eye, direction: Vec3(side * 2, LookBack.y - 1.5, 0)))
                #expect(hit.panel.id == look.rowPanel(side))
                #expect(look.letter(at: hit.point, on: hit.panel.id) == i)
            }
            #expect((look.z(of: 0, side: side) < look.z(of: 1, side: side)) == (side > 0))   // left to right on both walls
        }
        let h = look.heads[1]        // its top row is the first letter, its bottom row the last
        #expect(look.letter(at: Vec3(-2, h.y + h.size / 2 - 0.005, h.z), on: h.panel) == 0)
        #expect(look.letter(at: Vec3(-2, h.y - h.size / 2 + 0.005, h.z), on: h.panel) == T - 1)
    }

    @Test func whileWritingItShowsTheTextThatWasRead() throws {
        let spec = TransformerTemplate().makeDefault()
        var f = SyntheticFrame.make(spec: spec, phase: .inference)
        f.tokens.append("Q"); f.newTokenIndex = f.tokens.count - 1       // the engine's shape: one more letter than rows
        var v = ViewState(mode: .inference); v.inside = true
        let g = SceneLayout.layout(spec: spec, frame: f, view: v)
        #expect(g.lookBacks.first?.letters == Array(f.tokens.dropLast()))
        #expect(g.panels.first { $0.id == "h.0.attn.head.0" }?.body.contains("looks hardest at") == true)
    }

    @Test(arguments: [1, 6, 8, 16]) func squaresStayAboveTheLineOfText(_ heads: Int) throws {
        var spec = TransformerTemplate().makeDefault()
        _ = spec.root.update("h.0.attn") { $0.params["n_head"] = .int(heads) }
        let g = hall(spec), maps = g.primitives.filter { $0.id.hasPrefix("room.h.0.attn.head.") && $0.shape == .heatmap }
        #expect(maps.count == heads)
        #expect(maps.allSatisfy { $0.position.y - $0.scale.y / 2 > 1.25 && $0.position.y + $0.scale.y / 2 < 2.65 })
    }

    @Test func aCharacterKeepsItsLaneFromScoreToChance() throws {
        let spec = TransformerTemplate().makeDefault(), g = hall(spec)
        let scores = try #require(SyntheticFrame.make(spec: spec).nextScores)
        for i in scores.indices {
            let a = try #require(g.primitives.first { $0.id == "room.score.\(i)" }), b = try #require(g.primitives.first { $0.id == "room.chance.\(i)" })
            #expect(a.position.y == b.position.y && a.position.x == b.position.x && a.position.z < b.position.z)
        }
        // Bar lengths are in proportion to the chances.
        let top = try #require(scores.map(\.probability).max())
        for (i, s) in scores.enumerated() where s.probability > 0.01 {
            #expect(abs(g.primitives.first { $0.id == "room.chance.\(i)" }!.scale.z - s.probability / top * 1.9) < 1e-3)
        }
    }

    @Test func everyLetterLooksUpItsOwnRow() throws {
        let spec = TransformerTemplate().makeDefault(), g = hall(spec), f = SyntheticFrame.make(spec: spec)
        let vocab = try #require(f.nextScores).map(\.token)
        for (i, t) in f.tokens.enumerated() {
            let p = try #require(g.pulses.first { $0.id == "room.read.\(i)" })
            let r = try #require(vocab.firstIndex(of: t)), lights = try #require(p.lights)
            #expect(lights.map(\.at) == ["room.table.hot.\(r)", "room.wte.hot.\(i)"])
            // It really passes through both, in that order.
            for l in lights {
                let box = try #require(g.primitives.first { $0.id == l.at })
                #expect(p.path.contains { abs($0.y - box.position.y) < box.scale.y / 2 + 0.05 && abs($0.z - box.position.z) < box.scale.z / 2 && abs($0.x - box.position.x) < 0.15 })
            }
        }
        // In and out, a character is on the same wall at the same height.
        for r in vocab.indices {
            #expect(g.primitives.first { $0.id == "room.table.hot.\(r)" }?.position.y == g.primitives.first { $0.id == "room.score.\(r)" }?.position.y)
        }
    }

    @Test func whileWritingThePickGoesBackToTheText() throws {
        let spec = TransformerTemplate().makeDefault()
        var v = ViewState(mode: .inference, time: 7); v.inside = true
        let f = SyntheticFrame.make(spec: spec, phase: .inference), g = SceneLayout.layout(spec: spec, frame: f, view: v)
        let back = try #require(g.pulses.first { $0.id.hasPrefix("room.back") }), on = try #require(g.pulses.first { $0.id.hasPrefix("room.on") })
        #expect(back.path.first!.z > back.path.last!.z && on.path.first!.z < on.path.last!.z)
        #expect(on.startTime >= back.startTime + back.duration)
        #expect(g.primitives.first { $0.id == "room.out.char" }?.text == displayToken(f.tokens.last!))
    }

    @Test func activationsReadLeftToRightFromInside() throws {
        let spec = TransformerTemplate().makeDefault()
        var f = SyntheticFrame.make(spec: spec)
        var m = Matrix(rows: 4, cols: 2, data: [Float](repeating: 0, count: 8)); m.data[0] = 1   // only the first letter
        f.activations["h.0"] = m
        var v = ViewState(); v.inside = true
        let c = try #require(SceneLayout.layout(spec: spec, frame: f, view: v).primitives.first { $0.id == "room.h.0.resid.pos" })
        // Quads and clouds alike: local -x is the left of someone facing the wall.
        #expect(try #require(c.points)[0] < 0)
    }

    @Test func withoutAFrameNothingIsInvented() {
        var v = ViewState(); v.inside = true
        let g = SceneLayout.layout(spec: TransformerTemplate().makeDefault(), frame: nil, view: v)
        #expect(!g.primitives.contains { $0.shape == .heatmap || $0.shape == .cloud || $0.id.contains("score.") || $0.id.contains("bar") })
        #expect(g.pulses.isEmpty)
        #expect(!g.standpoints.isEmpty)
    }
}
