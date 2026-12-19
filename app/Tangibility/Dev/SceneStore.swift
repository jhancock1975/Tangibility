#if DEBUG
import SwiftUI
import Observation
import TangibilityModel
import TangibilityScene

/// Dev-screen state: which spec/frame/mode to lay out, and the renderer that draws it.
@Observable
final class SceneStore {
    enum FrameSource: String, CaseIterable, Identifiable {
        case none = "No frame", training = "Synthetic training", inference = "Synthetic inference"
        var id: String { rawValue }
    }

    let renderer = SceneRenderer()
    var spec = TransformerTemplate().makeDefault()
    var source: FrameSource = .training { didSet { relayout() } }
    var mode: AppMode = .training { didSet { relayout() } }
    var expanded: Set<String> = []
    var selected: String?
    var graph: SceneGraph?
    var fps: Double = 0
    var layoutMillis: Double = 0
    var infoText = ""
    var focusedViewpoint: String?

    init() {
        renderer.onFrameStats = { [weak self] f in self?.fps = f }
        renderer.onTap = { [weak self] h in self?.tap(h) }
        renderer.onDoubleTap = { [weak self] h in self?.doubleTap(h) }
        // Launch arguments for tests and screenshots: --expand=id,id  --viewpoint=Name  --source=none|training|inference
        for a in ProcessInfo.processInfo.arguments {
            if a.hasPrefix("--expand=") { expanded = Set(a.dropFirst(9).split(separator: ",").map(String.init)) }
            if a.hasPrefix("--source="), let v = FrameSource.allCases.first(where: { $0.rawValue.lowercased().contains(a.dropFirst(9)) }) { source = v }
        }
        relayout()
        let want = ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--viewpoint=") }.map { String($0.dropFirst(12)) }
        if let vp = graph?.viewpoints.first(where: { $0.name == want }) ?? graph?.viewpoints.first { renderer.jump(to: vp) }
        if let f = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--focus=") }) { renderer.jump(toComponent: String(f.dropFirst(8))) }
    }

    var frame: Frame? {
        switch source {
        case .none: nil
        case .training: SyntheticFrame.make(spec: spec, phase: .training)
        case .inference: SyntheticFrame.make(spec: spec, phase: .inference)
        }
    }

    func relayout() {
        let t0 = Date()
        let view = ViewState(mode: mode, expanded: expanded, selected: selected, time: renderer.clock)
        let g = SceneLayout.layout(spec: spec, frame: frame, view: view)
        layoutMillis = Date().timeIntervalSince(t0) * 1000
        graph = g
        renderer.apply(g)
    }

    /// Single tap: select the component; if it can be opened, open it (re-layout with `expanded` updated).
    func tap(_ h: SceneHit) {
        selected = h.componentID
        if let d = h.drillTarget { expanded.insert(d) }
        else if let c = h.componentID, expanded.contains(c) { expanded.remove(c) }
        describe(h.componentID)
        relayout()
    }

    func doubleTap(_ h: SceneHit) {
        selected = h.componentID
        if let d = h.drillTarget { expanded.insert(d) }
        describe(h.componentID)
        relayout()
        if let c = h.drillTarget ?? h.componentID { renderer.flyTo(componentID: c) }
    }

    func describe(_ id: String?) {
        guard let id else { infoText = ""; return }
        var text = id
        spec.root.walk { c, _ in
            if c.id == id { text = "\(c.name)  (\(c.kind))\n\(Templates.named(spec.template)?.explain(kind: c.kind) ?? "")" }
        }
        infoText = text
    }

    func collapseAll() { expanded = []; selected = nil; infoText = ""; relayout() }

    func fly(to v: Viewpoint) { focusedViewpoint = v.name; renderer.flyTo(v) }
}

#endif
