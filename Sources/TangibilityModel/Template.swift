// A template turns a family of models into an editable starting point.
// Add CNNs, RNNs, etc. by registering another ModelTemplate.

public protocol ModelTemplate: Sendable {
    var id: String { get }
    var title: String { get }
    var summary: String { get }
    func makeDefault() -> ModelSpec
    /// Editable params for a component kind (drives inspector UIs).
    func paramDefs(forKind kind: String) -> [ParamDef]
    /// Which structural edits a component allows (duplicate/remove/move).
    func structuralEdits(for component: Component, in spec: ModelSpec) -> Set<StructuralEdit>
    func validate(_ spec: ModelSpec) -> [SpecIssue]
    /// Applies an edit; throws if the result would be invalid.
    func apply(_ edit: SpecEdit, to spec: ModelSpec) throws -> ModelSpec
    /// One-line human description of a component kind ("Mixes information across positions").
    func explain(kind: String) -> String
}

public enum StructuralEdit: String, Codable, Hashable, Sendable { case duplicate, remove, move }

public enum Templates {
    public static let all: [any ModelTemplate] = [TransformerTemplate()]
    public static func named(_ id: String) -> (any ModelTemplate)? { all.first { $0.id == id } }
}
