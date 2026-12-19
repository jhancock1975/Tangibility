import XCTest
import TangibilityEngine
import TangibilityModel
import TangibilityStudio
@testable import Tangibility

final class AppModelTests: XCTestCase {
    /// 20 training steps through the StudioActor on a small spec: loss is real and falls.
    func testActorTrainsSmallSpec() async throws {
        var spec = TransformerTemplate().makeDefault()
        let t = TransformerTemplate()
        spec = try t.apply(.setRepeat(kind: "block", count: 1), to: spec)
        spec = try t.apply(.setParam(componentID: "model", key: "n_embd", value: .int(32)), to: spec)
        spec = try t.apply(.setParam(componentID: "model", key: "block_size", value: .int(16)), to: spec)
        let actor = StudioActor(corpus: Persistence.bundledCorpus(), kernels: AccelerateKernels(), spec: spec)
        let first = await actor.step()
        XCTAssertEqual(first.status.step, 1)
        let start = try XCTUnwrap(first.status.loss)
        var last = first
        while last.status.step < 20 { last = await actor.trainChunk(budgetMs: 50, wantGraph: false) }
        XCTAssertGreaterThanOrEqual(last.status.step, 20)
        XCTAssertLessThan(try XCTUnwrap(last.status.loss), start)
        XCTAssertEqual(last.runs.count, 1)
        XCTAssertNotNil(last.millisPerStep)
        let withGraph = await actor.snapshot()
        XCTAssertFalse(withGraph.graph?.primitives.isEmpty ?? true)
    }

    func testEditStartsSecondRun() async throws {
        let actor = StudioActor(corpus: Persistence.bundledCorpus(), kernels: AccelerateKernels(),
                                spec: try TransformerTemplate().apply(.setRepeat(kind: "block", count: 1), to: TransformerTemplate().makeDefault()))
        _ = await actor.apply(.setParam(componentID: "model", key: "n_embd", value: .int(32)))
        _ = await actor.apply(.setParam(componentID: "model", key: "block_size", value: .int(16)))
        _ = await actor.step()
        let s = await actor.apply(.setParam(componentID: "h.0.mlp.act", key: "fn", value: .choice("relu")))
        XCTAssertTrue(s.status.specChangedSinceRun)
        let s2 = await actor.step()
        XCTAssertEqual(s2.runs.count, 2)
        XCTAssertTrue(s2.runs[1].changes.contains { $0.contains("relu") })
    }

    func testInvalidEditReportsError() async {
        let actor = StudioActor(corpus: Persistence.bundledCorpus(), kernels: AccelerateKernels())
        let s = await actor.apply(.setParam(componentID: "h.0.attn", key: "n_head", value: .int(5)))
        XCTAssertNotNil(s.error)
    }

    func testInferenceStreams() async throws {
        let t = TransformerTemplate()
        var spec = try t.apply(.setRepeat(kind: "block", count: 1), to: t.makeDefault())
        spec = try t.apply(.setParam(componentID: "model", key: "n_embd", value: .int(32)), to: spec)
        spec = try t.apply(.setParam(componentID: "model", key: "block_size", value: .int(16)), to: spec)
        let actor = StudioActor(corpus: Persistence.bundledCorpus(), kernels: AccelerateKernels(), spec: spec)
        let box = InferenceMailbox()
        _ = await actor.generate(prompt: "ROMEO:", maxNewTokens: 6, temperature: 0.8, delay: 0, clock: { 0 }, mailbox: box)
        let items = box.takeAll()
        XCTAssertEqual(items.compactMap(\.token).count, 6)
        XCTAssertNotNil(items.last?.finalText)
    }
}
