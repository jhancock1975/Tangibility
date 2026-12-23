// The app's brain, shared by the iPhone app and the Chrome build.
// Both UIs are thin: they show what Studio exposes and send it intents.
// Not thread-safe: the iPhone runs it on one actor, the web in one Worker.

import TangibilityEngine
import TangibilityModel
import TangibilityScene

public struct OutlineRow: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var kind: String
    public var depth: Int
    public var hasChildren: Bool
    public var expanded: Bool
    public var selected: Bool
    public var issue: String?
}

public struct ParamField: Codable, Hashable, Sendable {
    public var def: ParamDef
    public var value: ParamValue
}

public struct Inspector: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var kind: String
    public var explanation: String
    public var fields: [ParamField]
    public var structuralEdits: [StructuralEdit]
    public var gradNorm: Float?
    /// Mean |activation| and the fraction of exact zeros (dead units) of this
    /// component's output in the latest frame, if it has one.
    public var meanAbsActivation: Float?
    public var zeroFraction: Float?
    public var issues: [String]
}

public struct RunSummary: Codable, Hashable, Sendable {
    public var id: String
    public var label: String
    public var parameterCount: Int
    public var steps: Int
    public var lastTrainLoss: Float?
    public var bestValLoss: Float?
    /// Human-readable differences from the baseline (first) run's spec.
    public var changes: [String]
    public var isCurrent: Bool
    public var trainLoss: [LossPoint]
    public var valLoss: [LossPoint]
    public var lastSample: String?
}

public struct Status: Codable, Hashable, Sendable {
    public var mode: AppMode
    public var templateID: String
    public var templateTitle: String
    public var parameterCount: Int?
    public var step: Int
    public var loss: Float?
    public var valLoss: Float?
    public var tokensPerSecond: Float?
    public var specChangedSinceRun: Bool
    public var errors: [String]
    public var warnings: [String]
}

public final class Studio {
    public private(set) var spec: ModelSpec
    public var view = ViewState()
    public var corpus: String
    public var trainConfig = TrainConfig()
    public private(set) var latestFrame: Frame?
    /// While training, show the next-character chances as they would be when writing at this temperature.
    public var previewTemperature: Float? { didSet { preview() } }
    public private(set) var runs: [RunRecord] = []

    private var template: any ModelTemplate
    private let kernels: any Kernels
    private var session: TrainingSession?
    private var sessionSpec: ModelSpec?
    private var runCounter = 0

    public init(corpus: String, templateID: String = "transformer", kernels: any Kernels = PortableKernels()) {
        let t = Templates.named(templateID) ?? TransformerTemplate()
        template = t
        spec = t.makeDefault()
        self.corpus = corpus
        self.kernels = kernels
    }

    // MARK: Templates and editing

    public static var templates: [(id: String, title: String, summary: String)] {
        Templates.all.map { ($0.id, $0.title, $0.summary) }
    }

    public func loadTemplate(_ id: String) throws {
        guard let t = Templates.named(id) else { throw SpecIssue(.error, "No template \(id).") }
        template = t
        spec = t.makeDefault()
        view.expanded = []; view.selected = nil
        dropSession()
    }

    public func apply(_ edit: SpecEdit) throws {
        spec = try template.apply(edit, to: spec)
        // Keep expansion/selection only for ids that still exist.
        view.expanded = view.expanded.filter { spec.root.find($0) != nil }
        if let s = view.selected, spec.root.find(s) == nil { view.selected = nil }
    }

    public func setSpec(_ new: ModelSpec) throws {
        guard let t = Templates.named(new.template) else { throw SpecIssue(.error, "No template \(new.template).") }
        if let err = t.validate(new).first(where: { $0.severity == .error }) { throw err }
        template = t; spec = new
        view.expanded = []; view.selected = nil
    }

    public var issues: [SpecIssue] { template.validate(spec) }

    public var specChangedSinceRun: Bool { sessionSpec != nil && sessionSpec != spec }

    public func outline() -> [OutlineRow] {
        let issues = self.issues
        var rows: [OutlineRow] = []
        func add(_ c: Component, _ depth: Int) {
            let open = view.expanded.contains(c.id) || c.id == spec.root.id
            rows.append(OutlineRow(id: c.id, name: c.name, kind: c.kind, depth: depth,
                                   hasChildren: !c.children.isEmpty, expanded: open,
                                   selected: view.selected == c.id,
                                   issue: issues.first { $0.componentID == c.id }?.message))
            if open { for ch in c.children { add(ch, depth + 1) } }
        }
        add(spec.root, 0)
        return rows
    }

    public func inspector(for id: String) -> Inspector? {
        guard let c = spec.root.find(id) else { return nil }
        // Stats from an older architecture would describe the wrong component.
        let frame = (sessionSpec == spec) ? latestFrame : nil
        let act = frame?.activations[id]
        var meanAbs: Float?, zeros: Float?
        if let a = act, !a.data.isEmpty {
            meanAbs = a.data.reduce(0) { $0 + abs($1) } / Float(a.data.count)
            zeros = Float(a.data.filter { $0 == 0 }.count) / Float(a.data.count)
        }
        return Inspector(
            id: c.id, name: c.name, kind: c.kind, explanation: template.explain(kind: c.kind),
            fields: template.paramDefs(forKind: c.kind).map { ParamField(def: $0, value: c.params[$0.key] ?? $0.defaultValue) },
            structuralEdits: template.structuralEdits(for: c, in: spec).sorted { $0.rawValue < $1.rawValue },
            gradNorm: gradNorm(of: c), meanAbsActivation: meanAbs, zeroFraction: zeros,
            issues: issues.filter { $0.componentID == c.id }.map(\.message))
    }

    /// A component's own gradient norm, or for a group (MLP, block, ...) the
    /// combined norm of its parts: sqrt of the sum of their squares.
    func gradNorm(of c: Component) -> Float? {
        guard sessionSpec == spec, let g = latestFrame?.gradNorms, !g.isEmpty else { return nil }
        if let own = g[c.id] { return own }
        var sum: Float = 0, any = false
        c.walk { d, _ in if d.id != c.id, let v = g[d.id] { sum += v * v; any = true } }
        return any ? sum.squareRoot() : nil
    }

    // MARK: View

    public func setMode(_ m: AppMode) { view.mode = m }
    public func setInside(_ on: Bool) { view.inside = on }
    public func select(_ id: String?) { view.selected = id }
    public func toggleExpanded(_ id: String) {
        if view.expanded.contains(id) { view.expanded.remove(id) } else { view.expanded.insert(id) }
    }
    /// A tap/click in the 3D scene: select it, and open it if it can be opened.
    public func pick(componentID: String?, drillTarget: String?) {
        view.selected = componentID
        if let d = drillTarget { view.expanded.insert(d) }
        // Open the outline down to what was picked.
        if let id = componentID ?? drillTarget {
            var parts = id.split(separator: ".").map(String.init)
            while parts.count > 1 { parts.removeLast(); let a = parts.joined(separator: "."); if spec.root.find(a) != nil { view.expanded.insert(a) } }
        }
    }

    public func scene(time: Double) -> SceneGraph {
        view.time = time
        // Don't draw a frame from an older architecture onto the current one.
        let frame = (sessionSpec == spec) ? latestFrame : nil
        return SceneLayout.layout(spec: spec, frame: frame, view: view)
    }

    // MARK: Training

    /// Starts a fresh run of the current spec (keeps earlier runs for comparison).
    public func startRun(label: String? = nil) throws {
        if let err = issues.first(where: { $0.severity == .error }) { throw err }
        var cfg = trainConfig
        cfg.seed = trainConfig.seed   // same seed across runs: differences come from the architecture
        let s = try TrainingSession(spec: spec, corpus: corpus, config: cfg, kernels: kernels)
        runCounter += 1
        s.record.id = "run-\(runCounter)"
        s.record.label = label ?? (runs.isEmpty ? "Baseline" : "Run \(runCounter)")
        session = s
        sessionSpec = spec
        runs.append(s.record)
        latestFrame = s.captureFrame()
        preview()
    }

    private func preview() {
        guard latestFrame?.phase == .training, let s = latestFrame?.nextScores else { return }
        latestFrame?.nextScores = TrainingSession.rescored(s, temperature: previewTemperature ?? 1, topK: previewTemperature == nil ? nil : 20)
    }

    public var hasSession: Bool { session != nil }

    /// Runs up to `steps` optimizer steps, then captures a frame. Starts a run
    /// if none exists or the spec changed. Returns the latest frame.
    @discardableResult
    public func train(steps: Int) throws -> Frame {
        if session == nil || specChangedSinceRun { try startRun() }
        let s = session!
        for _ in 0..<max(1, steps) { s.trainStep() }
        let f = s.captureFrame()
        latestFrame = f
        preview()
        syncRecord()
        if view.mode == .architecture { view.mode = .training }
        return latestFrame ?? f
    }

    /// Generates text; calls `onToken` with each inference frame (return false to stop).
    @discardableResult
    public func generate(prompt: String, maxNewTokens: Int, temperature: @autoclosure () -> Float = 0.8,
                         onToken: (Frame) -> Bool) throws -> String {
        if session == nil || specChangedSinceRun { try startRun() }
        view.mode = .inference
        let text = session!.generate(prompt: prompt, maxNewTokens: maxNewTokens, temperature: temperature()) { f in
            latestFrame = f
            return onToken(f)
        }
        syncRecord()
        return text
    }

    public func resetRun() { dropSession() }

    private func dropSession() {
        session = nil; sessionSpec = nil; latestFrame = nil
    }

    private func syncRecord() {
        guard let s = session, let i = runs.firstIndex(where: { $0.id == s.record.id }) else { return }
        runs[i] = s.record
    }

    public func status() -> Status {
        let iss = issues
        return Status(mode: view.mode, templateID: template.id, templateTitle: template.title,
                      parameterCount: session?.parameterCount, step: session?.step ?? 0,
                      loss: latestFrame?.loss, valLoss: latestFrame?.valLoss,
                      tokensPerSecond: latestFrame?.tokensPerSecond,
                      specChangedSinceRun: specChangedSinceRun,
                      errors: iss.filter { $0.severity == .error }.map(\.message),
                      warnings: iss.filter { $0.severity == .warning }.map(\.message))
    }

    // MARK: Comparing runs (architecture mode)

    public func compareRuns() -> [RunSummary] {
        let base = runs.first?.spec
        return runs.map { r in
            RunSummary(id: r.id, label: r.label, parameterCount: r.parameterCount,
                       steps: r.trainLoss.last?.step ?? 0, lastTrainLoss: r.trainLoss.last?.loss,
                       bestValLoss: r.valLoss.map(\.loss).min(),
                       changes: base.map { Self.differences(from: $0, to: r.spec) } ?? [],
                       isCurrent: r.id == session?.record.id,
                       trainLoss: r.trainLoss, valLoss: r.valLoss, lastSample: r.samples.last)
        }
    }

    public func removeRun(_ id: String) {
        runs.removeAll { $0.id == id }
        if session?.record.id == id { dropSession() }
    }

    /// "Block 2 › MLP › Activation: Function gelu → relu", "Blocks: 4 → 6".
    public static func differences(from a: ModelSpec, to b: ModelSpec) -> [String] {
        guard a.template == b.template, let t = Templates.named(a.template) else { return ["Different template"] }
        var out: [String] = []
        let ka = a.root.children.filter { $0.kind == "block" }.count
        let kb = b.root.children.filter { $0.kind == "block" }.count
        if ka != kb { out.append("Blocks: \(ka) → \(kb)") }
        func names(_ root: Component) -> [String: (path: String, c: Component)] {
            var m: [String: (String, Component)] = [:]
            func go(_ c: Component, _ path: String) {
                let p = c.id == root.id ? c.name : (path.isEmpty ? c.name : path + " › " + c.name)
                m[c.id] = (p, c)
                for ch in c.children { go(ch, c.id == root.id ? "" : p) }
            }
            go(root, "")
            return m
        }
        let na = names(a.root), nb = names(b.root)
        for (id, (path, cb)) in nb.sorted(by: { $0.key < $1.key }) {
            guard let ca = na[id]?.c else { continue }
            for def in t.paramDefs(forKind: cb.kind) {
                let va = ca.params[def.key] ?? def.defaultValue, vb = cb.params[def.key] ?? def.defaultValue
                if va != vb { out.append("\(path): \(def.label) \(va) → \(vb)") }
            }
        }
        return out
    }
}
