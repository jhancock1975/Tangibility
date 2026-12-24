import SwiftUI
import Observation
import QuartzCore
import UIKit
import simd
import TangibilityEngine
import TangibilityModel
import TangibilityScene
import TangibilityStudio

enum SheetTab: String, CaseIterable, Identifiable {
    case model = "Model", inspect = "Inspect", runs = "Runs", generate = "Generate"
    var id: String { rawValue }
}

/// Thin main-actor shell over `StudioActor`: sends intents, shows snapshots, feeds the renderer.
@Observable
final class AppModel {
    static let shared = AppModel()
    let renderer = SceneRenderer()
    /// Exists only while in the room, once the camera may be used.
    private(set) var roomRenderer: SceneRenderer?
    private(set) var actor: StudioActor
    private let kernels: any Kernels

    var snap: Snapshot?
    var tab: SheetTab = .model
    var isTraining = false
    var editError: String?
    var showTemplatePicker: Bool
    var showSettings = false
    var corpusText: String
    var usingCustomCorpus: Bool

    // room mode
    private(set) var inRoom = false
    /// Kept here because most training snapshots carry no graph; reading them off `snap` made the buttons flash.
    private(set) var viewpoints: [Viewpoint] = []
    private(set) var spots: [String] = []
    private(set) var roomFocus: RoomFocus?
    private(set) var roomStatus: RoomStatus = .starting
    private(set) var turnHint: TurnHint?
    let glasses = GlassesLink()
    /// Renderers for the glasses: none, one, or left and right.
    private(set) var glassesEyes: [SceneRenderer] = []
    @ObservationIgnored lazy var tour = HallTour(model: self)
    static let roomArgument = ProcessInfo.processInfo.arguments.contains("--room")
    /// The simulator has no camera; --room stands in it with a fixed pose instead.
    var roomAvailable: Bool { RoomSession.isSupported || Self.roomArgument }

    // inference
    var prompt = "ROMEO:\n"
    var temperature: Double = 0.8 { didSet { if temperature != oldValue { temperatureChanged() } } }
    var isGenerating = false
    var streamed: [String] = []          // characters generated so far
    var streamedPrompt = ""

    // help
    let guide = Guide.bundled()
    let manualPages = Manual.load()
    var easyMode: Bool { didSet { UserDefaults.standard.set(easyMode, forKey: Self.easyKey) } }
    var activeTipOwner: UUID?          // the control whose popover is open
    var sceneTip: String?              // tip id shown as a card after tapping a scene object
    var highlightTip: String?          // tip id a demo is pointing at
    var showManual = false
    var manualRoute: ManualRoute?
    @ObservationIgnored lazy var demo = DemoPlayer(model: self)
    static let easyKey = "easyMode"

    @ObservationIgnored private var hall: SceneGraph?
    private var trainTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    private var lastSavedSpec: ModelSpec?

    init(kernels: any Kernels = AccelerateKernels()) {
        self.kernels = kernels
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--reset") { Persistence.reset(); UserDefaults.standard.removeObject(forKey: Self.easyKey) }
        easyMode = UserDefaults.standard.object(forKey: Self.easyKey) as? Bool ?? true
        let saved = Persistence.loadSpec()
        let corpus = Persistence.loadCorpus()
        corpusText = corpus
        usingCustomCorpus = FileManager.default.fileExists(atPath: Persistence.corpusURL.path)
        showTemplatePicker = saved == nil
        actor = StudioActor(corpus: corpus, kernels: kernels, spec: saved)
        renderer.onTap = { [weak self] h in self?.pick(h, fly: false) }
        glasses.onChange = { [weak self] in self?.updateGlasses() }
        renderer.onTouch = { [weak self] in self?.demo.touched() }
        renderer.onDoubleTap = { [weak self] h in self?.pick(h, fly: true) }
        Task {
            await refresh()
            await launchScript(args)
            if !showTemplatePicker { enterRoom() }   // standing in the model is the way in
        }
    }

    /// Debug/screenshot helpers: --template --train --expand=a,b --select=id --tab=Runs --focus=id
    private func launchScript(_ args: [String]) async {
        #if DEBUG
        func val(_ k: String) -> String? { args.first { $0.hasPrefix(k + "=") }.map { String($0.dropFirst(k.count + 1)) } }
        if args.contains("--template") { chooseTemplate("transformer"); while showTemplatePicker { try? await Task.sleep(for: .milliseconds(50)) }; try? await Task.sleep(for: .milliseconds(1600)) }
        for id in (val("--expand")?.split(separator: ",").map(String.init) ?? []) { publish(await actor.toggle(id)) }
        if let id = val("--select") { publish(await actor.select(id)) }
        if let n = val("--viewpoint") {
            publish(await actor.snapshot(time: renderer.clock))
            NSLog("VIEWPOINTS %@ want %@", (snap?.graph?.viewpoints.map(\.name) ?? []).description, n)
            if let v = snap?.graph?.viewpoints.first(where: { $0.name == n }) { renderer.jump(to: v) }
        }
        if let t = val("--tab"), let tab = SheetTab(rawValue: t) { self.tab = tab }
        if args.contains("--demo-runs") {
            for _ in 0..<40 { publish(await actor.trainChunk(budgetMs: 100, wantGraph: false)) }
            publish(await actor.apply(.setParam(componentID: "h.0.mlp.act", key: "fn", value: .choice("relu"))))
            for _ in 0..<40 { publish(await actor.trainChunk(budgetMs: 100, wantGraph: false)) }
            publish(await actor.snapshot(time: renderer.clock))
        }
        if args.contains("--train") { startTraining() }
        if args.contains("--demo-gen") { for _ in 0..<12 { publish(await actor.trainChunk(budgetMs: 100, wantGraph: false)) }; generate() }
        if let c = val("--cam")?.split(separator: ",").compactMap({ Float($0) }), c.count == 6 {
            renderer.camera.cancelFlight(); renderer.camera.set(position: [c[0], c[1], c[2]], target: [c[3], c[4], c[5]]); renderer.camera.apply(to: renderer.cameraEntity)
        }
        if let f = val("--focus") { try? await Task.sleep(for: .milliseconds(600)); renderer.jump(toComponent: f) }
        #endif
    }

    // MARK: publishing

    private func publish(_ s: Snapshot) {
        if let g = s.graph {
            draw(g)
            if !g.standpoints.isEmpty { spots = g.standpoints.map(\.name) }
            if !g.viewpoints.isEmpty, g.viewpoints != viewpoints { viewpoints = g.viewpoints }
        }
        snap = s
        if let e = s.error { editError = e } else if s.graph != nil || !isTraining { editError = nil }
        if s.spec != lastSavedSpec { lastSavedSpec = s.spec; Persistence.save(spec: s.spec) }
    }

    /// The hall and the city are different scenes in different views.
    private func draw(_ g: SceneGraph) {
        if g.standpoints.isEmpty { renderer.apply(g) } else { hall = g; roomRenderer?.apply(g); for e in glassesEyes { e.apply(g) } }
    }

    func refresh() async {
        publish(await actor.snapshot(time: renderer.clock))
        if let vp = snap?.graph?.viewpoints.first { renderer.jump(to: vp) }
    }

    var status: Status? { snap?.status }
    var spec: ModelSpec? { snap?.spec }

    // MARK: intents

    func chooseTemplate(_ id: String) { Task { await chooseTemplateAsync(id) } }
    func chooseTemplateAsync(_ id: String) async {
        pause()
        publish(await actor.loadTemplate(id))
        showTemplatePicker = false
        if let vp = snap?.graph?.viewpoints.first { renderer.flyTo(vp) }
        enterRoom()
    }

    // MARK: room mode

    func enterRoom() {
        guard roomAvailable, !inRoom else { return }
        stopGenerating()
        inRoom = true
        roomStatus = .starting
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            publish(await actor.setInside(true, temperature: Float(temperature)))
            // An untrained model has nothing to show on the walls yet, so let it start learning.
            if (status?.step ?? 0) == 0 { startTraining() }
            guard inRoom else { return }
            if !RoomSession.isSupported { openRoom(.simulated); applySimulatedPose(); return }
            guard await RoomSession.requestCamera() else { roomStatus = .cameraDenied; return }
            if inRoom { openRoom(.camera) }
        }
    }

    private func openRoom(_ kind: SceneRenderer.RoomKind) {
        let r = SceneRenderer(room: kind)
        r.onRoomStatus = { [weak self] s in self?.roomStatus = s }
        r.onRoomFocus = { [weak self] f in self?.roomFocus = f }
        #if DEBUG
        r.onFrameStats = { [weak self, weak r] _ in r?.followerFPS = self?.glassesEyes.map(\.fps) ?? [] }
        #endif
        r.onTurnHint = { [weak self] h in self?.turnHint = h }
        r.onTap = { [weak self] h in
            guard let self else { return }
            guard !self.isGenerating else { return }
            Task { self.publish(await self.actor.select(h.componentID)) }
        }
        r.loopPulses = !isGenerating
        if let hall { r.apply(hall) }
        roomRenderer = r
        updateGlasses()
    }

    /// Half the usual distance between a person's eyes.
    static let halfEyeGap: Float = 0.0315

    private func updateGlasses() {
        for e in glassesEyes { e.shutDown() }
        glassesEyes = []
        roomRenderer?.setGlasses(glasses.isConnected)
        guard glasses.isConnected, let r = roomRenderer else { return }
        glassesEyes = (glasses.stereo ? [-Self.halfEyeGap, Self.halfEyeGap] : [0]).map { SceneRenderer(following: r, eyeOffset: $0) }
    }

    func exitRoom() {
        tour.stop()
        stopGenerating()
        inRoom = false
        UIApplication.shared.isIdleTimerDisabled = false
        roomRenderer?.leaveRoom()
        roomRenderer = nil
        updateGlasses()
        roomFocus = nil
        turnHint = nil
        hall = nil
        Task { publish(await actor.setInside(false, temperature: Float(temperature))) }
    }

    /// --room-yaw=90 turns the simulated phone right by that many degrees after the model is placed, and
    /// --room-pitch=-20 tilts it down;
    /// --room-spot=Input picks where to stand.
    private func applySimulatedPose() {
        func val(_ k: String) -> String? {
            ProcessInfo.processInfo.arguments.first { $0.hasPrefix(k + "=") }.map { String($0.dropFirst(k.count + 1)) }
        }
        Task {
            while roomRenderer?.room?.placement == nil { guard inRoom else { return }; try? await Task.sleep(for: .milliseconds(50)) }
            if ProcessInfo.processInfo.arguments.contains("--room-write") { try? await Task.sleep(for: .seconds(2)); generate() }
            if let n = val("--room-tour").flatMap(Int.init) { tour.start(at: n) }
            if let s = val("--room-spot") { roomRenderer?.stand(at: s) }
            let deg = val("--room-yaw").flatMap(Float.init) ?? 0, tilt = val("--room-pitch").flatMap(Float.init) ?? 0
            guard deg != 0 || tilt != 0 else { return }
            roomRenderer?.room?.session.simulatedPose = simd_float4x4(simd_quatf(angle: -deg * .pi / 180, axis: [0, 1, 0]) * simd_quatf(angle: tilt * .pi / 180, axis: [1, 0, 0]))
        }
    }

    func edit(_ e: SpecEdit) { Task { await editAsync(e) } }
    func editAsync(_ e: SpecEdit) async {
        pause()
        publish(await actor.apply(e))
    }

    func setMode(_ m: AppMode) { Task { await setModeAsync(m) } }
    func setModeAsync(_ m: AppMode) async {
        if m == .architecture { pause() }
        renderer.loopPulses = m != .inference
        if m == .inference { tab = .generate }
        publish(await actor.setMode(m))
    }

    func select(_ id: String?) { Task { await selectAsync(id) } }
    func selectAsync(_ id: String?) async {
        publish(await actor.select(id))
        if id != nil { tab = .inspect }
    }

    /// Restores a spec saved before a demo edited the architecture.
    func restoreSpec(_ s: ModelSpec) async {
        pause()
        publish(await actor.setSpec(s))
    }

    // MARK: help

    func showTip(owner: UUID?) { activeTipOwner = owner }

    func openManual(link: String?) {
        activeTipOwner = nil; sceneTip = nil
        manualRoute = link.flatMap { Manual.route(for: $0, from: nil, pages: manualPages) }
        Task { try? await Task.sleep(for: .milliseconds(250)); showManual = true }
    }
    func toggle(_ id: String) { Task { publish(await actor.toggle(id)) } }

    func pick(_ h: SceneHit, fly: Bool) {
        Task {
            publish(await actor.pick(component: h.componentID, drill: h.drillTarget))
            if h.componentID != nil { tab = .inspect }
            if easyMode, let c = h.componentID, let kind = spec?.root.find(c)?.kind, guide.tips["kind." + kind] != nil {
                sceneTip = "kind." + kind
            } else { sceneTip = nil }
            if fly, let c = h.drillTarget ?? h.componentID { renderer.flyTo(componentID: c) }
        }
    }

    func flyTo(_ id: String) { renderer.flyTo(componentID: id) }
    func fly(to v: Viewpoint) { if let r = roomRenderer { r.stand(at: v.name) } else { renderer.flyTo(v) } }

    // MARK: training

    func startTraining() {
        guard !isTraining, !isGenerating else { return }
        isTraining = true
        editError = nil
        renderer.loopPulses = true
        roomRenderer?.loopPulses = true
        trainTask = Task { [weak self] in
            guard let self else { return }
            _ = await actor.setMode(.training)
            var lastGraph = 0.0
            while !Task.isCancelled {
                let now = CACurrentMediaTime()
                let wantGraph = now - lastGraph >= 0.25
                let s = await actor.trainChunk(wantGraph: wantGraph)
                if wantGraph { lastGraph = now }
                publish(s)
                if s.error != nil { isTraining = false; break }
            }
        }
    }

    func pause() {
        isTraining = false
        trainTask?.cancel(); trainTask = nil
    }

    func step() {
        pause()
        Task { publish(await actor.step()) }
    }

    func resetRun() {
        pause()
        Task { publish(await actor.reset()) }
    }

    func removeRun(_ id: String) { Task { publish(await actor.removeRun(id)) } }

    // MARK: inference

    private var mailbox: InferenceMailbox?

    func generate(maxNewTokens: Int = 160) {
        guard !isGenerating else { return }
        pause()
        isGenerating = true
        streamed = []
        streamedPrompt = prompt
        renderer.loopPulses = false
        roomRenderer?.loopPulses = false
        let box = InferenceMailbox(temperature: Float(temperature))
        mailbox = box
        let r = roomRenderer ?? renderer
        // In the hall each letter has to fly back to the start and through again before the next.
        let delay = roomRenderer == nil ? 0.45 : 5.8
        let prompt = self.prompt
        let t0 = r.clock, w0 = Date()
        let clock: @Sendable () -> Double = { t0 + Date().timeIntervalSince(w0) }
        Task { [weak self] in
            guard let self else { return }
            // Poll the mailbox while the actor generates.
            let poller = Task { [weak self] in
                while true {
                    guard let self else { return }
                    for item in box.takeAll() {
                        if let t = item.token { streamed.append(Self.undisplay(t)) }
                        draw(item.graph)
                    }
                    if box.isFinished { break }
                    try? await Task.sleep(for: .milliseconds(60))
                }
            }
            let s = await actor.generate(prompt: prompt, maxNewTokens: maxNewTokens, delay: delay,
                                         clock: clock, mailbox: box)
            await poller.value
            for item in box.takeAll() { draw(item.graph) }
            isGenerating = false
            snap = s
        }
    }

    func stopGenerating() { mailbox?.stop() }

    /// Writing uses it from the next letter on. While learning, the hall's chances are redrawn with it.
    private func temperatureChanged() {
        mailbox?.temperature = Float(temperature)
        guard inRoom, !isGenerating, previewTask == nil else { return }
        previewTask = Task {
            var shown: Double?
            while shown != temperature, inRoom, !isGenerating {     // only the latest value matters while dragging
                let t = temperature
                publish(await actor.preview(temperature: Float(t), time: (roomRenderer ?? renderer).clock))
                shown = t
            }
            previewTask = nil
        }
    }

    static func undisplay(_ t: String) -> String { t == "\\n" ? "\n" : (t == "_" ? " " : t) }

    // MARK: corpus and files

    func setCorpus(_ text: String?) {
        pause()
        let c = text ?? Persistence.bundledCorpus()
        Persistence.save(corpus: text)
        corpusText = c; usingCustomCorpus = text != nil
        Task { publish(await actor.setCorpus(c)) }
    }

    func importSpec(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(ModelSpec.self, from: d) else {
            editError = "That file is not a model spec."; return
        }
        pause()
        Task { publish(await actor.setSpec(s)) }
    }
}
