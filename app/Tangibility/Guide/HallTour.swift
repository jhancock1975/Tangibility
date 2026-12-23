import Foundation
import Observation

/// Which way to turn to see something.
enum TurnHint: Equatable {
    case ahead, left, right, behind, up, down
    var text: String? {
        switch self {
        case .ahead: nil
        case .left: "Turn left"
        case .right: "Turn right"
        case .behind: "Turn around"
        case .up: "Look up"
        case .down: "Look down"
        }
    }
    var symbol: String {
        switch self {
        case .ahead: "checkmark"
        case .left: "arrow.turn.up.left"
        case .right: "arrow.turn.up.right"
        case .behind: "arrow.uturn.down"
        case .up: "arrow.up"
        case .down: "arrow.down"
        }
    }
}

/// The guided tour of the hall: walks the person from stop to stop, says which way to turn, and talks.
/// It never turns the view itself.
@Observable
final class HallTour {
    private(set) var isActive = false
    private(set) var isPaused = false
    private(set) var index = 0
    private(set) var steps: [Guide.HallStep] = []
    var step: Guide.HallStep? { isActive && steps.indices.contains(index) ? steps[index] : nil }
    var muted = false { didSet { speaker.muted = muted; if muted, isActive { speaker.cancel() } } }

    /// How long to wait for the person to turn before talking anyway.
    static let patience = 8.0

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private var stepTask: Task<Void, Never>?
    @ObservationIgnored private var jump: Int?
    @ObservationIgnored private var wrote = false

    init(model: AppModel) {
        self.model = model
        if ProcessInfo.processInfo.arguments.contains("--mute-demo") { muted = true; speaker.muted = true }
    }

    func start(at first: Int = 0) {
        guard let model, model.roomRenderer != nil else { return }
        stop()
        steps = (model.guide.hallTour?.steps ?? []).filter { model.spots.contains($0.stop) }
        guard steps.indices.contains(first) else { return }
        index = first; isActive = true; isPaused = false; wrote = false
        runner = Task { [weak self] in
            while let self, !Task.isCancelled, self.steps.indices.contains(self.index) {
                let t = Task { await self.run(self.steps[self.index]) }
                self.stepTask = t
                await t.value
                guard !Task.isCancelled else { return }
                let next = self.jump ?? self.index + 1
                self.jump = nil
                if self.steps.indices.contains(next) { self.index = next } else { break }
            }
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    func stop() {
        guard isActive else { return }
        runner?.cancel(); stepTask?.cancel()
        finish()
    }

    func togglePause() {
        guard isActive else { return }
        isPaused.toggle()
        isPaused ? speaker.pause() : speaker.resume()
    }

    func go(_ by: Int) {
        guard isActive else { return }
        jump = max(0, index + by)
        isPaused = false
        speaker.cancel()
        stepTask?.cancel()
    }

    private func finish() {
        isActive = false; isPaused = false
        runner = nil; stepTask = nil; jump = nil
        speaker.cancel(); speaker.deactivate()
        model?.roomRenderer?.tourTarget = nil
        if wrote { wrote = false; model?.stopGenerating() }
    }

    private func run(_ s: Guide.HallStep) async {
        guard let model, let r = model.roomRenderer else { return }
        r.tourTarget = s.look
        if r.stand(at: s.stop) { await wait(1.4) }
        await perform(s.action)
        if s.look != nil {      // let them turn first
            var left = Self.patience
            while left > 0, !Task.isCancelled, model.turnHint != .ahead { await wait(0.1); left -= 0.1 }
        }
        guard !Task.isCancelled else { return }
        _ = await speaker.speak(s.say)
        await wait(s.hold)
    }

    private func perform(_ action: String?) async {
        guard let model, !Task.isCancelled else { return }
        if action == "write", !model.isGenerating {
            wrote = true
            model.generate()
        } else if action != "write", wrote || action == "learn" {   // also when stepping back from the writing step
            wrote = false
            model.stopGenerating()
            while model.isGenerating, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            if !Task.isCancelled { model.startTraining() }
        }
    }

    /// Seconds of unpaused time.
    private func wait(_ seconds: Double) async {
        var left = seconds
        while left > 0 || isPaused, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            if !isPaused { left -= 0.1 }
        }
    }
}
