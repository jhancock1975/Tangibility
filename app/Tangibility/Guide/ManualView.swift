import SwiftUI

struct ManualSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [ManualRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            List(model.manualPages) { p in
                NavigationLink(value: ManualRoute(page: p.id, anchor: nil)) { Text(p.title) }
                    .accessibilityIdentifier("manual-page-\(p.id)")
            }
            .overlay { if model.manualPages.isEmpty { ContentUnavailableView("No manual pages", systemImage: "book") } }
            .navigationTitle("User manual")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: ManualRoute.self) { r in
                if let page = model.manualPages.first(where: { $0.id == r.page }) {
                    ManualPageView(page: page, anchor: r.anchor) { link in
                        guard let to = Manual.route(for: link, from: page.id, pages: model.manualPages) else { return }
                        if to.page == page.id, !path.isEmpty { path[path.count - 1] = to } else { path.append(to) }
                    }
                }
            }
        }
        .onAppear { if let r = model.manualRoute { path = [r] } }
        .accessibilityIdentifier("manualSheet")
    }
}

struct ManualPageView: View {
    @Environment(AppModel.self) private var model
    let page: ManualPage
    let anchor: String?
    let onLink: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(page.blocks) { b in blockView(b).id(b.id) }
                }
                .padding()
            }
            .onAppear { scroll(proxy) }
            .onChange(of: anchor) { scroll(proxy) }
        }
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { model.showManual = false } } }
        .environment(\.openURL, OpenURLAction { url in
            let s = url.absoluteString
            if url.scheme == nil || url.scheme == "" { onLink(s.removingPercentEncoding ?? s) }
            return .handled        // the app makes no network calls
        })
        .accessibilityIdentifier("manualPage")
    }

    func scroll(_ proxy: ScrollViewProxy) {
        guard let a = anchor, let b = page.blocks.first(where: { $0.anchor == a }) else { return }
        Task { try? await Task.sleep(for: .milliseconds(150)); withAnimation { proxy.scrollTo(b.id, anchor: .top) } }
    }

    func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }

    @ViewBuilder func blockView(_ b: ManualBlock) -> some View {
        switch b.kind {
        case .heading(let l):
            Text(inline(b.text))
                .font(l == 1 ? .title.bold() : l == 2 ? .title2.bold() : .headline)
                .padding(.top, l == 1 ? 0 : 8)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("heading-\(b.anchor ?? "")")
        case .paragraph: Text(inline(b.text)).fixedSize(horizontal: false, vertical: true)
        case .bullet:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•"); Text(inline(b.text)).fixedSize(horizontal: false, vertical: true)
            }.padding(.leading, 8)
        case .numbered(let n):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(n).").monospacedDigit(); Text(inline(b.text)).fixedSize(horizontal: false, vertical: true)
            }.padding(.leading, 8)
        case .code:
            Text(b.text).font(.system(.footnote, design: .monospaced))
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: .rect(cornerRadius: 8))
        }
    }
}
