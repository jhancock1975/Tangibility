import SwiftUI
import TangibilityModel
import TangibilityStudio

struct RootView: View {
    @State var model = AppModel.shared
    @State private var sheetShown = true
    @State private var detent: PresentationDetent = {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        if a.contains("--detent=large") { return .large }
        if a.contains("--detent=medium") { return .medium }
        #endif
        return .height(150)
    }()

    var body: some View {
        ZStack {
            if !model.inRoom {
                SceneContainer(renderer: model.renderer).ignoresSafeArea()
            } else if let r = model.roomRenderer {
                SceneContainer(renderer: r).ignoresSafeArea()
                if model.glasses.isConnected { Color(white: 0.08).ignoresSafeArea() }   // the hall is on the glasses
            }
            if model.inRoom { RoomOverlay(model: model) } else { VStack(spacing: 8) {
                TopBar(model: model)
                if let e = model.editError { ErrorBanner(text: e) }
                SceneTipCard()
                Spacer()
                if model.demo.isActive { DemoCaptionBar(demo: model.demo) }
                if model.roomAvailable {
                    Button { model.enterRoom() } label: { Label("Walk inside", systemImage: "figure.walk").font(.headline).padding(.horizontal, 8) }
                        .buttonStyle(.glassProminent).controlSize(.large).accessibilityIdentifier("roomButton")
                }
                ViewpointBar(model: model).padding(.bottom, 160)
            }
            .padding(.horizontal, 10) }
            if model.showTemplatePicker {
                TemplatePicker(model: model).transition(.opacity)
            }
        }
        .background(Color.black)
        .background { GlassesRegistration().accessibilityHidden(true) }
        .animation(.easeInOut(duration: 0.3), value: model.showTemplatePicker)
        .sheet(isPresented: Binding(get: { sheetShown && !model.inRoom && !model.showTemplatePicker }, set: { sheetShown = $0 })) {
            SheetView(model: model)
                .presentationDetents([.height(150), .medium, .large], selection: $detent)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $model.showSettings) { SettingsSheet(model: model) }
        .sheet(isPresented: $model.showManual) { ManualSheet() }
        .animation(.easeInOut(duration: 0.25), value: model.sceneTip)
        .animation(.easeInOut(duration: 0.25), value: model.demo.isActive)
        .onChange(of: model.inRoom) { _, inRoom in if !inRoom { sheetShown = true } }
        .environment(model)
    }
}

struct ErrorBanner: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote).foregroundStyle(.red)
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular.tint(.red.opacity(0.15)), in: .rect(cornerRadius: 12))
            .accessibilityIdentifier("editError")
    }
}

struct ViewpointBar: View {
    let model: AppModel
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.viewpoints, id: \.name) { v in
                    Button(v.name) { model.fly(to: v) }
                        .buttonStyle(.glass).controlSize(.small)
                        .accessibilityIdentifier("vp-\(v.name)")
                        .tip(Self.tipID(v.name), compact: true)
                }
            }
        }
    }
    static func tipID(_ name: String) -> String {
        name.hasPrefix("Block") ? "viewpoint.block" : "viewpoint." + name.lowercased()
    }
}

struct TopBar: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(spacing: 6) {
            Picker("Mode", selection: Binding(get: { model.status?.mode ?? .architecture }, set: { model.setMode($0) })) {
                Text("Architecture").tag(AppMode.architecture)
                Text("Training").tag(AppMode.training)
                Text("Inference").tag(AppMode.inference)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("modePicker")
            .tip("mode." + (model.status?.mode ?? .architecture).rawValue)
            HStack(spacing: 8) {
                if model.isTraining {
                    Button { model.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                        .accessibilityIdentifier("pauseButton").tip("control.pause", compact: true)
                } else {
                    Button { model.startTraining() } label: { Label("Train", systemImage: "play.fill").lineLimit(1).fixedSize() }
                        .accessibilityIdentifier("trainButton")
                        .disabled(model.isGenerating)
                        .tip("control.train", compact: true)
                }
                Button { model.step() } label: { Image(systemName: "forward.frame.fill") }
                    .accessibilityLabel("Step").accessibilityIdentifier("stepButton").tip("control.step", compact: true)
                Button { model.resetRun() } label: { Image(systemName: "arrow.counterclockwise") }
                    .accessibilityLabel("Reset").accessibilityIdentifier("resetButton").tip("control.reset", compact: true)
                Spacer()
                Button { model.easyMode.toggle() } label: { Image(systemName: model.easyMode ? "lightbulb.fill" : "lightbulb") }
                    .accessibilityLabel("Easy mode").accessibilityValue(model.easyMode ? "on" : "off")
                    .accessibilityIdentifier("easyModeButton").tip("control.easyMode", compact: true)
                demoMenu

                Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings").accessibilityIdentifier("settingsButton")
            }
            .buttonStyle(.glass).controlSize(.small)
            metrics
        }
        .padding(10)
        .glassEffect(.regular.tint(Theme.gold.opacity(0.12)), in: .rect(cornerRadius: 20))
    }

    var demoMenu: some View {
        Menu {
            ForEach(model.demo.available(current: model.status?.mode), id: \.key) { item in
                Button { model.demo.play(item.key) } label: { Text(item.demo.title); Text(item.demo.summary) }
                    .accessibilityIdentifier("demo-\(item.key)")
            }
            Divider()
            Button { model.openManual(link: nil) } label: { Label("User manual", systemImage: "book") }
                .accessibilityIdentifier("manualButton")
        } label: { Image(systemName: "play.rectangle") }
            .accessibilityLabel("Demos").accessibilityIdentifier("demoButton")
            .tip("control.demo", compact: true)
    }

    var metrics: some View {
        let s = model.status
        return HStack(spacing: 10) {
            metric("step", "\(s?.step ?? 0)", id: "stepLabel").tip("stat.step", compact: true)
            metric("loss", s?.loss?.lossText ?? "—", id: "lossLabel").tip("stat.loss", compact: true)
            metric("val", s?.valLoss?.lossText ?? "—", id: "valLabel").tip("stat.val", compact: true)
            metric("params", s?.parameterCount.map(paramsText) ?? (model.spec.map { _ in "—" } ?? "—"), id: "paramsLabel").tip("stat.params", compact: true)
            if let t = s?.tokensPerSecond, model.isTraining { metric("tok/s", String(format: "%.0f", t), id: "tpsLabel").tip("stat.tokensPerSecond", compact: true) }
        }
        .font(.caption.monospacedDigit())
        .frame(maxWidth: .infinity)
    }

    func metric(_ k: String, _ v: String, id: String) -> some View {
        VStack(spacing: 0) {
            Text(v).font(.callout.weight(.semibold).monospacedDigit()).accessibilityIdentifier(id)
            Text(k).font(.system(size: 9)).foregroundStyle(.secondary)
        }
    }
}

struct TemplatePicker: View {
    let model: AppModel
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.30, blue: 0.34), Color(red: 0.95, green: 0.72, blue: 0.45)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                Spacer()
                Text("Tangibility").font(.system(size: 40, weight: .bold, design: .serif)).foregroundStyle(.white)
                Text("Pick a model to build, fly through and train.").font(.title3).foregroundStyle(.white.opacity(0.9))
                ForEach(Studio.templates, id: \.id) { t in
                    Button { model.chooseTemplate(t.id) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(t.title).font(.title2.weight(.semibold))
                            Text(t.summary).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
                    .accessibilityIdentifier("template-\(t.id)")
                }
                Spacer()
            }
            .padding(24)
        }
    }
}

struct DemoCaptionBar: View {
    let demo: DemoPlayer
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(demo.title) · \(demo.stepIndex + 1)/\(demo.stepCount)").font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary).accessibilityIdentifier("demoProgress")
                if let t = model.highlightTip.flatMap({ model.guide.tips[$0]?.title }) {
                    Text(t).font(.caption2.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Theme.gold.opacity(0.35), in: Capsule())
                }
                Spacer()
            }
            Text(demo.caption).font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("demoCaption")
            HStack(spacing: 10) {
                Button { demo.togglePause() } label: { Image(systemName: demo.state == .paused ? "play.fill" : "pause.fill") }
                    .accessibilityLabel(demo.state == .paused ? "Resume demo" : "Pause demo").accessibilityIdentifier("demoPause")
                Button { demo.next() } label: { Image(systemName: "forward.end.fill") }
                    .accessibilityLabel("Next step").accessibilityIdentifier("demoNext")
                @Bindable var d = demo
                Toggle(isOn: $d.muted) { Image(systemName: demo.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") }
                    .toggleStyle(.button).accessibilityLabel("Mute narration").accessibilityIdentifier("demoMute")
                Spacer()
                Button { demo.stop() } label: { Label("Stop", systemImage: "xmark") }
                    .accessibilityIdentifier("demoStop")
            }
            .buttonStyle(.glass).controlSize(.small)
        }
        .padding(12)
        .glassEffect(.regular.tint(Theme.gold.opacity(0.12)), in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .contain)
    }
}
