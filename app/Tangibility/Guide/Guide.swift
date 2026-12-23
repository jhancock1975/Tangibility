import Foundation
import TangibilityModel

/// Decodable view of content/guide.json. Anything unknown is skipped, never fatal.
nonisolated struct Guide: Sendable {
    struct Tip: Decodable, Sendable, Equatable {
        var title: String
        var body: String
        var manual: String?
    }
    struct Demo: Sendable {
        var title: String
        var summary: String
        var steps: [Step]
    }
    struct Step: Sendable {
        var say: String
        var camera: String?
        var highlight: String?
        var action: DemoAction?
        var rawActionKind: String?    // set when the JSON had an action, even one we cannot run
        var hold: Double
    }

    /// The guided tour of the hall. See content/README.md.
    struct HallTour: Decodable, Sendable { var title: String; var steps: [HallStep] }
    struct HallStep: Decodable, Sendable, Equatable {
        var say: String
        var stop: String
        var look: String?
        var action: String?
        var hold: Double
        private enum Keys: String, CodingKey { case say, stop, look, action, hold }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            say = try c.decode(String.self, forKey: .say)
            stop = try c.decode(String.self, forKey: .stop)
            look = try? c.decodeIfPresent(String.self, forKey: .look)
            action = try? c.decodeIfPresent(String.self, forKey: .action)
            hold = (try? c.decodeIfPresent(Double.self, forKey: .hold)) ?? 0.6
        }
    }

    var hallTour: HallTour?
    var tips: [String: Tip] = [:]
    var demos: [String: Demo] = [:]

    static let demoOrder = ["tour", "architecture", "training", "inference"]

    static let empty = Guide()

    static func load(from data: Data) -> Guide {
        (try? JSONDecoder().decode(Guide.self, from: data)) ?? .empty
    }

    static func bundled(_ bundle: Bundle = .main) -> Guide {
        let url = bundle.url(forResource: "guide", withExtension: "json", subdirectory: "content")
            ?? bundle.url(forResource: "guide", withExtension: "json")
        guard let url, let d = try? Data(contentsOf: url) else { return .empty }
        return load(from: d)
    }
}

/// What a demo step can do. Each case maps to one AppModel call (see DemoPlayer).
nonisolated enum DemoAction: Sendable, Equatable {
    case mode(AppMode)
    case select(String)
    case edit(SpecEdit)
    case train(steps: Int)
    case generate(prompt: String, tokens: Int)
    case loadTemplate(String)

    var changesArchitecture: Bool {
        switch self {
        case .edit, .loadTemplate: return true
        default: return false
        }
    }
}

nonisolated private struct Lossy<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

nonisolated enum JSONValue: Codable, Sendable, Equatable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

extension Guide: Decodable {
    private enum Keys: String, CodingKey { case tips, demos, hallTour }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let t = (try? c.decodeIfPresent([String: Lossy<Tip>].self, forKey: .tips)) ?? [:]
        tips = t.compactMapValues(\.value)
        let d = (try? c.decodeIfPresent([String: Lossy<Demo>].self, forKey: .demos)) ?? [:]
        demos = d.compactMapValues(\.value)
        hallTour = try? c.decodeIfPresent(HallTour.self, forKey: .hallTour)
    }
}

extension Guide.Demo: Decodable {
    private enum Keys: String, CodingKey { case title, summary, steps }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        steps = ((try? c.decode([Lossy<Guide.Step>].self, forKey: .steps)) ?? []).compactMap(\.value)
    }
}

extension Guide.Step: Decodable {
    private enum Keys: String, CodingKey { case say, camera, highlight, action, hold }
    private struct Raw: Decodable {
        var kind: String
        var mode: String?
        var id: String?
        var edit: JSONValue?
        var steps: Int?
        var prompt: String?
        var tokens: Int?
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        say = try c.decode(String.self, forKey: .say)
        camera = try? c.decodeIfPresent(String.self, forKey: .camera)
        highlight = try? c.decodeIfPresent(String.self, forKey: .highlight)
        hold = (try? c.decodeIfPresent(Double.self, forKey: .hold)) ?? 1
        if let raw = try? c.decodeIfPresent(Raw.self, forKey: .action) {
            rawActionKind = raw.kind
            action = Self.map(raw)
        }
    }

    private static func map(_ r: Raw) -> DemoAction? {
        switch r.kind {
        case "mode": return r.mode.flatMap(AppMode.init(rawValue:)).map(DemoAction.mode)
        case "select": return r.id.map(DemoAction.select)
        case "edit":
            guard let v = r.edit, let d = try? JSONEncoder().encode(v),
                  let e = try? JSONDecoder().decode(SpecEdit.self, from: d) else { return nil }
            return .edit(e)
        case "train": return .train(steps: max(1, r.steps ?? 30))
        case "generate": return .generate(prompt: r.prompt ?? "ROMEO:", tokens: max(1, r.tokens ?? 40))
        case "loadTemplate": return r.id.map(DemoAction.loadTemplate)
        default: return nil
        }
    }
}
