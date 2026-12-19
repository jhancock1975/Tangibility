#if DEBUG
import SwiftUI
import TangibilityModel

/// Temporary developer screen: scene picker, mode toggle, viewpoints, and the 3D view.
struct DevScreen: View {
    @State var store = SceneStore()
    var body: some View {
        ZStack {
            SceneContainer(renderer: store.renderer).ignoresSafeArea()
            VStack(spacing: 8) {
                header
                Spacer()
                if !store.infoText.isEmpty { infoCard }
                viewpointBar
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
        .background(Color.black)
        .statusBarHidden(false)
    }

    var header: some View {
        VStack(spacing: 4) {
            HStack {
                Picker("Scene", selection: $store.source) {
                    ForEach(SceneStore.FrameSource.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu).font(.caption).labelsHidden()
                .accessibilityIdentifier("scenePicker")
                Spacer()
                Text(String(format: "%.0f fps  layout %.0f ms", store.fps, store.layoutMillis))
                    .font(.caption2.monospacedDigit())
                    .accessibilityIdentifier("fps")
                Button("Collapse") { store.collapseAll() }
                    .buttonStyle(.glass).controlSize(.small).accessibilityIdentifier("collapse")
            }
            Picker("Mode", selection: $store.mode) {
                Text("Architecture").tag(AppMode.architecture)
                Text("Training").tag(AppMode.training)
                Text("Inference").tag(AppMode.inference)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("modePicker")
            Text("expanded: " + (store.expanded.isEmpty ? "none" : store.expanded.sorted().joined(separator: ",")))
                .font(.caption2).foregroundStyle(.secondary)
                .accessibilityIdentifier("status")
        }
        .padding(8)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    var infoCard: some View {
        Text(store.infoText).font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
            .accessibilityIdentifier("info")
    }

    var viewpointBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(store.graph?.viewpoints ?? [], id: \.name) { v in
                    Button(v.name) { store.fly(to: v) }
                        .buttonStyle(.glass).controlSize(.small)
                        .accessibilityIdentifier("vp-\(v.name)")
                }
            }
        }
    }
}

#endif
