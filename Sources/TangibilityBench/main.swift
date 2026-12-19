// Times training steps of the default transformer. Native: `swift run -c release TangibilityBench [steps]`.
// Wasm: see scripts/bench-wasm.sh.
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import TangibilityModel
import TangibilityEngine

let args = CommandLine.arguments
let steps = args.count > 1 ? Int(args[1]) ?? 20 : 20

// Synthetic corpus: speed does not depend on the text, and Wasm has no file access by default.
var rng: UInt64 = 42
let alphabet = Array("abcdefghijklmnopqrstuvwxyz ABCDEFGHIJKLMNOPQRSTUVWXYZ,.;:!?'\n")
var corpus = ""
for _ in 0..<100_000 {
    rng = rng &* 6364136223846793005 &+ 1442695040888963407
    corpus.append(alphabet[Int(rng >> 33) % alphabet.count])
}

func seconds(_ d: Duration) -> Double { Double(d.components.seconds) + Double(d.components.attoseconds) * 1e-18 }

do {
    let spec = TransformerTemplate().makeDefault()
    let session = try TrainingSession(spec: spec, corpus: corpus)
    print("params \(session.parameterCount), vocab \(session.tokenizer.vocab.count)")
    _ = session.trainStep()   // warm-up: pools buffers
    let t0 = ContinuousClock.now
    var loss: Float = 0
    for _ in 0..<steps { loss = session.trainStep() }
    let per = seconds(t0.duration(to: .now)) / Double(steps) * 1000
    print("steps \(steps)  loss \(loss)  ms/step \(Double(Int(per * 10)) / 10)")
} catch {
    print("error: \(error)")
}
