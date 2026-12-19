import SwiftUI
import AVFoundation
import TangibilityModel

/// Speaks one utterance at a time and reports when it is done. Callbacks for an utterance that was
/// replaced or cancelled are dropped by identity.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var current: ObjectIdentifier?
    private var continuation: CheckedContinuation<Bool, Never>?
    private var watchdog: Task<Void, Never>?
    var muted = false

    override init() { super.init(); synth.delegate = self }

    /// Returns true if the narration ran to its end (or its reading time elapsed when muted).
    func speak(_ text: String) async -> Bool {
        cancel()
        let reading = max(2.0, Double(text.count) * 0.065)
        if muted || ProcessInfo.processInfo.arguments.contains("--no-speech") {
            return await wait(reading) { }
        }
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.95
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
        return await wait(reading * 2.5 + 5) {
            self.current = ObjectIdentifier(u)
            self.synth.speak(u)
        }
    }

    private func wait(_ timeout: Double, start: () -> Void) async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            continuation = c
            start()
            watchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                while self?.synth.isPaused == true, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                guard !Task.isCancelled else { return }
                self?.finish(true)
            }
        }
    }

    private func finish(_ ok: Bool) {
        watchdog?.cancel(); watchdog = nil
        current = nil
        let c = continuation; continuation = nil
        c?.resume(returning: ok)
    }

    func pause() { if synth.isSpeaking { synth.pauseSpeaking(at: .word) } }
    func resume() { if synth.isPaused { synth.continueSpeaking() } }

    func cancel() {
        current = nil
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
        finish(false)
    }

    func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u)
        Task { @MainActor in if self.current == id { self.finish(true) } }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u)
        Task { @MainActor in if self.current == id { self.finish(false) } }
    }
}

/// Plays a guide demo: narration, camera, highlight and real actions through AppModel.
@MainActor @Observable
final class DemoPlayer {
    enum State { case idle, playing, paused }

    private(set) var state: State = .idle
    private(set) var title = ""
    private(set) var caption = ""
    private(set) var stepIndex = 0
    private(set) var stepCount = 0
    var muted = false {
        didSet { speaker.muted = muted; if muted, state != .idle { speaker.cancel() } }
    }
    var isActive: Bool { state != .idle }

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private var stepTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var savedSpec: ModelSpec?

    init(model: AppModel) {
        self.model = model
        if ProcessInfo.processInfo.arguments.contains("--mute-demo") { muted = true; speaker.muted = true }
    }

    /// Demos in the order the button lists them: the current view's first.
    func available(current: AppMode?) -> [(key: String, demo: Guide.Demo)] {
        guard let g = model?.guide else { return [] }
        var keys = Guide.demoOrder.filter { g.demos[$0] != nil }
        keys += g.demos.keys.filter { !Guide.demoOrder.contains($0) }.sorted()
        if let c = current?.rawValue, let i = keys.firstIndex(of: c) { keys.insert(keys.remove(at: i), at: 0) }
        return keys.compactMap { k in g.demos[k].map { (k, $0) } }
    }

    func play(_ key: String) {
        guard let model, let demo = model.guide.demos[key], !demo.steps.isEmpty else { return }
        stop()
        generation += 1
        let gen = generation
        title = demo.title; stepCount = demo.steps.count; stepIndex = 0
        state = .playing
        model.activeTipOwner = nil; model.sceneTip = nil
        if demo.steps.contains(where: { $0.action?.changesArchitecture == true }) { savedSpec = model.spec }
        runner = Task { [weak self] in
            guard let self else { return }
            for (i, step) in demo.steps.enumerated() {
                guard gen == generation, !Task.isCancelled else { return }
                stepIndex = i
                let t = Task { await self.run(step, gen: gen) }
                stepTask = t
                await t.value
                self.model?.highlightTip = nil
            }
            guard gen == generation, !Task.isCancelled else { return }
            finish(restore: true)
        }
    }

    func togglePause() {
        switch state {
        case .playing: state = .paused; speaker.pause()
        case .paused: state = .playing; speaker.resume()
        case .idle: break
        }
    }

    /// Skip to the next step (or end after the last one).
    func next() {
        guard state != .idle else { return }
        if state == .paused { state = .playing }
        speaker.cancel()
        stepTask?.cancel()
    }

    func stop() { if state != .idle { finish(restore: true) } }

    /// The person touched the scene: hold the demo where it is.
    func touched() { if state == .playing { togglePause() } }

    private func finish(restore: Bool) {
        generation += 1
        runner?.cancel(); runner = nil
        stepTask?.cancel(); stepTask = nil
        speaker.cancel(); speaker.deactivate()
        state = .idle; caption = ""
        guard let model else { return }
        model.highlightTip = nil
        model.pause()
        if restore, let s = savedSpec, s != model.spec { Task { await model.restoreSpec(s) } }
        savedSpec = nil
    }

    // MARK: steps

    private func live(_ gen: Int) -> Bool { gen == generation && !Task.isCancelled }

    private func run(_ step: Guide.Step, gen: Int) async {
        guard let model else { return }
        caption = step.say
        model.highlightTip = step.highlight
        reveal(step.highlight)
        if let cam = step.camera, let v = model.snap?.graph?.viewpoints.first(where: { $0.name == cam }) { model.fly(to: v) }

        async let said: Bool = speaker.speak(step.say)
        if let a = step.action { await perform(a, gen: gen) }
        _ = await said
        guard live(gen) else { return }
        await sleepActive(step.hold, gen: gen)
        model.highlightTip = nil
    }

    /// Opens the sheet tab that holds the highlighted control.
    private func reveal(_ id: String?) {
        guard let model, let id else { return }
        if id.hasPrefix("param.") || id == "panel.inspector" { model.tab = .inspect }
        else if id.hasPrefix("kind.") || id == "panel.model" || id == "control.blocks" { model.tab = .model }
        else if id == "panel.runs" || id == "panel.loss" { model.tab = .runs }
        else if id.hasPrefix("generate.") || id == "panel.generate" { model.tab = .generate }
    }

    private func waitWhilePaused(gen: Int) async {
        while state == .paused, live(gen) { try? await Task.sleep(for: .milliseconds(100)) }
    }

    private func sleepActive(_ seconds: Double, gen: Int) async {
        var left = seconds
        while left > 0, live(gen) {
            await waitWhilePaused(gen: gen)
            try? await Task.sleep(for: .milliseconds(100))
            if state == .playing { left -= 0.1 }
        }
        await waitWhilePaused(gen: gen)
    }

    private func perform(_ a: DemoAction, gen: Int) async {
        guard let model else { return }
        switch a {
        case .mode(let m): await model.setModeAsync(m)
        case .select(let id): await model.selectAsync(id)
        case .edit(let e): await model.editAsync(e)
        case .loadTemplate(let id): await model.chooseTemplateAsync(id)
        case .generate(let prompt, let tokens):
            await model.setModeAsync(.inference)
            model.prompt = prompt
            model.generate(maxNewTokens: tokens)
            while model.isGenerating, live(gen) { try? await Task.sleep(for: .milliseconds(100)) }
            if !live(gen) { model.stopGenerating() }
        case .train(let n):
            await model.setModeAsync(.training)
            var base = model.status?.step ?? 0
            model.startTraining()
            while live(gen) {
                try? await Task.sleep(for: .milliseconds(100))
                if state == .paused {
                    model.pause()
                    await waitWhilePaused(gen: gen)
                    if live(gen) { model.startTraining() }
                    continue
                }
                let s = model.status?.step ?? 0
                if s < base { base = s }          // run was reset under us
                if s - base >= n || !model.isTraining { break }
            }
            model.pause()
        }
    }
}
