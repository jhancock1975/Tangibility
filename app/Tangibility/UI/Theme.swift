import SwiftUI

enum Theme {
    static let gold = Color(red: 1.0, green: 0.74, blue: 0.36)
    static let turquoise = Color(red: 0.15, green: 0.82, blue: 0.78)
    static let marble = Color(red: 0.96, green: 0.93, blue: 0.88)
    static let ink = Color(red: 0.16, green: 0.12, blue: 0.10)
    static let runColors: [Color] = [
        Color(red: 0.10, green: 0.62, blue: 0.62), Color(red: 0.93, green: 0.55, blue: 0.15),
        Color(red: 0.45, green: 0.35, blue: 0.85), Color(red: 0.85, green: 0.25, blue: 0.40),
        Color(red: 0.30, green: 0.65, blue: 0.25), Color(red: 0.25, green: 0.45, blue: 0.80),
    ]
    static func runColor(_ i: Int) -> Color { runColors[i % runColors.count] }
}

extension Float {
    var lossText: String { String(format: "%.3f", self) }
}

func paramsText(_ n: Int) -> String {
    n >= 1_000_000 ? String(format: "%.2fM", Double(n) / 1e6) : (n >= 1000 ? String(format: "%.1fk", Double(n) / 1e3) : "\(n)")
}
