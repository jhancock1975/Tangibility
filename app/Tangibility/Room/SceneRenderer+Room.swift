import RealityKit
import UIKit
import simd
import TangibilityModel
import TangibilityScene

/// Room mode: the model stands at full size in the real room and the phone is a window onto it.
/// The phone's pose is the camera, so nothing here ever turns the view; it only moves the model.
/// Which stop the person is at and the caption for what they are looking at.
struct RoomFocus: Equatable { var stop: Int; var panel: HallPanel? }

@MainActor
final class RoomState {
    let session: RoomSession
    var placement: RoomPlacement?
    var spotName: String
    var status: RoomStatus = .starting
    var glide: (from: Vec3, to: Vec3, start: Double, duration: Double)?
    /// Latest camera pose, world space.
    var pose = matrix_identity_float4x4
    init(session: RoomSession, spotName: String) { self.session = session; self.spotName = spotName }

    /// Phone height above the floor until ARKit has seen the floor.
    static let assumedEyeHeight: Float = 1.45
    var floorY: Float?
    /// What the person is looking at, and since when.
    var gaze: (id: String?, since: Double) = (nil, 0)
    var lastFocus = -10.0, reported: RoomFocus?
    /// The letter whose looking-back is drawn, by its place in the text. Nil: the last one.
    var letter: Int?, letterSince = 0.0
    /// What is on the walls now.
    var drawnLetter: (bay: String, letter: Int)?
    var lastLog = 0.0
    var settled = false
    /// Thumb controls, each -1...1: strafe right, walk forward, turn right.
    var drive = SIMD3<Float>.zero
    /// Set while the view is on glasses: the phone pitch that counts as looking level, since a phone
    /// used as a remote points at the floor.
    var levelPitch: Float?
    var onGlasses: Bool { levelPitch != nil }
    static let glassesEyeHeight: Float = 1.55

    var eye: SIMD3<Float> { SIMD3(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z) }
    var facing: SIMD3<Float> { -SIMD3(pose.columns.2.x, pose.columns.2.y, pose.columns.2.z) }
    var pitch: Float { asin(max(-1, min(1, facing.y))) }
    /// Direction of view: the phone's, or on glasses the phone's heading with its resting tilt taken out.
    var look: SIMD3<Float> {
        guard let level = levelPitch else { return facing }
        let yaw = atan2(facing.x, facing.z), p = max(-1.4, min(1.4, pitch - level))
        return [sin(yaw) * cos(p), sin(p), cos(yaw) * cos(p)]
    }
    var viewEye: SIMD3<Float> { onGlasses ? [eye.x, foot.y + Self.glassesEyeHeight, eye.z] : eye }
    var foot: Vec3 { Vec3(eye.x, floorY ?? eye.y - Self.assumedEyeHeight, eye.z) }
}

extension SceneRenderer {
    var inRoom: Bool { room != nil || follows }

    func leaveRoom() {
        room?.session.stop()
        shutDown()
    }

    func standpoint(_ name: String) -> Viewpoint? { graph?.standpoints.first { $0.name == name } }

    /// Glides the model until the named spot is under the person's feet. Their heading is untouched.
    /// False if they are already there.
    @discardableResult
    func stand(at name: String) -> Bool {
        guard let s = room, let v = standpoint(name) else { return false }
        s.spotName = name
        if let p = s.placement?.model(s.foot), s.glide == nil, abs(p.x - v.position.x) + abs(p.z - v.position.z) < 0.3 { return false }
        glide(to: v.position)
        return true
    }

    /// Turns the person on the spot, in degrees to their right.
    func turn(by degrees: Float) {
        guard let s = room else { return }
        let a = degrees * .pi / 180
        s.placement?.turnRight(sin: sin(a), cos: cos(a), foot: s.foot)
    }

    /// Back to the first stop, facing down the hall.
    func restartRoom() {
        room?.spotName = graph?.standpoints.first?.name ?? "Input"
        recenterRoom()
    }

    /// Moves the view between the phone and a pair of glasses.
    func setGlasses(_ on: Bool) {
        guard let s = room, s.onGlasses != on else { return }
        s.levelPitch = on ? s.pitch : nil
    }

    private func applyDrive(_ s: RoomState, _ dt: Double) {
        let d = s.drive
        guard d != .zero, let g = graph else { return }
        let t = Float(min(dt, 0.1))
        if d.z != 0 { turn(by: d.z * 80 * t) }
        let ahead = SIMD2(s.look.x, s.look.z), n = simd_length(ahead)
        if d.x != 0 || d.y != 0, n > 0.05 {
            s.glide = nil
            let f = ahead / n * (1.7 * t)
            s.placement?.move(Vec3(f.x * d.y - f.y * d.x, 0, f.y * d.y + f.x * d.x), foot: s.foot, within: g)
        }
    }

    private func glide(to spot: Vec3) {
        guard let s = room, let p = s.placement else { return }
        s.glide = (p.model(s.foot), spot, clock, 1.4)
    }

    /// Puts the current spot back underfoot, with the model running the way the phone points now.
    func recenterRoom() {
        guard let s = room else { return }
        s.placement = nil
        s.glide = nil
        if s.onGlasses { s.levelPitch = s.pitch }
    }

    func tickRoom(_ dt: Double) {
        guard let s = room else { return }
        let (pose, tracking) = s.session.pose(now: clock)
        var status = tracking
        if let pose {
            s.pose = pose
            if s.session.simulated { cameraEntity.setTransformMatrix(pose, relativeTo: nil) }
            if let f = s.session.floorY {   // ease, so a better floor estimate doesn't jolt the model
                let from = s.floorY ?? s.placement?.anchor.y ?? f
                s.floorY = from + (f - from) * Float(min(1, dt * 4))
            }
            // Draw the hall as soon as there is a picture, then set it down again once tracking has settled.
            if tracking == .ready, !s.settled { s.settled = true; s.placement = nil }
            if s.placement == nil {
                if let v = standpoint(s.spotName) ?? graph?.standpoints.first {
                    s.placement = RoomPlacement(anchor: s.foot, origin: v.position, facing: s.facing.vec3)
                }
                if s.placement == nil { status = .raisePhone }
            }
            if s.placement != nil {
                if let g = s.glide {
                    let t = Float(min(1, (clock - g.start) / g.duration)), e = smooth(t)
                    s.placement?.stand(at: Vec3(mixF(g.from.x, g.to.x, e), mixF(g.from.y, g.to.y, e), mixF(g.from.z, g.to.z, e)), foot: s.foot)
                    if t >= 1 { s.glide = nil }
                }
                applyDrive(s, dt)
                if let y = s.floorY { s.placement?.anchor.y = y }
                applyPlacement()
                updateFocus(s)
            }
        }
        if status != s.status { s.status = status; onRoomStatus?(status) }
        #if DEBUG
        if Self.logsRoom, clock - s.lastLog > 1 { s.lastLog = clock; logRoom(s) }
        #endif
    }

    /// Reports a new caption once the gaze has rested on something, and refreshes its live numbers
    /// every few seconds, slowly enough to read.
    private func updateFocus(_ s: RoomState) {
        guard let g = graph, let p = s.placement else { return }
        let eye = p.model(s.viewEye.vec3), ahead = p.model((s.viewEye + s.look).vec3)
        guard let stop = g.stop(at: eye) else { return }
        if s.glide == nil, g.standpoints.indices.contains(stop) { s.spotName = g.standpoints[stop].name }   // what recentring returns to
        let dir = Vec3(ahead.x - eye.x, ahead.y - eye.y, ahead.z - eye.z)
        let gaze = g.gaze(from: eye, direction: dir)
        var panel = gaze?.panel
        let bay = g.lookBacks.first { $0.covers(eye.z) }
        if let bay, let gaze, let l = bay.letter(at: gaze.point, on: gaze.panel.id), l != s.letter, clock - s.letterSince > 0.12 {
            s.letter = l; s.letterSince = clock
        }
        if let bay {
            let l = min(s.letter ?? .max, bay.letters.count - 1)
            if s.drawnLetter.map({ $0 != (bay.id, l) }) ?? true { s.drawnLetter = (bay.id, l); overlay(bay.primitives(for: l)) }
            if let id = panel?.id, let words = bay.caption(l, on: id) { panel?.body = words }
        } else if !overlayPrims.isEmpty { s.drawnLetter = nil; overlay([]) }
        var hint: TurnHint?
        if let t = g.panels.first(where: { $0.id == tourTarget }) {
            hint = panel?.id == t.id ? .ahead : Self.hint(from: eye, looking: dir, to: g.target(t, from: eye))
        }
        if hint != turnHint { turnHint = hint; onTurnHint?(hint) }
        if panel?.id != s.gaze.id { s.gaze = (panel?.id, clock) }
        // While writing, the caption names the letter on the wall, so it can't lag behind it.
        let writing = g.pulses.contains { $0.id.hasPrefix("room.back") }
        let moved = panel?.id == s.reported?.panel?.id && s.letterSince > s.lastFocus && clock - s.letterSince > 0.25
        let changed = (panel?.id != s.reported?.panel?.id && clock - s.gaze.since > 0.25) || moved
        let stale = panel?.id == s.reported?.panel?.id && clock - s.lastFocus > (writing ? 0.2 : 3)
        guard changed || stale || stop != s.reported?.stop else { return }
        let f = RoomFocus(stop: stop, panel: changed || stale || s.reported == nil ? panel : s.reported?.panel)
        if changed || stale { s.lastFocus = clock }
        if f != s.reported { s.reported = f; onRoomFocus?(f) }
    }

    #if DEBUG
    /// --room-log prints one line a second. Numbers only; never anything the camera sees.
    static let logsRoom = ProcessInfo.processInfo.arguments.contains("--room-log")
    private func logRoom(_ s: RoomState) {
        let f = arView.session.currentFrame
        // Is there really a picture? Only the average and spread of brightness leave this function.
        arView.snapshot(saveToHDR: false) { img in
            guard let cg = img?.cgImage else { print("ROOM picture=none"); return }
            var px = [UInt8](repeating: 0, count: 24 * 24 * 4)
            CGContext(data: &px, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 96, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(cg, in: CGRect(x: 0, y: 0, width: 24, height: 24))
            let v = stride(from: 0, to: px.count, by: 4).map { (Float(px[$0]) + Float(px[$0 + 1]) + Float(px[$0 + 2])) / 3 }
            let mean = v.reduce(0, +) / Float(v.count)
            let spread = (v.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(v.count)).squareRoot()
            print("ROOM picture mean=\(Int(mean)) spread=\(Int(spread))")
        }
        print("ROOM status=\(s.status) frame=\(f != nil) tracking=\(f.map { "\($0.camera.trackingState)" } ?? "-") mode=\(arView.cameraMode)",
              "eye=\(s.eye) facing=\(s.facing) floor=\(s.floorY.map { "\($0)" } ?? "-") planes=\(f?.anchors.count ?? 0)",
              "glasses=\(followerFPS.map { Int($0) }) out=\(graph?.primitives.first { $0.id == "room.out.char" }?.text ?? "-") placed=\(s.placement != nil) shown=\(content.isEnabled) at=\(content.position) fps=\(Int(fps)) lod=\(maxLOD) parts=\(records.count)")
    }
    #endif

    private func applyPlacement() {
        guard let s = room, let p = s.placement else { return }
        content.transform = Transform(scale: .one,
                                      rotation: simd_quatf(angle: atan2(p.sin, p.cos), axis: [0, 1, 0]),
                                      translation: p.world(.zero).simd)
        content.isEnabled = !s.onGlasses
    }

    /// Which way to turn to face `target`. Model space, where +X is on the left of someone facing +Z.
    static func hint(from eye: Vec3, looking d: Vec3, to target: Vec3) -> TurnHint {
        let to = SIMD3(target.x - eye.x, target.y - eye.y, target.z - eye.z), v = d.simd
        var yaw = atan2(to.x, to.z) - atan2(v.x, v.z)      // positive is to the left
        if yaw > .pi { yaw -= 2 * .pi } else if yaw < -.pi { yaw += 2 * .pi }
        let up = atan2(to.y, simd_length(SIMD2(to.x, to.z))) - atan2(v.y, simd_length(SIMD2(v.x, v.z)))
        // Straight overhead has no useful heading.
        let steep = abs(atan2(to.y, simd_length(SIMD2(to.x, to.z)))) > 1.0
        if !steep, abs(yaw) > 0.4 { return abs(yaw) > 2.4 ? .behind : yaw > 0 ? .left : .right }
        if abs(up) > 0.35 { return up > 0 ? .up : .down }
        return .ahead
    }

    /// Draws what `leader` sees, from this eye.
    func follow(_ leader: SceneRenderer) {
        clock = leader.clock
        if overlaySeen != leader.overlayVersion { overlaySeen = leader.overlayVersion; overlay(leader.overlayPrims) }
        guard let s = leader.room, s.placement != nil else { content.isEnabled = false; return }
        content.transform = leader.content.transform
        content.isEnabled = true
        let f = s.look, right = simd_normalize(simd_cross(f, [0, 1, 0])), eye = s.viewEye + right * eyeOffset
        cameraEntity.look(at: eye + f, from: eye, relativeTo: nil)
    }

}
