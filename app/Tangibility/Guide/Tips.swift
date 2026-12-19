import SwiftUI

/// Body of a tip: title, a few sentences, and "Learn more" when the tip links into the manual.
struct TipCard: View {
    @Environment(AppModel.self) private var model
    let id: String
    var onClose: (() -> Void)?

    var body: some View {
        if let tip = model.guide.tips[id] {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(tip.title).font(.headline).accessibilityIdentifier("tipTitle")
                    Spacer(minLength: 8)
                    if let onClose {
                        Button { onClose() } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Close tip")
                    }
                }
                Text(tip.body).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                if let link = tip.manual {
                    Button { model.openManual(link: link) } label: { Label("Learn more", systemImage: "book") }
                        .buttonStyle(.glass).controlSize(.small)
                        .accessibilityIdentifier("tipLearnMore")
                }
            }
            .padding(14)
            .frame(maxWidth: 300, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tipCard")
        }
    }
}

private struct TipModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    let id: String
    let compact: Bool
    @State private var owner = UUID()
    @State private var pulse = false

    func body(content: Content) -> some View {
        if model.guide.tips[id] == nil {
            content
        } else {
            content
                .overlay(alignment: .topTrailing) {
                    if model.easyMode {
                        Button { model.showTip(owner: owner) } label: {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: compact ? 11 : 15))
                                .foregroundStyle(Theme.gold)
                                .background(Circle().fill(.black.opacity(0.35)))
                                .frame(width: compact ? 18 : 24, height: compact ? 18 : 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: compact ? 6 : 8, y: compact ? -8 : -10)
                        .accessibilityLabel("About this")
                        .accessibilityIdentifier("tip-\(id)")
                    }
                }
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                    if model.easyMode { model.showTip(owner: owner) }
                })
                .overlay {
                    if model.highlightTip == id {
                        RoundedRectangle(cornerRadius: 12).stroke(Theme.gold, lineWidth: 3)
                            .padding(-4).opacity(pulse ? 1 : 0.25).allowsHitTesting(false)
                            .onAppear { withAnimation(.easeInOut(duration: 0.6).repeatForever()) { pulse = true } }
                            .onDisappear { pulse = false }
                    }
                }
                .popover(isPresented: Binding(get: { model.activeTipOwner == owner },
                                              set: { if !$0, model.activeTipOwner == owner { model.activeTipOwner = nil } })) {
                    TipCard(id: id).frame(width: 290).fixedSize(horizontal: false, vertical: true).presentationCompactAdaptation(.popover)
                }
        }
    }
}

extension View {
    /// Attaches the guide tip `id`: an "i" badge in easy mode, long-press, a popover with "Learn more".
    /// An id the guide does not know shows nothing.
    func tip(_ id: String, compact: Bool = false) -> some View { modifier(TipModifier(id: id, compact: compact)) }
}

/// Card for a tapped scene object, floating under the top bar.
struct SceneTipCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let id = model.sceneTip {
            TipCard(id: id, onClose: { model.sceneTip = nil })
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
                .id(id)
        }
    }
}
