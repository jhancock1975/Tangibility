import Foundation
import TangibilityModel

/// Spec and corpus live in Application Support. No accounts, no network.
nonisolated enum Persistence {
    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var specURL: URL { dir.appendingPathComponent("spec.json") }
    static var corpusURL: URL { dir.appendingPathComponent("corpus.txt") }

    static func loadSpec() -> ModelSpec? {
        guard let d = try? Data(contentsOf: specURL) else { return nil }
        return try? JSONDecoder().decode(ModelSpec.self, from: d)
    }
    static func save(spec: ModelSpec) {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        try? e.encode(spec).write(to: specURL, options: .atomic)
    }
    static func loadCorpus() -> String {
        if let s = try? String(contentsOf: corpusURL, encoding: .utf8), s.count > 200 { return s }
        return bundledCorpus()
    }
    static func bundledCorpus() -> String {
        guard let u = Bundle.main.url(forResource: "tinyshakespeare", withExtension: "txt"),
              let s = try? String(contentsOf: u, encoding: .utf8) else { return String(repeating: "To be, or not to be, that is the question. ", count: 200) }
        return s
    }
    static func save(corpus: String?) {
        if let c = corpus { try? c.write(to: corpusURL, atomically: true, encoding: .utf8) }
        else { try? FileManager.default.removeItem(at: corpusURL) }
    }
    static func reset() {
        try? FileManager.default.removeItem(at: specURL)
        try? FileManager.default.removeItem(at: corpusURL)
    }
}
