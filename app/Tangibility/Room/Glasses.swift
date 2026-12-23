import RealityKit
import SwiftUI
import UIKit

/// The screen iOS hands the app when video glasses are plugged in (or a TV; iOS can't tell them apart).
/// Glasses don't tell an iPhone app where the head is, so the phone steers the view.
@Observable
final class GlassesLink {
    private(set) var scene: ObjectIdentifier?
    /// Two pictures side by side, one per eye.
    private(set) var stereo = false
    @ObservationIgnored var onChange: (() -> Void)?
    var isConnected: Bool { scene != nil }

    /// Glasses in 3D mode report a double-width screen, 3840x1080. The widest ordinary monitor is 32:9 too,
    /// but at 1440 lines or more.
    static func isStereo(pixels s: CGSize) -> Bool { s.height > 0 && s.height <= 1200 && s.width / s.height > 3 }

    func attach(_ id: ObjectIdentifier, pixels: CGSize) {
        guard scene == nil || scene == id else { return }
        var s = Self.isStereo(pixels: pixels)
        #if DEBUG
        // The simulator has no double-width screen; this splits the ordinary one.
        if ProcessInfo.processInfo.arguments.contains("--glasses-stereo") { s = true }
        #endif
        guard scene != id || s != stereo else { return }
        scene = id; stereo = s
        onChange?()
    }

    func detach(_ id: ObjectIdentifier) {
        guard scene == id else { return }
        scene = nil; stereo = false
        onChange?()
    }
}

final class GlassesSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let s = scene as? UIWindowScene else { return }
        let host = UIHostingController(rootView: GlassesView(model: .shared))
        host.view.backgroundColor = .black
        let w = UIWindow(windowScene: s)
        w.rootViewController = host
        w.isHidden = false
        window = w
        attach(s)
    }

    /// Switching the glasses between 2D and 3D changes the size of a screen that stays connected.
    func windowScene(_ s: UIWindowScene, didUpdate previous: any UICoordinateSpace, interfaceOrientation: UIInterfaceOrientation,
                     traitCollection: UITraitCollection) { attach(s) }

    func sceneDidDisconnect(_ scene: UIScene) {
        AppModel.shared.glasses.detach(ObjectIdentifier(scene))
        window = nil
    }

    private func attach(_ s: UIWindowScene) {
        AppModel.shared.glasses.attach(ObjectIdentifier(s), pixels: s.screen.nativeBounds.size)
    }
}

/// From iOS 27 the external screen is only offered while a view controller has registered for it;
/// before that the Info.plist entry is enough.
struct GlassesRegistration: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { Registrar() }
    func updateUIViewController(_ c: UIViewController, context: Context) {}

    private final class Registrar: UIViewController {
        private var registration: AnyObject?
        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            guard #available(iOS 27, *) else { return }
            let c = UISceneConfiguration(name: "Glasses", sessionRole: .windowExternalDisplayNonInteractive)
            c.delegateClass = GlassesSceneDelegate.self
            registration = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: c))
        }
    }
}

/// What the glasses show: the hall and its caption, once per eye. Black is see-through on most glasses.
struct GlassesView: View {
    let model: AppModel
    var body: some View {
        HStack(spacing: 0) {
            if model.glassesEyes.isEmpty {
                ForEach(0..<(model.glasses.stereo ? 2 : 1), id: \.self) { _ in
                    Text("Tap Walk inside on your phone.").font(.system(size: 34, weight: .semibold)).foregroundStyle(.white)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            ForEach(model.glassesEyes, id: \.eyeOffset) { r in
                EyeView(renderer: r)
                    .overlay { Circle().fill(.white).frame(width: 8, height: 8).opacity(0.8) }
                    .overlay(alignment: .bottom) { RoomCaption(model: model, large: true).frame(maxWidth: 1150).padding(.bottom, 40) }
                    .clipped()
            }
        }
        .background(.black)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

private struct EyeView: UIViewRepresentable {
    let renderer: SceneRenderer
    func makeUIView(context: Context) -> ARView { renderer.arView }
    func updateUIView(_ v: ARView, context: Context) {}
}
