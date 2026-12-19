// The model spec: one tree that says what a model is.
// Editors change it, the engine builds from it, the scene lays it out.
// Generic on purpose: a transformer is the first template, not the only one.

public enum ParamValue: Codable, Hashable, Sendable, CustomStringConvertible {
    case int(Int)
    case double(Double)
    case bool(Bool)
    case choice(String)

    public var intValue: Int? { if case .int(let v) = self { v } else { nil } }
    public var doubleValue: Double? {
        switch self { case .double(let v): v; case .int(let v): Double(v); default: nil }
    }
    public var boolValue: Bool? { if case .bool(let v) = self { v } else { nil } }
    public var choiceValue: String? { if case .choice(let v) = self { v } else { nil } }

    // JSON form: {"int":3} / {"double":0.1} / {"bool":true} / {"choice":"gelu"}.
    private enum CodingKeys: String, CodingKey { case int, double, bool, choice }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try c.decodeIfPresent(Int.self, forKey: .int) { self = .int(v) }
        else if let v = try c.decodeIfPresent(Double.self, forKey: .double) { self = .double(v) }
        else if let v = try c.decodeIfPresent(Bool.self, forKey: .bool) { self = .bool(v) }
        else if let v = try c.decodeIfPresent(String.self, forKey: .choice) { self = .choice(v) }
        else { throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "Unknown ParamValue")) }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .int(let v): try c.encode(v, forKey: .int)
        case .double(let v): try c.encode(v, forKey: .double)
        case .bool(let v): try c.encode(v, forKey: .bool)
        case .choice(let v): try c.encode(v, forKey: .choice)
        }
    }

    public var description: String {
        switch self {
        case .int(let v): "\(v)"
        case .double(let v): "\(v)"
        case .bool(let v): v ? "on" : "off"
        case .choice(let v): v
        }
    }
}

/// Describes one editable parameter so both UIs can draw the right control.
public struct ParamDef: Codable, Hashable, Sendable {
    public enum Kind: Codable, Hashable, Sendable {
        case int(min: Int, max: Int, step: Int)
        case double(min: Double, max: Double)
        case bool
        case choice([String])
    }
    public var key: String
    public var label: String
    public var kind: Kind
    public var defaultValue: ParamValue
    public var help: String

    public init(key: String, label: String, kind: Kind, defaultValue: ParamValue, help: String) {
        self.key = key; self.label = label; self.kind = kind
        self.defaultValue = defaultValue; self.help = help
    }
}

/// A node in the model tree. `kind` is a template-defined string
/// ("block", "attention", "mlp", "linear", ...). `id` is stable and unique
/// within a spec; the engine, frames and scene all key on it.
public struct Component: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: String
    public var name: String
    public var params: [String: ParamValue]
    public var children: [Component]

    public init(id: String, kind: String, name: String,
                params: [String: ParamValue] = [:], children: [Component] = []) {
        self.id = id; self.kind = kind; self.name = name
        self.params = params; self.children = children
    }

    public subscript(param key: String) -> ParamValue? {
        get { params[key] }
        set { params[key] = newValue }
    }

    public func find(_ id: String) -> Component? {
        if self.id == id { return self }
        for c in children { if let f = c.find(id) { return f } }
        return nil
    }

    /// Depth-first walk, parents before children.
    public func walk(_ body: (Component, _ depth: Int) -> Void, depth: Int = 0) {
        body(self, depth)
        for c in children { c.walk(body, depth: depth + 1) }
    }

    /// Mutate the component with `id` in place. Returns false if not found.
    @discardableResult
    public mutating func update(_ id: String, _ change: (inout Component) -> Void) -> Bool {
        if self.id == id { change(&self); return true }
        for i in children.indices where children[i].update(id, change) { return true }
        return false
    }
}

public struct ModelSpec: Codable, Hashable, Sendable {
    /// Template id, e.g. "transformer".
    public var template: String
    public var version: Int
    public var root: Component

    public init(template: String, version: Int = 1, root: Component) {
        self.template = template; self.version = version; self.root = root
    }
}

public struct SpecIssue: Codable, Hashable, Sendable, Error {
    public enum Severity: String, Codable, Sendable { case error, warning }
    public var severity: Severity
    public var componentID: String?
    public var message: String
    public init(_ severity: Severity, _ message: String, at componentID: String? = nil) {
        self.severity = severity; self.message = message; self.componentID = componentID
    }
}

/// Edits both UIs send. Applied by the template so it can keep the tree valid
/// (renumber blocks, refuse removing a required part, etc.).
public enum SpecEdit: Codable, Hashable, Sendable {
    case setParam(componentID: String, key: String, value: ParamValue)
    case duplicate(componentID: String)
    case remove(componentID: String)
    case move(componentID: String, toIndex: Int)
    case setRepeat(kind: String, count: Int)   // e.g. number of blocks
}
