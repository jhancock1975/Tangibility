import SwiftUI
import Charts
import TangibilityModel
import TangibilityStudio

struct SheetView: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(spacing: 8) {
            Picker("Panel", selection: $model.tab) {
                ForEach(SheetTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal).padding(.top, 14)
            .accessibilityIdentifier("sheetTabs")
            .tip(model.tab.tipID)
            Group {
                switch model.tab {
                case .model: OutlineView(model: model)
                case .inspect: InspectorView(model: model)
                case .runs: RunsView(model: model)
                case .generate: GenerateView(model: model)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .background(.regularMaterial)
    }
}

// MARK: Outline

struct OutlineView: View {
    let model: AppModel
    var blockCount: Int { model.spec?.root.children.filter { $0.kind == "block" }.count ?? 0 }

    var body: some View {
        List {
            if let s = model.status, !s.errors.isEmpty || !s.warnings.isEmpty {
                ForEach(s.errors + s.warnings, id: \.self) { m in
                    Label(m, systemImage: "exclamationmark.triangle").font(.footnote)
                        .foregroundStyle(s.errors.contains(m) ? .red : .orange)
                }
            }
            HStack {
                Text("Blocks").font(.subheadline.weight(.semibold)).tip("control.blocks", compact: true)
                Spacer()
                Stepper(value: Binding(get: { blockCount }, set: { model.edit(.setRepeat(kind: "block", count: $0)) }),
                        in: 1...TransformerTemplate.maxBlocks) {
                    Text("\(blockCount)").font(.body.monospacedDigit()).frame(maxWidth: .infinity, alignment: .trailing)
                        .accessibilityIdentifier("blockCount")
                }
                .accessibilityIdentifier("blockStepper")
            }
            ForEach(model.snap?.outline ?? [], id: \.id) { row in
                OutlineRowView(model: model, row: row)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
}

struct OutlineRowView: View {
    let model: AppModel
    let row: OutlineRow

    var blockIndex: Int? {
        guard row.kind == "block" else { return nil }
        return model.spec?.root.children.filter { $0.kind == "block" }.firstIndex { $0.id == row.id }
    }
    var edits: Set<StructuralEdit> {
        guard let c = model.spec?.root.find(row.id), let spec = model.spec,
              let t = Templates.named(spec.template) else { return [] }
        return t.structuralEdits(for: c, in: spec)
    }

    var body: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: CGFloat(row.depth) * 16, height: 1)
            if row.hasChildren && row.depth > 0 {
                Button { model.toggle(row.id) } label: {
                    Image(systemName: row.expanded ? "chevron.down" : "chevron.right").frame(width: 22, height: 28)
                }
                .buttonStyle(.plain).accessibilityIdentifier("toggle-\(row.id)")
            } else { Color.clear.frame(width: 22) }
            VStack(alignment: .leading, spacing: 0) {
                Text(row.name).font(.body.weight(row.selected ? .semibold : .regular))
                Text(row.kind).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if row.issue != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            Button { model.flyTo(row.id) } label: { Image(systemName: "scope") }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Fly to")
        }
        .tip("kind." + row.kind, compact: true)
        .contentShape(Rectangle())
        .onTapGesture { model.select(row.id) }
        .listRowBackground(row.selected ? Theme.gold.opacity(0.22) : Color.clear)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("row-\(row.id)")
        .swipeActions(edge: .trailing) { actions }
        .contextMenu { actions }
    }

    @ViewBuilder var actions: some View {
        if edits.contains(.duplicate) { Button("Duplicate", systemImage: "plus.square.on.square") { model.edit(.duplicate(componentID: row.id)) } }
        if edits.contains(.move), let i = blockIndex {
            Button("Move up", systemImage: "arrow.up") { model.edit(.move(componentID: row.id, toIndex: i - 1)) }.disabled(i == 0)
            Button("Move down", systemImage: "arrow.down") { model.edit(.move(componentID: row.id, toIndex: i + 1)) }
        }
        if edits.contains(.remove) { Button("Remove", systemImage: "trash", role: .destructive) { model.edit(.remove(componentID: row.id)) } }
    }
}

// MARK: Inspector

struct InspectorView: View {
    let model: AppModel
    var body: some View {
        ScrollView {
            if let i = model.snap?.inspector {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(i.name).font(.title3.weight(.semibold)).accessibilityIdentifier("inspectorTitle")
                            .tip("kind." + i.kind, compact: true)
                        Text(i.explanation).font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(i.issues, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
                    if let e = model.editError { Label(e, systemImage: "xmark.octagon.fill").font(.footnote).foregroundStyle(.red) }
                    ForEach(i.fields, id: \.def.key) { f in
                        ParamControl(componentID: i.id, field: f, model: model)
                    }
                    stats(i)
                    HStack {
                        if i.structuralEdits.contains(.duplicate) { Button("Duplicate") { model.edit(.duplicate(componentID: i.id)) } }
                        if i.structuralEdits.contains(.remove) { Button("Remove", role: .destructive) { model.edit(.remove(componentID: i.id)) } }
                    }.buttonStyle(.glass)
                }
                .padding()
            } else {
                ContentUnavailableView("Nothing selected", systemImage: "hand.tap",
                                       description: Text("Tap a part in the 3D scene or pick one in Model."))
                    .padding(.top, 30)
            }
        }
    }

    @ViewBuilder func stats(_ i: Inspector) -> some View {
        if i.gradNorm != nil || i.meanAbsActivation != nil {
            VStack(alignment: .leading, spacing: 4) {
                Text("Live numbers").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                if let g = i.gradNorm { statRow("Gradient norm", String(format: "%.4f", g)) }
                if let a = i.meanAbsActivation { statRow("Mean |activation|", String(format: "%.4f", a)) }
                if let z = i.zeroFraction { statRow("Dead (zero) fraction", String(format: "%.1f%%", z * 100)) }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
        }
    }
    func statRow(_ k: String, _ v: String) -> some View {
        HStack { Text(k).font(.callout); Spacer(); Text(v).font(.callout.monospacedDigit()) }
    }
}

struct ParamControl: View {
    let componentID: String
    let field: ParamField
    let model: AppModel
    @State private var draft: Double = 0

    func commit(_ v: ParamValue) { model.edit(.setParam(componentID: componentID, key: field.def.key, value: v)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch field.def.kind {
            case .int(let lo, let hi, let step):
                let cur = field.value.intValue ?? lo
                if (hi - lo) / step <= 12 {
                    Stepper(value: Binding(get: { cur }, set: { commit(.int($0)) }), in: lo...hi, step: step) {
                        HStack { Text(field.def.label); Spacer(); Text("\(cur)").monospacedDigit().foregroundStyle(.secondary) }
                    }
                } else {
                    HStack { Text(field.def.label); Spacer(); Text("\(Int(draft))").monospacedDigit().foregroundStyle(.secondary) }
                    Slider(value: $draft, in: Double(lo)...Double(hi), step: Double(step)) { editing in
                        if !editing, Int(draft) != cur { commit(.int(Int(draft))) }
                    }
                    .onAppear { draft = Double(cur) }
                    .onChange(of: cur) { _, n in draft = Double(n) }
                }
            case .double(let lo, let hi):
                let cur = field.value.doubleValue ?? lo
                HStack { Text(field.def.label); Spacer(); Text(String(format: "%.2f", draft)).monospacedDigit().foregroundStyle(.secondary) }
                Slider(value: $draft, in: lo...hi) { editing in
                    if !editing, abs(draft - cur) > 1e-6 { commit(.double((draft * 100).rounded() / 100)) }
                }
                .onAppear { draft = cur }
                .onChange(of: cur) { _, n in draft = n }
            case .bool:
                Toggle(field.def.label, isOn: Binding(get: { field.value.boolValue ?? false }, set: { commit(.bool($0)) }))
                    .accessibilityIdentifier("param-\(field.def.key)")
            case .choice(let opts):
                Text(field.def.label)
                Picker(field.def.label, selection: Binding(get: { field.value.choiceValue ?? opts[0] }, set: { commit(.choice($0)) })) {
                    ForEach(opts, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("param-\(field.def.key)")
            }
            Text(field.def.help).font(.caption).foregroundStyle(.secondary)
        }
        .tip("param." + field.def.key, compact: true)
    }
}

// MARK: Runs

struct RunsView: View {
    let model: AppModel
    var runs: [RunSummary] { model.snap?.runs ?? [] }

    var body: some View {
        ScrollView {
            if runs.isEmpty {
                ContentUnavailableView("No runs yet", systemImage: "chart.xyaxis.line",
                                       description: Text("Press Train. Change the model and train again to compare."))
                    .padding(.top, 30)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(runs.count) \(runs.count == 1 ? "run" : "runs")").font(.headline).accessibilityIdentifier("runCount")
                    LossChart(runs: runs).frame(height: 190).tip("panel.loss", compact: true)
                    ForEach(Array(runs.enumerated()), id: \.element.id) { i, r in
                        RunCard(model: model, run: r, color: Theme.runColor(i))
                    }
                }
                .padding()
            }
        }
    }
}

struct LossChart: View {
    let runs: [RunSummary]
    func thin(_ p: [LossPoint]) -> [LossPoint] {
        let k = max(1, p.count / 160)
        return p.enumerated().filter { $0.offset % k == 0 || $0.offset == p.count - 1 }.map(\.element)
    }
    var body: some View {
        Chart {
            ForEach(Array(runs.enumerated()), id: \.element.id) { i, r in
                ForEach(thin(r.trainLoss), id: \.step) { p in
                    LineMark(x: .value("Step", p.step), y: .value("Loss", p.loss), series: .value("s", r.id + "t"))
                        .foregroundStyle(Theme.runColor(i)).lineStyle(StrokeStyle(lineWidth: 2))
                }
                ForEach(r.valLoss, id: \.step) { p in
                    LineMark(x: .value("Step", p.step), y: .value("Loss", p.loss), series: .value("s", r.id + "v"))
                        .foregroundStyle(Theme.runColor(i)).lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                }
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxisLabel("step").chartYAxisLabel("loss (solid train, dashed validation)")
        .padding(8).glassEffect(.regular, in: .rect(cornerRadius: 14))
    }
}

struct RunCard: View {
    let model: AppModel
    let run: RunSummary
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(run.label).font(.subheadline.weight(.semibold))
                if run.isCurrent { Text("current").font(.caption2).padding(.horizontal, 6).background(Theme.gold.opacity(0.3), in: Capsule()) }
                Spacer()
                Button(role: .destructive) { model.removeRun(run.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).accessibilityLabel("Delete run")
            }
            Text("\(paramsText(run.parameterCount)) params · \(run.steps) steps · train \(run.lastTrainLoss?.lossText ?? "—") · best val \(run.bestValLoss?.lossText ?? "—")")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if run.changes.isEmpty { Text("Baseline").font(.caption) }
            else { ForEach(run.changes, id: \.self) { Text("• " + $0).font(.caption) } }
            if let s = run.lastSample {
                Text(String(s.suffix(140))).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("run-\(run.id)")
    }
}

// MARK: Inference

struct GenerateView: View {
    @Bindable var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Prompt", text: $model.prompt, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("promptField").tip("generate.prompt", compact: true)
                HStack {
                    Text("Temperature"); Slider(value: $model.temperature, in: 0.1...1.5)
                    Text(String(format: "%.1f", model.temperature)).monospacedDigit()
                }
                .tip("generate.temperature", compact: true)
                HStack {
                    if model.isGenerating {
                        Button { model.stopGenerating() } label: { Label("Stop", systemImage: "stop.fill") }
                            .accessibilityIdentifier("stopButton")
                    } else {
                        Button { model.generate() } label: { Label("Generate", systemImage: "sparkles") }
                            .accessibilityIdentifier("generateButton").tip("generate.go", compact: true)
                            .disabled(model.status?.step == 0 && !model.isTraining && false)
                    }
                    Spacer()
                    Text("\(model.streamed.count) chars").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("charCount")
                }
                .buttonStyle(.glass)
                streamedText
                if (model.status?.step ?? 0) == 0 {
                    Text("The model is untrained, so expect noise. Train it first for something that looks like the corpus.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
    }

    var streamedText: Text {
        var a = AttributedString(model.streamedPrompt)
        a.foregroundColor = .secondary
        for (i, c) in model.streamed.enumerated() {
            var s = AttributedString(c)
            if i == model.streamed.count - 1 && model.isGenerating { s.foregroundColor = Color(red: 0.9, green: 0.55, blue: 0.1); s.font = .system(.body, design: .monospaced).bold() }
            a.append(s)
        }
        return Text(a).font(.system(.body, design: .monospaced))
    }
}

// MARK: Settings

struct SettingsSheet: View {
    @Bindable var model: AppModel
    @State private var draft = ""
    @State private var importing = false
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Model") {
                    Button("Choose a template…") { dismiss(); model.showTemplatePicker = true }
                    if let spec = model.spec {
                        ShareLink(item: SpecFile(spec: spec), preview: SharePreview("Model spec")) { Label("Export spec", systemImage: "square.and.arrow.up") }
                            .tip("control.export", compact: true)
                    }
                    Button { importing = true } label: { Label("Import spec", systemImage: "square.and.arrow.down") }
                        .tip("control.import", compact: true)
                }
                Section("Help") {
                    Toggle("Easy mode", isOn: $model.easyMode).accessibilityIdentifier("easyModeToggle")
                        .tip("control.easyMode", compact: true)
                    Button { dismiss(); model.openManual(link: nil) } label: { Label("User manual", systemImage: "book") }
                }
                Section("Training text") {
                    Text(model.usingCustomCorpus ? "Your own text (\(model.corpusText.count) characters)" : "Tiny Shakespeare (\(model.corpusText.count) characters)")
                        .font(.footnote)
                    TextEditor(text: $draft).frame(height: 160).font(.system(.footnote, design: .monospaced))
                        .accessibilityIdentifier("corpusEditor")
                    Button("Train on this text") { model.setCorpus(draft); dismiss() }
                        .disabled(draft.count < 200)
                    if draft.count < 200 { Text("At least 200 characters.").font(.caption).foregroundStyle(.secondary) }
                    if model.usingCustomCorpus { Button("Use Tiny Shakespeare again") { model.setCorpus(nil); dismiss() } }
                }
                Section { Text("Everything runs on this device. Nothing is sent anywhere.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
                if case .success(let u) = r { model.importSpec(u); dismiss() }
            }
        }
        .onAppear { draft = model.usingCustomCorpus ? model.corpusText : "" }
    }
}

extension SheetTab {
    var tipID: String {
        switch self {
        case .model: "panel.model"
        case .inspect: "panel.inspector"
        case .runs: "panel.runs"
        case .generate: "panel.generate"
        }
    }
}

struct SpecFile: Transferable {
    let spec: ModelSpec
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { f in
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try e.encode(f.spec)
        }
    }
}
