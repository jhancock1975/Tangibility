import Foundation

/// The user manual: Markdown pages from content/manual, parsed into the small subset the contract allows.
nonisolated struct ManualPage: Identifiable, Sendable, Equatable {
    var id: String            // file name without .md
    var title: String
    var blocks: [ManualBlock]
}

nonisolated struct ManualBlock: Identifiable, Sendable, Equatable {
    enum Kind: Sendable, Equatable { case heading(Int), paragraph, bullet, numbered(Int), code }
    var id: Int
    var kind: Kind
    var text: String
    var anchor: String?
}

nonisolated struct ManualRoute: Hashable, Sendable {
    var page: String
    var anchor: String?
}

nonisolated enum Manual {
    /// GitHub-style anchor: lower case, spaces to "-", anything but letters, digits and "-" dropped.
    static func slug(_ s: String) -> String {
        String(s.lowercased().compactMap { ch -> Character? in
            if ch == " " { return "-" }
            if ch == "-" || ch.isLetter || ch.isNumber { return ch }
            return nil
        })
    }

    static func parse(id: String, markdown: String) -> ManualPage {
        var blocks: [ManualBlock] = []
        var para: [String] = []
        var inCode = false
        var code: [String] = []
        func add(_ k: ManualBlock.Kind, _ t: String, anchor: String? = nil) {
            blocks.append(.init(id: blocks.count, kind: k, text: t, anchor: anchor))
        }
        func flush() { if !para.isEmpty { add(.paragraph, para.joined(separator: " ")); para = [] } }
        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if inCode { add(.code, code.joined(separator: "\n")); code = [] } else { flush() }
                inCode.toggle(); continue
            }
            if inCode { code.append(raw); continue }
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("#") {
                let level = line.prefix { $0 == "#" }.count
                let rest = line.dropFirst(level)
                if (1...6).contains(level), rest.first == " " {
                    flush()
                    let t = rest.trimmingCharacters(in: .whitespaces)
                    add(.heading(level), t, anchor: slug(t)); continue
                }
            }
            if let m = line.firstMatch(of: /^[-*+]\s+(.*)$/) { flush(); add(.bullet, String(m.1)); continue }
            if let m = line.firstMatch(of: /^(\d+)[.)]\s+(.*)$/) { flush(); add(.numbered(Int(m.1) ?? 1), String(m.2)); continue }
            para.append(line.hasPrefix(">") ? String(line.dropFirst()).trimmingCharacters(in: .whitespaces) : line)
        }
        flush()
        if inCode, !code.isEmpty { add(.code, code.joined(separator: "\n")) }
        let title = blocks.first { if case .heading = $0.kind { return true } else { return false } }?.text
            ?? id.replacingOccurrences(of: "-", with: " ").capitalized
        return ManualPage(id: id, title: plain(title), blocks: blocks)
    }

    /// Heading text without inline Markdown marks, for titles.
    static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "*", with: "")
    }

    static func load(bundle: Bundle = .main) -> [ManualPage] {
        let urls = bundle.urls(forResourcesWithExtension: "md", subdirectory: "content/manual") ?? []
        let pages = urls.compactMap { u -> ManualPage? in
            guard let s = try? String(contentsOf: u, encoding: .utf8) else { return nil }
            return parse(id: u.deletingPathExtension().lastPathComponent, markdown: s)
        }
        let first = ["index", "readme", "overview", "welcome", "getting-started", "start"]
        return pages.sorted { a, b in
            let ia = first.firstIndex(of: a.id) ?? 99, ib = first.firstIndex(of: b.id) ?? 99
            return ia != ib ? ia < ib : a.id < b.id
        }
    }

    /// "training#starting-a-run", "training.md#x", "#x" (same page) -> route.
    static func route(for link: String, from current: String?, pages: [ManualPage]) -> ManualRoute? {
        let parts = link.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        var page = parts.first.map(String.init) ?? ""
        if page.hasPrefix("./") { page.removeFirst(2) }
        if page.hasSuffix(".md") { page.removeLast(3) }
        if page.isEmpty { page = current ?? "" }
        guard pages.contains(where: { $0.id == page }) else { return nil }
        let anchor = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil
        return ManualRoute(page: page, anchor: anchor)
    }
}
