import XCTest
import TangibilityModel
@testable import Tangibility

final class GuideTests: XCTestCase {
    func testBundledGuideDecodesAndEveryActionMapsToAnAppCall() throws {
        let g = Guide.bundled()
        XCTAssertFalse(g.tips.isEmpty, "guide.json is not bundled or does not decode")
        XCTAssertNotNil(g.tips["control.train"])
        for (key, demo) in g.demos {
            XCTAssertFalse(demo.steps.isEmpty, key)
            for (i, s) in demo.steps.enumerated() {
                XCTAssertFalse(s.say.isEmpty, "\(key) step \(i)")
                if let kind = s.rawActionKind { XCTAssertNotNil(s.action, "\(key) step \(i): action \(kind) does not map to an app call") }
                if let h = s.highlight { XCTAssertNotNil(g.tips[h], "\(key) step \(i): highlight \(h) has no tip") }
            }
        }
    }

    func testUnknownActionKindsAreSkipped() throws {
        let json = """
        {"version":1,"tips":{"a":{"title":"A","body":"b"},"bad":{"title":1}},
         "demos":{"t":{"title":"T","summary":"s","steps":[
           {"say":"one","action":{"kind":"teleport"}},
           {"say":"two","action":{"kind":"train","steps":5}},
           {"say":"three","action":{"kind":"edit","edit":{"setRepeat":{"kind":"block","count":2}}}},
           {"nosay":true}]}}}
        """
        let g = Guide.load(from: Data(json.utf8))
        XCTAssertEqual(g.tips.keys.sorted(), ["a"])
        let steps = try XCTUnwrap(g.demos["t"]).steps
        XCTAssertEqual(steps.count, 3)
        XCTAssertNil(steps[0].action)
        XCTAssertEqual(steps[0].rawActionKind, "teleport")
        XCTAssertEqual(steps[1].action, .train(steps: 5))
        if case .edit = steps[2].action {} else { XCTFail("edit action did not decode: \(String(describing: steps[2].action))") }
    }

    func testManualPagesAndAnchors() {
        XCTAssertEqual(Manual.slug("Starting a run!"), "starting-a-run")
        let pages = Manual.load()
        XCTAssertFalse(pages.isEmpty)
        let p = Manual.parse(id: "x", markdown: "# Title\n\nHello **bold**.\n\n## Two words\n- a\n- b\n")
        XCTAssertEqual(p.title, "Title")
        XCTAssertEqual(p.blocks.compactMap(\.anchor), ["title", "two-words"])
        XCTAssertEqual(Manual.route(for: "x.md#two-words", from: nil, pages: [p]), ManualRoute(page: "x", anchor: "two-words"))
        XCTAssertNil(Manual.route(for: "nope#a", from: nil, pages: [p]))
    }

    func testEveryTipManualLinkResolves() {
        let g = Guide.bundled(), pages = Manual.load()
        for (id, t) in g.tips {
            guard let m = t.manual else { continue }
            let r = Manual.route(for: m, from: nil, pages: pages)
            XCTAssertNotNil(r, "\(id) -> \(m)")
            if let a = r?.anchor, let p = pages.first(where: { $0.id == r?.page }) {
                XCTAssertTrue(p.blocks.contains { $0.anchor == a }, "\(id) -> \(m): no such heading")
            }
        }
    }
}
