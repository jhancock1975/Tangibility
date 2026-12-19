import RealityKit
import simd
import TangibilityModel

/// Orbit/fly camera. State is a focus point, a distance and yaw/pitch of the view direction.
/// yaw 0 looks down +Z, positive yaw turns toward +X; pitch > 0 looks up.
@MainActor
final class FlyCamera {
    var focus = SIMD3<Float>(0, 3, 40)
    var dist: Float = 60
    var yaw: Float = 0.5
    var pitch: Float = -0.4
    let minDist: Float = 1.5, maxDist: Float = 500

    private struct Flight { var fromPos, fromTarget, toPos, toTarget: SIMD3<Float>; var start: Double; var duration: Double }
    private var flight: Flight?
    var isFlying: Bool { flight != nil }
    func cancelFlight() { flight = nil }

    var forward: SIMD3<Float> {
        SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
    }
    var position: SIMD3<Float> { focus - forward * dist }
    var right: SIMD3<Float> { simd_normalize(simd_cross(forward, [0, 1, 0])) }

    func set(position: SIMD3<Float>, target: SIMD3<Float>) {
        let f = target - position
        let d = max(simd_length(f), 0.01)
        focus = target; dist = d
        yaw = atan2(f.x, f.z); pitch = asin(max(-1, min(1, f.y / d)))
    }

    func orbit(dx: Float, dy: Float) {
        flight = nil
        yaw -= dx * 0.0055
        pitch = max(-1.45, min(1.45, pitch - dy * 0.0055))
    }

    func pan(dx: Float, dy: Float) {
        flight = nil
        let r = right, u = simd_cross(r, forward)
        focus += (-dx * r + dy * u) * (dist * 0.0016)
    }

    /// Pinch: spreading moves forward, pinching moves back. Pushes through the focus point.
    func dolly(scale s: Float) {
        guard s > 0.01 else { return }
        flight = nil
        let newDist = dist / s
        if newDist < minDist {
            let pos = position + forward * (dist - newDist)
            dist = minDist
            focus = pos + forward * dist
        } else {
            dist = min(maxDist, newDist)   // focus stays; the camera slides along the view axis
        }
    }

    func fly(toPosition p: SIMD3<Float>, target t: SIMD3<Float>, now: Double, duration: Double = 1.2) {
        flight = Flight(fromPos: position, fromTarget: focus, toPos: p, toTarget: t, start: now, duration: max(0.01, duration))
    }

    /// Advance the flight; returns true while the pose changed.
    func update(now: Double) -> Bool {
        guard let f = flight else { return false }
        let t = Float(min(1, max(0, (now - f.start) / f.duration)))
        let e = t * t * t * (t * (t * 6 - 15) + 10)
        set(position: simd_mix(f.fromPos, f.toPos, SIMD3(repeating: e)), target: simd_mix(f.fromTarget, f.toTarget, SIMD3(repeating: e)))
        if t >= 1 { flight = nil }
        return true
    }

    func apply(to camera: Entity) {
        camera.look(at: focus, from: position, relativeTo: nil)
    }
}
