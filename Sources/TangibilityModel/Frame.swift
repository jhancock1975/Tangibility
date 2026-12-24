// What the engine reports while training or generating. The scene lays this
// out and both renderers draw it. Every number is real engine output.

public struct Matrix: Codable, Hashable, Sendable {
    public var rows: Int
    public var cols: Int
    /// Row-major, rows * cols values.
    public var data: [Float]
    public init(rows: Int, cols: Int, data: [Float]) {
        precondition(data.count == rows * cols)
        self.rows = rows; self.cols = cols; self.data = data
    }
    public subscript(r: Int, c: Int) -> Float { data[r * cols + c] }
}

public struct TokenGuess: Codable, Hashable, Sendable {
    public var token: String
    public var probability: Float
    public init(token: String, probability: Float) { self.token = token; self.probability = probability }
}

/// One character's raw score (logit) and the chance it became.
public struct TokenScore: Codable, Hashable, Sendable {
    public var token: String
    public var logit: Float
    public var probability: Float
    public init(token: String, logit: Float, probability: Float) { self.token = token; self.logit = logit; self.probability = probability }
}

public struct Frame: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Sendable { case training, inference }
    public var phase: Phase
    public var step: Int
    /// Training loss of the last step (nil during pure inference).
    public var loss: Float?
    public var valLoss: Float?
    public var learningRate: Float?
    public var tokensPerSecond: Float?
    /// The probe sequence (training) or the prompt + generated text so far (inference).
    public var tokens: [String]
    /// In inference, index of the token just produced; nil in training.
    public var newTokenIndex: Int?
    /// Output of each component for the sequence, keyed by Component.id,
    /// T x width (width may be downsampled for display; at most 64 columns).
    public var activations: [String: Matrix]
    /// Attention weights per head, keyed by the attention Component.id: [head] T x T.
    public var attention: [String: [Matrix]]
    /// Top next-token guesses per position (at most 5 each).
    public var predictions: [[TokenGuess]]
    /// Every character in the vocabulary, in a fixed order, scored as what comes after the last token read.
    /// In inference the chances are the ones the pick was drawn from (temperature and top-k applied).
    /// In training they are at temperature 1, or what writing would use if `Studio.previewTemperature` is set.
    public var nextScores: [TokenScore]?
    /// The token embedding table itself: one row per character, in `nextScores` order (width downsampled).
    public var embeddingTable: Matrix?
    /// L2 norm of the gradient of each parameter-owning component (training only).
    public var gradNorms: [String: Float]

    public init(phase: Phase, step: Int, loss: Float? = nil, valLoss: Float? = nil,
                learningRate: Float? = nil, tokensPerSecond: Float? = nil,
                tokens: [String], newTokenIndex: Int? = nil,
                activations: [String: Matrix] = [:], attention: [String: [Matrix]] = [:],
                predictions: [[TokenGuess]] = [], gradNorms: [String: Float] = [:]) {
        self.phase = phase; self.step = step; self.loss = loss; self.valLoss = valLoss
        self.learningRate = learningRate; self.tokensPerSecond = tokensPerSecond
        self.tokens = tokens; self.newTokenIndex = newTokenIndex
        self.activations = activations; self.attention = attention
        self.predictions = predictions; self.gradNorms = gradNorms
    }
}

/// One training run of one spec: what architecture mode compares.
public struct RunRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var spec: ModelSpec
    public var parameterCount: Int
    /// (step, train loss), and periodic (step, val loss).
    public var trainLoss: [LossPoint]
    public var valLoss: [LossPoint]
    public var samples: [String]
    public init(id: String, label: String, spec: ModelSpec, parameterCount: Int,
                trainLoss: [LossPoint] = [], valLoss: [LossPoint] = [], samples: [String] = []) {
        self.id = id; self.label = label; self.spec = spec; self.parameterCount = parameterCount
        self.trainLoss = trainLoss; self.valLoss = valLoss; self.samples = samples
    }
}

public struct LossPoint: Codable, Hashable, Sendable {
    public var step: Int
    public var loss: Float
    public init(step: Int, loss: Float) { self.step = step; self.loss = loss }
}
