// Writes example SceneGraph JSON for renderer development.
// Usage: swift run SceneDump [output-dir]   (default: web/fixtures)
import Foundation
import TangibilityModel
import TangibilityScene

let dir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "web/fixtures"
let spec = TransformerTemplate().makeDefault()
let synthetic = SyntheticFrame.make(spec: spec)
let inf = SyntheticFrame.make(spec: spec, phase: .inference)

let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]

func write(_ name: String, _ graph: SceneGraph) throws {
    let data = try encoder.encode(graph)
    try data.write(to: URL(fileURLWithPath: dir + "/" + name))
    print("wrote \(name): \(graph.primitives.count) primitives, \(graph.pulses.count) pulses, \(data.count) bytes")
}

do {
    try write("scene-default.json", SceneLayout.layout(spec: spec, frame: nil, view: ViewState()))
    try write("scene-default-synthetic-frame.json",
              SceneLayout.layout(spec: spec, frame: synthetic, view: ViewState(mode: .training)))
    try write("scene-inference-synthetic-frame.json",
              SceneLayout.layout(spec: spec, frame: inf, view: ViewState(mode: .inference, selected: "h.1.attn")))
    try write("scene-expanded-mlp-synthetic-frame.json",
              SceneLayout.layout(spec: spec, frame: synthetic, view: ViewState(mode: .training, expanded: ["h.0.mlp"], selected: "h.0.mlp")))
    try write("scene-expanded-mlp.json",
              SceneLayout.layout(spec: spec, frame: nil, view: ViewState(expanded: ["h.0.mlp"])))
} catch {
    print("failed: \(error)")
    exit(1)
}
