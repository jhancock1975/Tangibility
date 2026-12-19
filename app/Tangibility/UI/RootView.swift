import SwiftUI
import TangibilityModel
import TangibilityStudio

struct RootView: View {
    @State var model = AppModel()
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
            SceneContainer(renderer: model.renderer).ignoresSafeArea()
            VStack(spacing: 8) {
                TopBar(model: model)
                if let e = model.editError { ErrorBanner(text: e) }
                Spacer()
                ViewpointBar(model: model).padding(.bottom, 160)
            }
            .padding(.horizontal, 10)
            if model.showTemplatePicker {
                TemplatePicker(model: model).transition(.opacity)
            }
        }
        .background(Color.black)
        .animation(.easeInOut(duration: 0.3), value: model.showTemplatePicker)
        .sheet(isPresented: Binding(get: { sheetShown && !model.showTemplatePicker }, set: { sheetShown = $0 })) {
            SheetView(model: model)
                .presentationDetents([.height(150), .medium, .large], selection: $detent)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $model.showSettings) { SettingsSheet(model: model) }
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
                ForEach(model.snap?.graph?.viewpoints ?? [], id: \.name) { v in
                    Button(v.name) { model.fly(to: v) }
                        .buttonStyle(.glass).controlSize(.small)
                        .accessibilityIdentifier("vp-\(v.name)")
                }
            }
        }
        .opacity(model.snap?.graph == nil ? 0 : 1)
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
            HStack(spacing: 8) {
                if model.isTraining {
                    Button { model.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                        .accessibilityIdentifier("pauseButton")
                } else {
                    Button { model.startTraining() } label: { Label("Train", systemImage: "play.fill") }
                        .accessibilityIdentifier("trainButton")
                        .disabled(model.isGenerating)
                }
                Button { model.step() } label: { Image(systemName: "forward.frame.fill") }
                    .accessibilityLabel("Step").accessibilityIdentifier("stepButton")
                Button { model.resetRun() } label: { Image(systemName: "arrow.counterclockwise") }
                    .accessibilityLabel("Reset").accessibilityIdentifier("resetButton")
                Spacer()
                Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings").accessibilityIdentifier("settingsButton")
            }
            .buttonStyle(.glass).controlSize(.small)
            metrics
        }
        .padding(10)
        .glassEffect(.regular.tint(Theme.gold.opacity(0.12)), in: .rect(cornerRadius: 20))
    }

    var metrics: some View {
        let s = model.status
        return HStack(spacing: 10) {
            metric("step", "\(s?.step ?? 0)", id: "stepLabel")
            metric("loss", s?.loss?.lossText ?? "—", id: "lossLabel")
            metric("val", s?.valLoss?.lossText ?? "—", id: "valLabel")
            metric("params", s?.parameterCount.map(paramsText) ?? (model.spec.map { _ in "—" } ?? "—"), id: "paramsLabel")
            if let t = s?.tokensPerSecond, model.isTraining { metric("tok/s", String(format: "%.0f", t), id: "tpsLabel") }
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
