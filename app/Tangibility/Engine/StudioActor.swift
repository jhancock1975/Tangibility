import Foundation
import TangibilityEngine
import TangibilityModel
import TangibilityScene
import TangibilityStudio

/// Everything the UI needs after an intent, as plain values.
nonisolated struct Snapshot: Sendable {
    var status: Status
    var outline: [OutlineRow]
    var inspector: Inspector?
    var runs: [RunSummary]
    var graph: SceneGraph?
    var spec: ModelSpec
    var error: String?
    var millisPerStep: Double?
}

/// Carries letters from the actor to the UI while writing, and the temperature the other way.
nonisolated final class InferenceMailbox: @unchecked Sendable {
    nonisolated struct Item: Sendable { var token: String?; var finalText: String?; var graph: SceneGraph }
    private let lock = NSLock()
    private var items: [Item] = []
    private var stopFlag = false
    private var finished = false
    private var _temperature: Float
    init(temperature: Float = 0.8) { _temperature = temperature }
    var temperature: Float {
        get { lock.lock(); defer { lock.unlock() }; return _temperature }
        set { lock.lock(); _temperature = newValue; lock.unlock() }
    }
    func put(_ i: Item) { lock.lock(); items.append(i); lock.unlock() }
    func takeAll() -> [Item] { lock.lock(); defer { lock.unlock() }; let i = items; items = []; return i }
    func stop() { lock.lock(); stopFlag = true; lock.unlock() }
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return stopFlag }
    func finish() { lock.lock(); finished = true; lock.unlock() }
    var isFinished: Bool { lock.lock(); defer { lock.unlock() }; return finished }
}

/// Studio is not thread-safe; this actor is its only owner.
actor StudioActor {
    private let studio: Studio
    private var chunk = 1
    private(set) var lastMillisPerStep: Double?

    init(corpus: String, kernels: any Kernels, spec: ModelSpec? = nil) {
        let s = Studio(corpus: corpus, kernels: kernels)
        if let spec { try? s.setSpec(spec) }
        studio = s
    }

    func snapshot(time: Double = 0, graph: Bool = true, error: String? = nil) -> Snapshot {
        let sel = studio.view.selected
        return Snapshot(status: studio.status(), outline: studio.outline(),
                        inspector: sel.flatMap { studio.inspector(for: $0) },
                        runs: studio.compareRuns(), graph: graph ? studio.scene(time: time) : nil,
                        spec: studio.spec, error: error, millisPerStep: lastMillisPerStep)
    }

    // MARK: intents

    func apply(_ edit: SpecEdit) -> Snapshot {
        do { try studio.apply(edit); return snapshot() } catch { return snapshot(error: Self.message(error)) }
    }
    func setSpec(_ spec: ModelSpec) -> Snapshot {
        do { try studio.setSpec(spec); studio.resetRun(); return snapshot() } catch { return snapshot(error: Self.message(error)) }
    }
    func loadTemplate(_ id: String) -> Snapshot {
        do { try studio.loadTemplate(id); return snapshot() } catch { return snapshot(error: Self.message(error)) }
    }
    func pick(component: String?, drill: String?) -> Snapshot { studio.pick(componentID: component, drillTarget: drill); return snapshot() }
    func select(_ id: String?) -> Snapshot { studio.select(id); return snapshot() }
    func toggle(_ id: String) -> Snapshot { studio.toggleExpanded(id); return snapshot() }
    func setMode(_ m: AppMode) -> Snapshot { studio.setMode(m); return snapshot() }
    func setInside(_ on: Bool, temperature: Float) -> Snapshot {
        studio.setInside(on); studio.previewTemperature = on ? temperature : nil; return snapshot()
    }
    func preview(temperature: Float, time: Double) -> Snapshot { studio.previewTemperature = temperature; return snapshot(time: time) }
    func reset() -> Snapshot { studio.resetRun(); return snapshot() }
    func removeRun(_ id: String) -> Snapshot { studio.removeRun(id); return snapshot() }
    func setCorpus(_ text: String) -> Snapshot { studio.corpus = text; studio.resetRun(); return snapshot() }
    func exportSpec() -> Data? {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? e.encode(studio.spec)
    }

    // MARK: training

    /// Trains for about `budgetMs`, adapting the step count; returns a snapshot (with a scene when asked).
    func trainChunk(budgetMs: Double = 150, wantGraph: Bool, time: Double = 0) -> Snapshot {
        let t0 = DispatchTime.now().uptimeNanoseconds
        do {
            try studio.train(steps: chunk)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
            let per = ms / Double(chunk)
            lastMillisPerStep = per
            chunk = max(1, min(256, Int(budgetMs / max(per, 0.05))))
            return snapshot(time: time, graph: wantGraph)
        } catch {
            return snapshot(time: time, graph: false, error: Self.message(error))
        }
    }

    func step(time: Double = 0) -> Snapshot {
        do { try studio.train(steps: 1); return snapshot(time: time) } catch { return snapshot(error: Self.message(error)) }
    }

    // MARK: inference

    /// Streams tokens into `mailbox`, paced by `delay` so pulses can animate. Blocks the actor until done.
    func generate(prompt: String, maxNewTokens: Int, delay: Double,
                  clock: @escaping @Sendable () -> Double, mailbox: InferenceMailbox) -> Snapshot {
        studio.setMode(.inference)
        var produced = 0
        var err: String?
        do {
            let full = try studio.generate(prompt: prompt, maxNewTokens: maxNewTokens, temperature: mailbox.temperature) { f in
                produced += 1
                let g = studio.scene(time: clock())
                mailbox.put(.init(token: f.tokens.last, finalText: nil, graph: g))
                var left = delay
                while left > 0, !mailbox.stopped { Thread.sleep(forTimeInterval: min(left, 0.1)); left -= 0.1 }
                return !mailbox.stopped
            }
            mailbox.put(.init(token: nil, finalText: full, graph: studio.scene(time: clock())))
        } catch { err = Self.message(error) }
        mailbox.finish()
        return snapshot(graph: false, error: err)
    }

    static func message(_ e: Error) -> String {
        if let i = e as? SpecIssue { return i.message }
        return "\(e)"
    }
}
