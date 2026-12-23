import SwiftUI
import RealityKit
import UIKit

/// Hosts the renderer's ARView and wires touch gestures to the fly camera.
struct SceneContainer: UIViewRepresentable {
    let renderer: SceneRenderer

    func makeCoordinator() -> Coordinator { Coordinator(renderer) }

    func makeUIView(context: Context) -> ARView {
        let v = renderer.arView
        let c = context.coordinator
        // The city's view outlives this container; drop the gestures of the last one.
        for g in v.gestureRecognizers ?? [] where g.name == "scene" { v.removeGestureRecognizer(g) }
        let orbit = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.orbit(_:)))
        orbit.minimumNumberOfTouches = 1; orbit.maximumNumberOfTouches = 1
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.minimumNumberOfTouches = 2; pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        let dbl = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTap(_:)))
        dbl.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        tap.require(toFail: dbl)
        for g in [orbit, pan, pinch, dbl, tap] as [UIGestureRecognizer] { g.name = "scene"; g.delegate = c; v.addGestureRecognizer(g) }
        v.isAccessibilityElement = true
        v.accessibilityIdentifier = "scene"
        v.accessibilityLabel = "3D transformer scene"
        return v
    }

    func updateUIView(_ uiView: ARView, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let r: SceneRenderer
        init(_ r: SceneRenderer) { self.r = r }

        @objc func orbit(_ g: UIPanGestureRecognizer) {
            if g.state == .began { r.onTouch?() }
            let t = g.translation(in: g.view); g.setTranslation(.zero, in: g.view)
            if r.inRoom { return }   // the model stays put; you move
            r.camera.orbit(dx: Float(t.x), dy: Float(t.y)); r.camera.apply(to: r.cameraEntity)
        }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            if g.state == .began { r.onTouch?() }
            let t = g.translation(in: g.view); g.setTranslation(.zero, in: g.view)
            if r.inRoom { return }   // the model stays put; you move
            r.camera.pan(dx: Float(t.x), dy: Float(t.y)); r.camera.apply(to: r.cameraEntity)
        }
        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            if g.state == .began { r.onTouch?() }
            if r.inRoom { return }
            r.camera.dolly(scale: Float(g.scale)); g.scale = 1; r.camera.apply(to: r.cameraEntity)
        }
        @objc func tap(_ g: UITapGestureRecognizer) {
            r.onTouch?()
            if let h = r.hit(at: g.location(in: g.view)) { r.onTap?(h) }
        }
        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            if let h = r.hit(at: g.location(in: g.view)) { r.onDoubleTap?(h) }
        }
        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
            (a is UIPinchGestureRecognizer || b is UIPinchGestureRecognizer)
        }
    }
}
