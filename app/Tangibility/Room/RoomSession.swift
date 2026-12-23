import ARKit
import AVFoundation
import RealityKit
import simd

enum RoomStatus: Equatable {
    case starting, raisePhone, moveSlowly, ready, cameraDenied, failed
    var message: String? {
        switch self {
        case .starting: "Starting the camera…"
        case .raisePhone: "Hold the phone up and look straight ahead."
        case .moveSlowly: "Finding the floor. Move the phone gently side to side."
        case .ready: nil
        case .cameraDenied: "Tangibility needs the camera to put the model in your room."
        case .failed: "The camera didn't start. Close this view and try again."
        }
    }
}

/// Where the phone is in the room. ARKit on a phone; a fixed pose in the simulator, which has no camera.
@MainActor
final class RoomSession {
    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }

    let simulated: Bool
    /// Camera-to-world, used when `simulated`.
    var simulatedPose = matrix_identity_float4x4
    /// Height of the floor once ARKit has found it (world space).
    private(set) var floorY: Float?
    private weak var view: ARView?
    private var startedAt = 0.0
    private var lastFloorScan = -1.0

    init(view: ARView, simulated: Bool) { self.view = view; self.simulated = simulated }

    static func requestCamera() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    func start(now: Double) {
        startedAt = now
        guard !simulated, let view else { return }
        let c = ARWorldTrackingConfiguration()
        c.worldAlignment = .gravity
        c.planeDetection = [.horizontal]
        view.session.run(c, options: [.resetTracking, .removeExistingAnchors])
    }

    func stop() { if !simulated { view?.session.pause() } }

    /// Current camera pose, or nil while there is none to trust.
    func pose(now: Double) -> (pose: simd_float4x4?, status: RoomStatus) {
        if simulated { return (simulatedPose, .ready) }
        guard let frame = view?.session.currentFrame else { return (nil, now - startedAt > 8 ? .failed : .starting) }
        if now - lastFloorScan > 0.25 { lastFloorScan = now; findFloor(frame) }
        switch frame.camera.trackingState {
        case .normal: return (frame.camera.transform, .ready)
        case .limited: return (frame.camera.transform, .moveSlowly)
        case .notAvailable: return (nil, .starting)
        }
    }

    /// The lowest plane ARKit calls a floor, else the lowest one at a believable distance below the phone.
    private func findFloor(_ frame: ARFrame) {
        let camY = frame.camera.transform.columns.3.y
        var floor: Float?, guess: Float?
        for case let a as ARPlaneAnchor in frame.anchors where a.alignment == .horizontal {
            let y = (a.transform * SIMD4(a.center, 1)).y
            if case .floor = a.classification { floor = min(floor ?? y, y) }
            else if (0.9...2.3).contains(camY - y) { guess = min(guess ?? y, y) }
        }
        if let f = floor ?? guess { floorY = f }
    }
}
