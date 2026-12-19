/// Character-level tokenizer: the vocabulary is the sorted set of characters in the corpus.
public final class CharTokenizer {
    public let vocab: [Character]
    private let index: [Character: Int]

    public init(corpus: String) {
        vocab = Set(corpus).sorted()
        index = Dictionary(uniqueKeysWithValues: vocab.enumerated().map { ($1, $0) })
    }

    /// Characters outside the vocabulary are skipped.
    public func encode(_ text: String) -> [Int] { text.compactMap { index[$0] } }
    public func decode(_ ids: [Int]) -> String { String(ids.map { vocab[$0] }) }

    /// How a token is drawn in the scene: newline as a return mark, space as an open box.
    public func display(_ id: Int) -> String { Self.display(vocab[id]) }
    public static func display(_ c: Character) -> String {
        switch c {
        case "\n": "⏎"
        case " ": "␣"
        default: String(c)
        }
    }
}
