import TangibilityModel

/// The words for each part of the hall, written for someone who has never seen a transformer.
/// Anything specific ("looks hardest at...") is read from the frame, never made up.
enum HallGuide {
    static func name(_ t: String) -> String {
        switch t { case "\n", "\\n", "⏎", "↵": "a line break"; case " ", "_", "␣", "⎵": "a space"; default: "“\(t)”" }
    }
    static func percent(_ p: Float) -> String { p < 0.01 ? "under 1%" : "\(Int(p * 100 + 0.5))%" }

    static func input(_ n: Int, new: String?) -> String {
        if let new { return "What it has written so far. The gold tile, \(name(new)), was just picked at the far end and sent back here, so the model can read its own words and add the next one." }
        return "\(n > 0 ? "\(n) characters" : "A piece") of Shakespeare, one per tile. The model's only job is to guess which character comes next."
    }
    static func table(_ n: Int, tied: Bool) -> String {
        "The model can't use letters, only numbers. This is its look-up table: \(n > 0 ? "\(n) rows, " : "")one per character, each a list of numbers it has learned. A letter flies in, finds its row, and takes a copy of it.\(tied ? " The same table is used again at the far end to turn numbers back into letters." : "")"
    }
    static let wte = "The rows the text picked up, side by side. Each column of dots is one letter from the text. Gold is positive, blue is negative, bigger is stronger."
    static let wpe = "Order matters, so every position in the text gets its own list of numbers too: 1st letter, 2nd letter and so on. These are added to the letters' numbers."

    static func head(_ m: Matrix?, _ tokens: [String], _ letter: Int? = nil) -> String {
        let how = "Each row is a letter. Bright squares are the earlier letters it is looking back at. The dark corner is the future, which it isn't allowed to see."
        guard let m, m.rows > 0, m.rows == tokens.count, m.cols == m.rows else { return how }
        let r = letter ?? m.rows - 1
        let who = r == m.rows - 1 ? "the last letter" : "letter \(r + 1)"
        return how + " Right now \(who), \(name(tokens[r])), looks hardest at \(hardest(m, tokens, r)). That shows where it looked, not why."
    }
    private static func hardest(_ m: Matrix, _ tokens: [String], _ r: Int) -> String {
        let best = (0...r).max { m[r, $0] < m[r, $1] } ?? r
        return "\(best == r ? "itself" : "\(name(tokens[best])), \(r - best) back") (\(percent(m[r, best])))"
    }
    static func lookBack(_ tokens: [String], _ r: Int, _ heads: [LookBack.Head]) -> String {
        let after = tokens.count - 1 - r
        let who = "The gold one is \(name(tokens[r])), letter \(r + 1) of \(tokens.count). "
        let hidden = after == 0 ? " It's the last letter, so it can see them all."
            : " The \(after == 1 ? "letter" : "\(after) letters") after it \(after == 1 ? "is" : "are") greyed out. It has to guess what comes next, so it can't peek."
        if r == 0 { return who + "It's the first, so it has only itself to look at." + hidden }
        let looks = heads.prefix(2).map { "Head \($0.index + 1) looks hardest at \(hardest($0.weights, tokens, r))." }.joined(separator: " ")
        return who + "Lines run back to the letters it looks at, thicker for harder. " + looks + hidden
    }
    static let mlp = "Attention gathered clues from other letters. These neurons now work on each letter by itself. Each column is a letter, each row a small group of neurons. Bigger dots are firing harder."
    static func passedOn(_ next: String) -> String {
        "The model's notes on each letter so far, after this block added to them. They go along the bright tube overhead to \(next)."
    }
    static let stream = "The main line. The notes on every letter travel along this tube from the text to the final guess. Every letter moves forward at the same time. Blocks read the notes and add to them. The moving lights show letters on their way."
    /// The top `n`, most likely first.
    static func top(_ s: [TokenScore], _ n: Int = 3) -> [TokenScore] { Array(s.sorted { $0.logit > $1.logit }.prefix(n)) }
    static func tenth(_ v: Float) -> String {
        let t = Int((abs(v) * 10).rounded())
        return (v < 0 && t > 0 ? "−" : "") + "\(t / 10).\(t % 10)"
    }
    static func scores(_ s: [TokenScore], after last: String?) -> String {
        guard !s.isEmpty else { return "One row for each character the model knows. Scores appear once it starts learning." }
        let list = top(s).map { "\(name($0.token)) \(tenth($0.logit))" }.joined(separator: ", ")
        return "The notes\(last.map { " on the last letter, \(name($0))," } ?? "") become a score for each of the \(s.count) characters it knows, one per row. Gold is above zero, blue is below. Highest now: \(list)."
    }
    static func chances(_ s: [TokenScore]) -> String {
        guard !s.isEmpty else { return "The same rows, as chances that add up to 100%." }
        let list = top(s).map { "\(name($0.token)) \(percent($0.probability))" }.joined(separator: ", ")
        return "The same characters in the same rows, but the scores are now chances that add up to 100%. A slightly higher score becomes a much bigger chance: \(list). Slide toward Daring to even them out. Follow the lines to the end wall."
    }
    static func picked(_ t: String, _ s: [TokenScore]) -> String {
        let p = s.first { $0.token == t }.map { " It had a \(percent($0.probability)) chance." } ?? ""
        return "It picked \(name(t)).\(p) The pick is a weighted roll of the dice, so it isn't always the favourite. Now the letter flies back to the start and joins the text."
    }
    static func guess(_ s: [TokenScore], after last: String?) -> String {
        guard let t = top(s, 1).first else { return "The likeliest characters appear here once the model starts learning." }
        return "\(last.map { "After \(name($0)), the" } ?? "The") model's favourite is \(name(t.token)) (\(percent(t.probability))). It is practising on Shakespeare now, so it only guesses. Tap Write to see it write."
    }
}

public extension SceneGraph {
    /// The panel a person at `eye` looking along `direction` (model space) is looking at.
    func panel(from eye: Vec3, direction d: Vec3, within reach: Float = 5) -> HallPanel? { gaze(from: eye, direction: d, within: reach)?.panel }

    /// The same, with the spot on it.
    func gaze(from eye: Vec3, direction d: Vec3, within reach: Float = 5) -> (panel: HallPanel, point: Vec3)? {
        let n = (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot()
        guard n > 1e-6 else { return nil }
        let e = [eye.x, eye.y, eye.z], v = [d.x / n, d.y / n, d.z / n]
        var best: (HallPanel, Float)?
        for p in panels {
            let lo = [p.min.x, p.min.y, p.min.z], hi = [p.max.x, p.max.y, p.max.z]
            var near: Float = 0, far = reach
            for i in 0..<3 {
                if abs(v[i]) < 1e-6 { if e[i] < lo[i] || e[i] > hi[i] { near = .infinity }; continue }
                let a = (lo[i] - e[i]) / v[i], b = (hi[i] - e[i]) / v[i]
                near = Swift.max(near, Swift.min(a, b)); far = Swift.min(far, Swift.max(a, b))
            }
            if near <= far, near < (best?.1 ?? .infinity) { best = (p, near) }
        }
        return best.map { ($0.0, Vec3(eye.x + v[0] * $0.1, eye.y + v[1] * $0.1, eye.z + v[2] * $0.1)) }
    }

    /// Where to point someone at `eye` who should look at a panel: its middle, or for a long one the
    /// part beside them.
    func target(_ p: HallPanel, from eye: Vec3) -> Vec3 {
        let long = p.max.z - p.min.z > 6
        return Vec3((p.min.x + p.max.x) / 2, (p.min.y + p.max.y) / 2,
                    long ? Swift.max(p.min.z, Swift.min(p.max.z, eye.z)) : (p.min.z + p.max.z) / 2)
    }

    /// Index of the stop nearest to `eye`.
    func stop(at eye: Vec3) -> Int? {
        standpoints.indices.min { abs(standpoints[$0].position.z - eye.z) < abs(standpoints[$1].position.z - eye.z) }
    }
}
