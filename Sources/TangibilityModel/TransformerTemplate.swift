// Decoder-only GPT after Karpathy's nanoGPT model.py.
//
// Tree (ids are fixed by position; blocks are renumbered after edits):
//   model (transformer)          n_embd, block_size, dropout, bias, tie_weights
//     wte (embedding)            token embedding
//     wpe (pos_embedding)        position embedding
//     h.i (block)                norm: pre|post, residual_attn, residual_mlp
//       h.i.ln_1 (layernorm)     enabled
//       h.i.attn (attention)     n_head
//         h.i.attn.c_attn (linear)   Q, K, V projection
//         h.i.attn.heads (heads)     the per-head attention itself
//         h.i.attn.c_proj (linear)   output projection
//       h.i.ln_2 (layernorm)     enabled
//       h.i.mlp (mlp)            mult (hidden = mult * n_embd)
//         h.i.mlp.c_fc (linear)
//         h.i.mlp.act (activation)   fn: gelu|relu|silu
//         h.i.mlp.c_proj (linear)
//     ln_f (layernorm)
//     lm_head (linear)            tied to wte when tie_weights

public struct TransformerTemplate: ModelTemplate {
    public init() {}
    public let id = "transformer"
    public let title = "Transformer (GPT)"
    public let summary = "A decoder-only transformer like GPT-2, after nanoGPT. Learns to predict the next character."

    public enum Kind {
        public static let model = "transformer", embedding = "embedding", posEmbedding = "pos_embedding",
            block = "block", layerNorm = "layernorm", attention = "attention", heads = "heads",
            mlp = "mlp", linear = "linear", activation = "activation"
    }

    public static let maxBlocks = 12

    public func makeDefault() -> ModelSpec {
        var root = Component(id: "model", kind: Kind.model, name: "Transformer", params: [
            "n_embd": .int(128), "block_size": .int(64), "dropout": .double(0),
            "bias": .bool(true), "tie_weights": .bool(true),
        ])
        root.children = [
            Component(id: "wte", kind: Kind.embedding, name: "Token embedding"),
            Component(id: "wpe", kind: Kind.posEmbedding, name: "Position embedding"),
        ] + (0..<4).map { Self.makeBlock(index: $0) } + [
            Component(id: "ln_f", kind: Kind.layerNorm, name: "Final LayerNorm", params: ["enabled": .bool(true)]),
            Component(id: "lm_head", kind: Kind.linear, name: "Output head"),
        ]
        return ModelSpec(template: id, root: root)
    }

    public static func makeBlock(index i: Int, like proto: Component? = nil) -> Component {
        let p = "h.\(i)"
        if let proto { return renumber(proto, to: i) }
        return Component(id: p, kind: Kind.block, name: "Block \(i + 1)",
                         params: ["norm": .choice("pre"), "residual_attn": .bool(true), "residual_mlp": .bool(true)],
                         children: [
            Component(id: "\(p).ln_1", kind: Kind.layerNorm, name: "LayerNorm 1", params: ["enabled": .bool(true)]),
            Component(id: "\(p).attn", kind: Kind.attention, name: "Self-attention", params: ["n_head": .int(4)], children: [
                Component(id: "\(p).attn.c_attn", kind: Kind.linear, name: "Q K V projection"),
                Component(id: "\(p).attn.heads", kind: Kind.heads, name: "Attention heads"),
                Component(id: "\(p).attn.c_proj", kind: Kind.linear, name: "Output projection"),
            ]),
            Component(id: "\(p).ln_2", kind: Kind.layerNorm, name: "LayerNorm 2", params: ["enabled": .bool(true)]),
            Component(id: "\(p).mlp", kind: Kind.mlp, name: "MLP", params: ["mult": .int(4)], children: [
                Component(id: "\(p).mlp.c_fc", kind: Kind.linear, name: "Expand"),
                Component(id: "\(p).mlp.act", kind: Kind.activation, name: "Activation", params: ["fn": .choice("gelu")]),
                Component(id: "\(p).mlp.c_proj", kind: Kind.linear, name: "Project back"),
            ]),
        ])
    }

    /// Rewrites a block's ids (and its subtree's) for a new index.
    static func renumber(_ block: Component, to i: Int) -> Component {
        let old = block.id, new = "h.\(i)"
        func fix(_ c: Component) -> Component {
            var c = c
            if c.id == old { c.id = new } else if c.id.hasPrefix(old + ".") { c.id = new + c.id.dropFirst(old.count) }
            c.children = c.children.map(fix)
            return c
        }
        var b = fix(block)
        b.name = "Block \(i + 1)"
        return b
    }

    // MARK: Params

    public func paramDefs(forKind kind: String) -> [ParamDef] {
        switch kind {
        case Kind.model: [
            ParamDef(key: "n_embd", label: "Width (n_embd)", kind: .int(min: 16, max: 512, step: 16), defaultValue: .int(128),
                     help: "Size of the vector that represents each token as it flows through the model."),
            ParamDef(key: "block_size", label: "Context length", kind: .int(min: 8, max: 256, step: 8), defaultValue: .int(64),
                     help: "How many previous characters the model can look at."),
            ParamDef(key: "dropout", label: "Dropout", kind: .double(min: 0, max: 0.5), defaultValue: .double(0),
                     help: "Randomly zeroes activations during training to fight overfitting."),
            ParamDef(key: "bias", label: "Bias in Linear/LayerNorm", kind: .bool, defaultValue: .bool(true),
                     help: "Adds a learned offset to linear layers and LayerNorms."),
            ParamDef(key: "tie_weights", label: "Tie input and output embeddings", kind: .bool, defaultValue: .bool(true),
                     help: "The output head reuses the token embedding matrix."),
        ]
        case Kind.block: [
            ParamDef(key: "norm", label: "LayerNorm placement", kind: .choice(["pre", "post"]), defaultValue: .choice("pre"),
                     help: "Pre-norm (GPT-2) normalizes before each sub-layer; post-norm (original Transformer) after the residual add."),
            ParamDef(key: "residual_attn", label: "Residual around attention", kind: .bool, defaultValue: .bool(true),
                     help: "Adds the attention output to its input. Turn off to see why residuals matter."),
            ParamDef(key: "residual_mlp", label: "Residual around MLP", kind: .bool, defaultValue: .bool(true),
                     help: "Adds the MLP output to its input."),
        ]
        case Kind.attention: [
            ParamDef(key: "n_head", label: "Heads", kind: .int(min: 1, max: 16, step: 1), defaultValue: .int(4),
                     help: "Number of independent attention patterns. Must divide the width."),
        ]
        case Kind.mlp: [
            ParamDef(key: "mult", label: "Hidden size × width", kind: .int(min: 1, max: 8, step: 1), defaultValue: .int(4),
                     help: "The MLP expands each token to mult × n_embd, applies the activation, and projects back."),
        ]
        case Kind.activation: [
            ParamDef(key: "fn", label: "Function", kind: .choice(["gelu", "relu", "silu"]), defaultValue: .choice("gelu"),
                     help: "The non-linearity. Without one, the whole MLP collapses to a single linear map."),
        ]
        case Kind.layerNorm: [
            ParamDef(key: "enabled", label: "Enabled", kind: .bool, defaultValue: .bool(true),
                     help: "Rescales each token vector to zero mean and unit variance, then applies a learned scale and shift."),
        ]
        default: []
        }
    }

    public func explain(kind: String) -> String {
        switch kind {
        case Kind.model: "The whole model: characters in, next-character probabilities out."
        case Kind.embedding: "Looks up a learned vector for each character."
        case Kind.posEmbedding: "Adds a learned vector for each position, so order matters."
        case Kind.block: "One transformer block: attention lets tokens talk, the MLP lets each token think."
        case Kind.layerNorm: "Keeps the numbers in a stable range."
        case Kind.attention: "Each token looks back at earlier tokens and pulls in what it finds relevant."
        case Kind.heads: "Each head computes its own pattern of who looks at whom."
        case Kind.mlp: "A small two-layer network applied to every token on its own."
        case Kind.linear: "Multiplies by a learned weight matrix."
        case Kind.activation: "The non-linear bend that lets the network learn more than straight lines."
        default: ""
        }
    }

    public func structuralEdits(for component: Component, in spec: ModelSpec) -> Set<StructuralEdit> {
        guard component.kind == Kind.block else { return [] }
        let n = blocks(spec).count
        var s: Set<StructuralEdit> = [.move]
        if n < Self.maxBlocks { s.insert(.duplicate) }
        if n > 1 { s.insert(.remove) }
        return s
    }

    // MARK: Validation

    func blocks(_ spec: ModelSpec) -> [Component] { spec.root.children.filter { $0.kind == Kind.block } }

    public func validate(_ spec: ModelSpec) -> [SpecIssue] {
        var issues: [SpecIssue] = []
        guard spec.template == id, spec.root.kind == Kind.model else {
            return [SpecIssue(.error, "Not a transformer spec.")]
        }
        spec.root.walk { c, _ in
            for def in paramDefs(forKind: c.kind) {
                guard let v = c.params[def.key] else {
                    issues.append(SpecIssue(.error, "\(c.name): missing \(def.label).", at: c.id)); continue
                }
                switch (def.kind, v) {
                case (.int(let lo, let hi, let step), .int(let x)):
                    if x < lo || x > hi || (x - lo) % step != 0 {
                        issues.append(SpecIssue(.error, "\(c.name): \(def.label) must be \(lo)–\(hi) in steps of \(step).", at: c.id))
                    }
                case (.double(let lo, let hi), let x) where x.doubleValue != nil:
                    if x.doubleValue! < lo || x.doubleValue! > hi {
                        issues.append(SpecIssue(.error, "\(c.name): \(def.label) must be \(lo)–\(hi).", at: c.id))
                    }
                case (.bool, .bool): break
                case (.choice(let opts), .choice(let x)):
                    if !opts.contains(x) { issues.append(SpecIssue(.error, "\(c.name): \(def.label) can't be \(x).", at: c.id)) }
                default:
                    issues.append(SpecIssue(.error, "\(c.name): \(def.label) has the wrong type.", at: c.id))
                }
            }
        }
        let bs = blocks(spec)
        if bs.isEmpty { issues.append(SpecIssue(.error, "The model needs at least one block.")) }
        if bs.count > Self.maxBlocks { issues.append(SpecIssue(.error, "At most \(Self.maxBlocks) blocks.")) }
        let nEmbd = spec.root.params["n_embd"]?.intValue ?? 0
        for b in bs {
            if let attn = b.children.first(where: { $0.kind == Kind.attention }),
               let h = attn.params["n_head"]?.intValue, h > 0, nEmbd % h != 0 {
                issues.append(SpecIssue(.error, "\(b.name): \(h) heads don't divide the width \(nEmbd).", at: attn.id))
            }
            if b.params["residual_attn"]?.boolValue == false && b.params["residual_mlp"]?.boolValue == false {
                issues.append(SpecIssue(.warning, "\(b.name): with both residuals off, gradients struggle to reach earlier blocks.", at: b.id))
            }
        }
        return issues
    }

    // MARK: Edits

    public func apply(_ edit: SpecEdit, to spec: ModelSpec) throws -> ModelSpec {
        var s = spec
        switch edit {
        case .setParam(let cid, let key, let value):
            guard let c = s.root.find(cid) else { throw SpecIssue(.error, "No component \(cid).") }
            guard paramDefs(forKind: c.kind).contains(where: { $0.key == key }) else {
                throw SpecIssue(.error, "\(c.name) has no setting \(key).", at: cid)
            }
            s.root.update(cid) { $0.params[key] = value }
        case .duplicate(let cid):
            guard let i = s.root.children.firstIndex(where: { $0.id == cid && $0.kind == Kind.block }) else {
                throw SpecIssue(.error, "Only blocks can be duplicated.", at: cid)
            }
            s.root.children.insert(s.root.children[i], at: i + 1)
        case .remove(let cid):
            guard let i = s.root.children.firstIndex(where: { $0.id == cid && $0.kind == Kind.block }) else {
                throw SpecIssue(.error, "Only blocks can be removed.", at: cid)
            }
            s.root.children.remove(at: i)
        case .move(let cid, let to):
            var bs = blocks(s)
            guard let from = bs.firstIndex(where: { $0.id == cid }) else { throw SpecIssue(.error, "Only blocks can be moved.", at: cid) }
            let b = bs.remove(at: from)
            bs.insert(b, at: max(0, min(to, bs.count)))
            s = replacingBlocks(s, with: bs)
        case .setRepeat(let kind, let count):
            guard kind == Kind.block else { throw SpecIssue(.error, "Only blocks repeat.") }
            var bs = blocks(s)
            let n = max(1, min(count, Self.maxBlocks))
            while bs.count < n { bs.append(bs.last ?? Self.makeBlock(index: 0)) }
            if bs.count > n { bs.removeLast(bs.count - n) }
            s = replacingBlocks(s, with: bs)
        }
        s = replacingBlocks(s, with: blocks(s))   // renumber ids
        if let err = validate(s).first(where: { $0.severity == .error }) { throw err }
        return s
    }

    func replacingBlocks(_ spec: ModelSpec, with bs: [Component]) -> ModelSpec {
        var s = spec
        let head = s.root.children.prefix { $0.kind != Kind.block }
        let tail = s.root.children.drop { $0.kind != Kind.block }.drop { $0.kind == Kind.block }
        s.root.children = Array(head) + bs.enumerated().map { Self.renumber($1, to: $0) } + Array(tail)
        return s
    }
}
