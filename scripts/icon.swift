// Draws the app icon: the hall seen from the door, with a letter at the far end.
//   swift scripts/icon.swift app/Tangibility/Assets.xcassets/AppIcon.appiconset
import AppKit
import CoreText

let S: CGFloat = 1024, mid = CGPoint(x: 512, y: 480)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }
func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

enum Look: String, CaseIterable { case light = "AppIcon", dark = "AppIcon-dark", tinted = "AppIcon-tinted" }

func draw(_ look: Look) -> CGImage {
    let c = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let grey = look == .tinted
    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        if grey { let l = min(1, 0.35 * r + 0.5 * g + 0.15 * b + 0.12); return rgb(l, l, l, a) }
        return rgb(r, g, b, a)
    }
    func glow(_ center: CGPoint, _ radius: CGFloat, _ inner: CGColor, _ outer: CGColor) {
        let g = CGGradient(colorsSpace: space, colors: [inner, outer] as CFArray, locations: [0, 1])!
        c.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
    }
    switch look {
    case .light: glow(mid, 760, rgb(0.05, 0.42, 0.46), rgb(0.01, 0.09, 0.15))
    case .dark: glow(mid, 700, rgb(0.02, 0.22, 0.25), rgb(0.0, 0.02, 0.04))
    case .tinted: glow(mid, 700, rgb(0.16, 0.16, 0.16), rgb(0.02, 0.02, 0.02))
    }

    // Depth 1 is the near edge of the picture, larger is further away.
    let halfW: CGFloat = 640, halfH: CGFloat = 640
    func at(_ x: CGFloat, _ y: CGFloat, _ depth: CGFloat) -> CGPoint { CGPoint(x: mid.x + x * halfW / depth, y: mid.y + y * halfH / depth) }

    // The floor catches the light from the far end.
    let floor: CGFloat = -0.74
    let ground = CGMutablePath()
    ground.addLines(between: [at(-1, floor, 0.8), at(1, floor, 0.8), at(1, floor, 3), at(-1, floor, 3)])
    ground.closeSubpath()
    c.saveGState()
    c.addPath(ground); c.clip()
    let shine = CGGradient(colorsSpace: space, colors: [color(1, 0.72, 0.25, 0.75), color(0.1, 0.6, 0.6, 0.10)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(shine, start: at(0, floor, 3), end: CGPoint(x: mid.x, y: 0), options: [])
    c.restoreGState()

    // Both walls: rows of numbers, gold for positive and blue for negative.
    var seed: UInt64 = 5
    func random() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((seed >> 40) & 0xFFFF) / 65535 }
    for side in [CGFloat(-1), 1] {
        for depth in [CGFloat(1.36), 1.58, 2.02, 2.3] {
            for row in 0..<5 {
                let v = random() * 2 - 1, size = (0.45 + 0.55 * abs(v)) * 150 / depth, p = at(side, -0.5 + CGFloat(row) * 0.27, depth)
                c.setFillColor(v > 0 ? color(1, 0.72, 0.22) : color(0.20, 0.50, 1))
                c.fillEllipse(in: CGRect(x: p.x - size * 0.27, y: p.y - size / 2, width: size * 0.54, height: size))
            }
        }
    }

    // Doorways, far to near: open at the bottom, standing on the floor.
    for (i, depth) in [CGFloat(2.75), 1.8, 1.2].enumerated() {
        let w = 96 / depth, l = at(-1, floor, depth), r = at(1, 0.80, depth), radius = (r.x - l.x) * 0.24
        let path = CGMutablePath()
        path.move(to: l)
        path.addArc(tangent1End: CGPoint(x: l.x, y: r.y), tangent2End: CGPoint(x: mid.x, y: r.y), radius: radius)
        path.addArc(tangent1End: r, tangent2End: CGPoint(x: r.x, y: l.y), radius: radius)
        path.addLine(to: CGPoint(x: r.x, y: l.y))
        let k = [CGFloat(1.0), 0.8, 0.55][i]
        c.saveGState()
        c.setShadow(offset: .zero, blur: 50 / depth + 10, color: color(0.15, 1, 0.92, 0.7))
        c.setStrokeColor(color(mix(0.0, 0.70, k), mix(0.5, 1, k), mix(0.52, 0.96, k)))
        c.setLineWidth(w); c.setLineCap(.round); c.addPath(path); c.strokePath()
        c.restoreGState()
    }

    // The letter at the end.
    c.saveGState()
    c.setBlendMode(.plusLighter)
    glow(mid, 300, color(1, 0.62, 0.12, 0.55), rgb(0, 0, 0, 0))
    c.restoreGState()
    let base = NSFont.systemFont(ofSize: 400, weight: .black)
    let font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: 400) ?? base
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "T", attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(1, 0.84, 0.36)]))
    let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    c.setShadow(offset: .zero, blur: 40, color: color(1, 0.65, 0.1, 0.9))
    c.textPosition = CGPoint(x: mid.x - box.midX, y: mid.y - box.midY)
    CTLineDraw(line, c)
    return c.makeImage()!
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
for look in Look.allCases {
    let png = NSBitmapImageRep(cgImage: draw(look)).representation(using: .png, properties: [:])!
    try! png.write(to: out.appendingPathComponent("\(look.rawValue).png"))
}
