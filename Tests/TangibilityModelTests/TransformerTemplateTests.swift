import Foundation
import Testing
@testable import TangibilityModel

@Suite struct TransformerTemplateTests {
    let t = TransformerTemplate()

    @Test func defaultIsValid() {
        #expect(t.validate(t.makeDefault()).isEmpty)
        #expect(t.blocks(t.makeDefault()).map(\.id) == ["h.0", "h.1", "h.2", "h.3"])
    }

    @Test func setRepeatRenumbers() throws {
        let s = try t.apply(.setRepeat(kind: "block", count: 6), to: t.makeDefault())
        #expect(t.blocks(s).map(\.id) == (0..<6).map { "h.\($0)" })
        #expect(s.root.find("h.5.mlp.act") != nil)
        #expect(s.root.children.last?.id == "lm_head")
    }

    @Test func headsMustDivideWidth() {
        #expect(throws: SpecIssue.self) {
            try t.apply(.setParam(componentID: "h.0.attn", key: "n_head", value: .int(3)), to: t.makeDefault())
        }
    }

    @Test func moveKeepsChildrenWithBlock() throws {
        var s = try t.apply(.setParam(componentID: "h.0.mlp.act", key: "fn", value: .choice("relu")), to: t.makeDefault())
        s = try t.apply(.move(componentID: "h.0", toIndex: 3), to: s)
        #expect(s.root.find("h.3.mlp.act")?.params["fn"] == .choice("relu"))
        #expect(s.root.find("h.0.mlp.act")?.params["fn"] == .choice("gelu"))
    }

    @Test func roundTripsJSON() throws {
        let s = t.makeDefault()
        let d = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(ModelSpec.self, from: d) == s)
    }
}
