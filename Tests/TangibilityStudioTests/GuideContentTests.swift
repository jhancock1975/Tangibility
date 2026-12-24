import Foundation
import Testing
import TangibilityModel
import TangibilityStudio

// Checks content/guide.json and content/manual/*.md against the real template.
// The Decodable structs are test-only; the apps have their own readers.

private struct Guide: Decodable {
    struct Tip: Decodable { var title: String; var body: String; var manual: String? }
    struct Action: Decodable {
        var kind: String
        var mode: AppMode?
        var id: String?
        var edit: SpecEdit?
        var steps: Int?
        var prompt: String?
        var tokens: Int?
    }
    struct Step: Decodable {
        var say: String
        var camera: String?
        var highlight: String?
        var action: Action?
        var hold: Double?
    }
    struct Demo: Decodable { var title: String; var summary: String; var steps: [Step] }
    var version: Int
    var tips: [String: Tip]
    var demos: [String: Demo]
}

private let contentDir: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("content")

private func loadGuide() throws -> Guide {
    try JSONDecoder().decode(Guide.self, from: Data(contentsOf: contentDir.appendingPathComponent("guide.json")))
}

/// GitHub-style anchor: lower case, spaces to "-", anything but letters, digits and "-" dropped.
private func anchor(_ heading: String) -> String {
    String(heading.lowercased().replacingOccurrences(of: " ", with: "-")
        .filter { $0.isLetter || $0.isNumber || $0 == "-" })
}

private func manualAnchors() throws -> [String: Set<String>] {
    let dir = contentDir.appendingPathComponent("manual")
    var out: [String: Set<String>] = [:]
    for f in try FileManager.default.contentsOfDirectory(atPath: dir.path) where f.hasSuffix(".md") {
        let text = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
        var set: Set<String> = []
        for line in text.split(separator: "\n") where line.hasPrefix("#") {
            set.insert(anchor(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
        }
        out[String(f.dropLast(3))] = set
    }
    return out
}

@Suite struct GuideContentTests {
    static let readmeIDs: [String] = [
        "mode.architecture", "mode.training", "mode.inference",
        "control.train", "control.pause", "control.step", "control.reset", "control.blocks", "control.export",
        "control.import", "control.easyMode", "control.demo", "control.manual",
        "panel.model", "panel.inspector", "panel.loss", "panel.runs", "panel.generate",
        "stat.step", "stat.loss", "stat.val", "stat.tokensPerSecond", "stat.params",
        "viewpoint.overview", "viewpoint.input", "viewpoint.block", "viewpoint.output",
        "scene.canal", "scene.tower", "scene.heatmap", "scene.cloud", "scene.pulse", "scene.label",
        "generate.prompt", "generate.temperature", "generate.go", "fly.keys", "fly.touch",
    ]

    @Test func decodesWithTextEverywhere() throws {
        let g = try loadGuide()
        #expect(g.version == 1)
        for (id, t) in g.tips {
            #expect(!t.title.isEmpty && !t.body.isEmpty, "\(id)")
            #expect(!t.body.contains("!"), "\(id) has an exclamation mark")
        }
    }

    @Test func everyKindParamAndListedIDHasATip() throws {
        let g = try loadGuide()
        let t = TransformerTemplate()
        typealias K = TransformerTemplate.Kind
        let kinds: [String] = [K.model, K.embedding, K.posEmbedding, K.block, K.layerNorm,
                               K.attention, K.heads, K.mlp, K.linear, K.activation]
        for k in kinds {
            let tip = g.tips["kind.\(k)"]
            #expect(tip != nil, "missing kind.\(k)")
            #expect(tip?.manual != nil, "kind.\(k) has no manual link")
        }
        var keys: Set<String> = []
        for k in kinds { for d in t.paramDefs(forKind: k) { keys.insert(d.key) } }
        #expect(keys.count == 12)
        for key in keys {
            #expect(g.tips["param.\(key)"] != nil, "missing param.\(key)")
            #expect(g.tips["param.\(key)"]?.manual != nil, "param.\(key) has no manual link")
        }
        for id in Self.readmeIDs { #expect(g.tips[id] != nil, "missing \(id)") }
    }

    @Test func manualLinksResolve() throws {
        let g = try loadGuide()
        let pages = try manualAnchors()
        #expect(pages.count >= 10)
        for (id, tip) in g.tips {
            guard let m = tip.manual else { continue }
            let parts = m.split(separator: "#", omittingEmptySubsequences: false).map(String.init)
            #expect(parts.count == 2, "\(id): \(m)")
            guard parts.count == 2 else { continue }
            #expect(pages[parts[0]] != nil, "\(id): no page \(parts[0])")
            #expect(pages[parts[0]]?.contains(parts[1]) == true, "\(id): no anchor \(m)")
        }
    }

    @Test func manualPageLinksResolve() throws {
        let dir = contentDir.appendingPathComponent("manual")
        let pages = try manualAnchors()
        for f in try FileManager.default.contentsOfDirectory(atPath: dir.path) where f.hasSuffix(".md") {
            let text = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
            var rest = Substring(text)
            while let r = rest.range(of: "](") {
                rest = rest[r.upperBound...]
                guard let e = rest.firstIndex(of: ")") else { break }
                let target = String(rest[..<e])
                if target.hasSuffix(".md") {
                    #expect(pages[String(target.dropLast(3))] != nil, "\(f) links to missing \(target)")
                }
            }
        }
    }

    @Test func demosHaveStepsAndValidReferences() throws {
        let g = try loadGuide()
        for name in ["tour", "architecture", "training", "inference"] {
            let d = try #require(g.demos[name], "demo \(name)")
            #expect((6...12).contains(d.steps.count), "\(name) has \(d.steps.count) steps")
            #expect(!d.title.isEmpty && !d.summary.isEmpty)
        }
        for (name, d) in g.demos {
            for (i, s) in d.steps.enumerated() {
                if let h = s.highlight { #expect(g.tips[h] != nil, "\(name)[\(i)] highlight \(h)") }
                #expect(!s.say.contains("_") && !s.say.contains("!"), "\(name)[\(i)] narration")
            }
        }
    }

    @Test func hallTourStopsAndPanelsExist() throws {
        struct Tour: Decodable { struct Step: Decodable { var say: String, stop: String, look: String?, action: String?, hold: Double? }; var title: String; var steps: [Step] }
        struct File: Decodable { var hallTour: Tour }
        let t = try JSONDecoder().decode(File.self, from: Data(contentsOf: contentDir.appendingPathComponent("guide.json"))).hallTour
        let studio = Studio(corpus: String(repeating: "To be, or not to be. ", count: 100))
        studio.setInside(true)
        try studio.train(steps: 1)
        let g = studio.scene(time: 0)
        #expect((8...16).contains(t.steps.count))
        for (i, s) in t.steps.enumerated() {
            #expect(g.standpoints.contains { $0.name == s.stop }, "[\(i)] no stop \(s.stop)")
            if let l = s.look { #expect(g.panels.contains { $0.id == l }, "[\(i)] no panel \(l)") }
            if let a = s.action { #expect(["write", "learn"].contains(a)) }
            #expect(!s.say.contains("_") && !s.say.contains("!") && s.say.count < 260, "[\(i)] narration")
        }
    }

    @Test func previewChangesOnlyTheChances() throws {
        let studio = Studio(corpus: String(repeating: "To be, or not to be. ", count: 100))
        try studio.train(steps: 1)
        let plain = try #require(studio.latestFrame?.nextScores)
        studio.previewTemperature = 0.2
        let safe = try #require(studio.latestFrame?.nextScores)
        #expect(safe.map(\.logit) == plain.map(\.logit))
        #expect(safe.map(\.probability).max()! > plain.map(\.probability).max()!)
        #expect(abs(safe.reduce(0) { $0 + $1.probability } - 1) < 1e-4)
        studio.previewTemperature = nil
        let back = try #require(studio.latestFrame?.nextScores)
        #expect(zip(back, plain).allSatisfy { abs($0.probability - $1.probability) < 1e-6 })
    }

    /// Walks each demo on a fresh Studio: edits must apply, cameras must exist in the layout
    /// at that point, selected ids must exist. Train and generate are only checked for shape.
    @Test func demoActionsApplyAndCamerasExist() throws {
        let g = try loadGuide()
        for (name, d) in g.demos {
            let studio = Studio(corpus: "tiny")
            for (i, s) in d.steps.enumerated() {
                let tag = "\(name)[\(i)]"
                if let a = s.action {
                    switch a.kind {
                    case "mode": let m = try #require(a.mode, "\(tag) mode"); studio.setMode(m)
                    case "select":
                        let id = try #require(a.id, "\(tag) id")
                        #expect(studio.spec.root.find(id) != nil, "\(tag) no component \(id)")
                        studio.select(id)
                    case "edit":
                        let e = try #require(a.edit, "\(tag) edit")
                        do { try studio.apply(e) } catch { Issue.record("\(tag) edit failed: \(error)") }
                    case "train": #expect((a.steps ?? 0) > 0 && (a.steps ?? 0) <= 100, "\(tag) steps")
                    case "generate": #expect(a.prompt?.isEmpty == false && (a.tokens ?? 0) > 0, "\(tag) generate")
                    case "loadTemplate": try studio.loadTemplate(try #require(a.id, "\(tag) id"))
                    default: Issue.record("\(tag) unknown action \(a.kind)")
                    }
                }
                if let cam = s.camera {
                    let names = studio.scene(time: 0).viewpoints.map(\.name)
                    #expect(names.contains(cam), "\(tag) camera \(cam) not in \(names)")
                }
            }
        }
    }
}
