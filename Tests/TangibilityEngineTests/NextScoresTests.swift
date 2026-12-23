import Testing
import TangibilityModel
@testable import TangibilityEngine

@Suite struct NextScoresTests {
    func session() throws -> TrainingSession {
        let text = String(repeating: "to be, or not to be, that is the question. ", count: 120)
        let s = try TrainingSession(spec: TransformerTemplate().makeDefault(), corpus: text)
        for _ in 0..<3 { s.trainStep() }
        return s
    }

    @Test func coversTheVocabularyAndAgreesWithThePredictions() throws {
        let s = try session(), f = s.captureFrame()
        let n = try #require(f.nextScores)
        #expect(n.count == s.tokenizer.vocab.count)
        #expect(abs(n.reduce(0) { $0 + $1.probability } - 1) < 1e-4)
        let top = try #require(n.max { $0.logit < $1.logit }), guess = try #require(f.predictions.last?.first)
        #expect(top.token == guess.token && abs(top.probability - guess.probability) < 1e-5)
    }

    @Test func theTableHasARowPerCharacterAndTheTextUsesIt() throws {
        var spec = TransformerTemplate().makeDefault()
        spec.root.params["n_embd"] = .int(64)     // narrow enough not to be averaged
        let text = String(repeating: "to be, or not to be, that is the question. ", count: 120)
        let s = try TrainingSession(spec: spec, corpus: text), f = s.captureFrame()
        let t = try #require(f.embeddingTable), a = try #require(f.activations["wte"])
        let vocab = try #require(f.nextScores).map(\.token)
        #expect(t.rows == vocab.count)
        let r = try #require(vocab.firstIndex(of: f.tokens[0]))
        #expect((0..<t.cols).allSatisfy { abs(t[r, $0] - a[0, $0]) < 1e-6 })
    }

    @Test func thePickAlwaysHadAChance() throws {
        let s = try session()
        s.generate(prompt: "to be", maxNewTokens: 12, temperature: 0.8, topK: 5) { f in
            let n = f.nextScores ?? []
            #expect(n.filter { $0.probability > 0 }.count <= 5)
            #expect((n.first { $0.token == f.tokens.last }?.probability ?? 0) > 0)
            return true
        }
    }
}
