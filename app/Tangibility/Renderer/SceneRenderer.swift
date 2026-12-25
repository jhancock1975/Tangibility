import RealityKit
import ARKit
import UIKit
import Combine
import simd
import TangibilityModel
import TangibilityScene

struct SceneHit: Equatable {
    var primitiveID: String
    var componentID: String?
    var drillTarget: String?
}

/// Draws a SceneGraph with RealityKit. Diffs by primitive id; animates changes.
@MainActor
final class SceneRenderer {
    let arView: ARView
    let kit = MaterialKit()
    let camera = FlyCamera()
    let cameraEntity = PerspectiveCamera()
    let content = Entity()
    private(set) var graph: SceneGraph?

    var onTap: ((SceneHit) -> Void)?
    var onTouch: (() -> Void)?
    var onDoubleTap: ((SceneHit) -> Void)?
    var onFrameStats: ((Double) -> Void)?   // smoothed fps, reported twice a second

    /// Highest `lod` still drawn. Lowered automatically when the frame time suffers.
    private(set) var maxLOD = 1
    var adaptiveLOD = true
    var loopPulses = true
    var room: RoomState?                   // non-nil in room mode
    var onRoomFocus: ((RoomFocus) -> Void)?
    var onRoomStatus: ((RoomStatus) -> Void)?
    var onTurnHint: ((TurnHint?) -> Void)?
    var turnHint: TurnHint?
    /// Panel the guided tour wants the person to face.
    var tourTarget: String?
    /// Set on a renderer that draws another one's view on glasses, offset sideways for this eye.
    let follows: Bool
    weak var leader: SceneRenderer?
    let eyeOffset: Float
    var overlaySeen = 0
    #if DEBUG
    var followerFPS: [Double] = []      // for --room-log
    #endif
    var clock: Double = 0
    static let backdrop = UIColor(red: 0.8, green: 0.7, blue: 0.55, alpha: 1)

    struct Record {
        var entity: ModelEntity
        var prim: Primitive
        var heat: HeatmapTexture?
        var pointCount = 0
        var spawn: Double = -1   // clock at which a grow-in started
    }
    private(set) var records: [String: Record] = [:]
    private var overlay = Set<String>()
    private(set) var overlayPrims: [Primitive] = [], overlayVersion = 0
    private var flowIDs: [String] = []
    private var dying: [(Entity, Double)] = []
    private var colorTweens: [String: (from: Primitive, start: Double)] = [:]
    /// Primitives a pulse can light; dark otherwise.
    private var lightable = Set<String>(), lit = Set<String>()
    private var pulseNodes: [String: PulseNode] = [:]
    private var updateSub: (any Cancellable)?
    private var sunLight = Entity()
    private var sea = ModelEntity()
    private var skyDome = ModelEntity()
    private var skyKey = ""
    private var postFX: PostFX?

    private lazy var boxMesh = MeshResource.generateBox(size: 1)
    private lazy var sphereMesh = MeshResource.generateSphere(radius: 0.5)
    private lazy var cylMesh = MeshResource.generateCylinder(height: 1, radius: 0.5)
    private lazy var quad = MeshBuilders.quadMesh()
    private var labelMeshes: [String: MeshResource] = [:]

    private var fpsAccum = 0.0, fpsFrames = 0, slowFrames = 0, fastFrames = 0
    private(set) var fps: Double = 0

    /// The room gets a renderer of its own whose view is a camera view from birth: switching one
    /// ARView from .nonAR to .ar tracks the phone but keeps painting the old background.
    enum RoomKind { case camera, simulated }

    /// One eye of the glasses.
    convenience init(following leader: SceneRenderer, eyeOffset: Float) {
        self.init(room: .simulated, follows: true, eyeOffset: eyeOffset)
        self.leader = leader
        if let g = leader.graph { apply(g) }
    }

    init(room kind: RoomKind? = nil, follows: Bool = false, eyeOffset: Float = 0) {
        self.follows = follows
        self.eyeOffset = eyeOffset
        arView = ARView(frame: .zero, cameraMode: kind == .camera ? .ar : .nonAR, automaticallyConfigureSession: false)
        arView.renderOptions.formUnion([.disableMotionBlur, .disableDepthOfField, .disableCameraGrain])
        if kind != .camera { arView.environment.background = .color(kind == nil ? Self.backdrop : UIColor(white: follows ? 0 : 0.16, alpha: 1)) }
        arView.backgroundColor = .black

        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(content)
        cameraEntity.camera = PerspectiveCameraComponent(near: 0.15, far: 4000, fieldOfViewInDegrees: 62)
        if follows { cameraEntity.camera.fieldOfViewOrientation = .vertical; cameraEntity.camera.fieldOfViewInDegrees = 48 }
        if kind != .camera { anchor.addChild(cameraEntity) }
        arView.scene.addAnchor(anchor)


        camera.set(position: [46, 26, -22], target: [0, 3, 40])
        camera.apply(to: cameraEntity)

        // iOS 27 has a native bloom component. Earlier systems use the ARView post-process callback
        // (which traps on iOS 27, so it is only attached below that).
        if kind != nil {
            // no bloom over the real room
        } else if #available(iOS 27, *) {
            cameraEntity.components.set(BloomComponent(scope: .unbounded))
            var o = BloomOptionsComponent()
            o.strength = 1.5; o.threshold = 0.55; o.blurRadius = 12
            cameraEntity.components.set(o)
        } else {
            postFX = PostFX()
            let fx = postFX, view = arView
            DispatchQueue.main.async { fx?.attach(to: view) }
        }

        if let kind {
            content.isEnabled = false      // nothing is drawn until we know where to put it
        }
        if let kind, !follows {
            let s = RoomState(session: RoomSession(view: arView, simulated: kind == .simulated), spotName: "Input")
            room = s
            s.session.start(now: clock)
        }
        updateSub = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in
            let dt = e.deltaTime
            MainActor.assumeIsolated { self?.tick(dt) }
        }
    }

    static func seaMaterial() -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.03, green: 0.30, blue: 0.34, alpha: 1))
        m.roughness = .init(floatLiteral: 0.06)
        m.metallic = .init(floatLiteral: 0.0)
        m.specular = .init(floatLiteral: 1.0)
        m.clearcoat = .init(floatLiteral: 1.0)
        m.clearcoatRoughness = .init(floatLiteral: 0.05)
        return m
    }

    /// Stops per-frame work and empties the scene, for a renderer about to be dropped.
    func shutDown() {
        updateSub?.cancel(); updateSub = nil
        arView.scene.anchors.removeAll()
    }

    // MARK: Scene diff

    func apply(_ g: SceneGraph) {
        // Animations don't run on hidden entities, so anything added before the hall is shown appears at full size.
        let first = graph == nil || !content.isEnabled
        graph = g
        setupSky(g)

        var seen = Set<String>()
        for p in g.primitives {
            seen.insert(p.id)
            if var r = records[p.id] {
                update(&r, to: p, animate: !first)
                records[p.id] = r
            } else {
                var r = create(p)
                content.addChild(r.entity)   // before growing: an entity outside the scene never animates
                if !first, p.shape != .label { r.spawn = clock; r.entity.scale = SIMD3(repeating: 0.001); grow(r.entity, to: p) }
                records[p.id] = r
            }
        }
        for (id, r) in records where !seen.contains(id) && !overlay.contains(id) {
            r.entity.move(to: Transform(scale: SIMD3(repeating: 0.001), rotation: r.entity.orientation, translation: r.entity.position),
                          relativeTo: r.entity.parent, duration: 0.25)
            dying.append((r.entity, clock + 0.3))
            records[id] = nil
            colorTweens[id] = nil
        }
        flowIDs = g.primitives.filter { $0.shape == .tube && $0.material == .lightLiquid }.map(\.id)
        applyLOD()
        syncPulses(g.pulses)
        room?.drawnLetter = nil      // new weights: draw the lines again
    }

    /// Parts that depend on where the person points, on top of the graph's. They change in place, without
    /// growing or shrinking.
    func overlay(_ prims: [Primitive]) {
        overlayPrims = prims
        overlayVersion += 1
        let ids = Set(prims.map(\.id))
        for id in overlay.subtracting(ids) { records.removeValue(forKey: id)?.entity.removeFromParent() }
        for p in prims {
            if var r = records[p.id] { update(&r, to: p, animate: false); records[p.id] = r }
            else { let r = create(p); content.addChild(r.entity); records[p.id] = r }
        }
        overlay = ids
    }

    private func transform(for p: Primitive) -> Transform {
        var s = p.scale.simd
        var pos = p.position.simd
        if p.shape == .box && p.material == .ground { pos.x = 0 }
        switch p.shape {
        case .tube, .cloud: s = [1, 1, 1]
        case .label: s = SIMD3(repeating: p.scale.x / Self.labelFont)
        case .box where p.material == .ground: s = [8000, max(p.scale.y, 0.2), 8000]
        case .heatmap: s = [p.scale.x, p.scale.y, 1]
        default: break
        }
        return Transform(scale: s, rotation: eulerQuat(p.rotation), translation: pos)
    }

    private func grow(_ e: Entity, to p: Primitive) {
        e.move(to: transform(for: p), relativeTo: e.parent ?? content, duration: 0.35, timingFunction: .easeOut)
    }

    private func create(_ p: Primitive) -> Record {
        let e = ModelEntity()
        e.name = p.id
        var r = Record(entity: e, prim: p)
        e.transform = transform(for: p)
        buildGeometry(&r, p)
        return r
    }

    private func buildGeometry(_ r: inout Record, _ p: Primitive) {
        let e = r.entity
        e.components.remove(CollisionComponent.self)
        e.children.removeAll()     // removing one by one while iterating skips every other child
        var shapeForHit: ShapeResource?
        switch p.shape {
        case .box:
            e.model = ModelComponent(mesh: boxMesh, materials: [kit.make(for: p)])
            shapeForHit = .generateBox(size: [1, 1, 1])
        case .sphere:
            e.model = ModelComponent(mesh: sphereMesh, materials: [kit.make(for: p)])
            shapeForHit = .generateSphere(radius: 0.5)
        case .cylinder:
            e.model = ModelComponent(mesh: cylMesh, materials: [kit.make(for: p)])
            shapeForHit = .generateBox(size: [1, 1, 1])
        case .heatmap:
            if let m = p.heatmap, let q = quad {
                let tex = HeatmapTexture(width: m.cols, height: m.rows)
                tex?.write(MeshBuilders.heatmapPixels(m, colormap: Colormap.sequential))
                var mat = UnlitMaterial()
                if let tex { mat.color = .init(tint: p.color.scaled(1).uiColor, texture: .init(tex.resource)) }
                e.model = ModelComponent(mesh: q, materials: [mat])
                r.heat = tex
                shapeForHit = .generateBox(size: [1, 1, 0.08])
            }
        case .cloud:
            if let pts = p.points, let (mesh, n) = MeshBuilders.cloudMesh(points: pts, size: p.scale.x) {
                e.model = ModelComponent(mesh: mesh, materials: [kit.cloudMaterial(for: p)])
                r.pointCount = n
                if let b = e.model?.mesh.bounds, b.extents.x > 0 {
                    shapeForHit = ShapeResource.generateBox(size: max(b.extents, SIMD3(repeating: 0.2))).offsetBy(translation: b.center)
                }
            }
        case .tube:
            if let path = p.path, let mesh = MeshBuilders.tubeMesh(path: path, radius: p.scale.x) {
                e.model = ModelComponent(mesh: mesh, materials: [kit.make(for: p)])
            }
        case .label:
            buildLabel(e, p)
        }
        if let s = shapeForHit, p.componentID != nil, p.material != .ground, !p.id.hasPrefix("sel.") {
            e.components.set(CollisionComponent(shapes: [s]))
        }
    }

    static let labelFont: Float = 0.1
    private func textMesh(_ s: String) -> MeshResource {
        if let m = labelMeshes[s] { return m }
        let m = MeshResource.generateText(s, extrusionDepth: 0.004, font: .systemFont(ofSize: CGFloat(Self.labelFont), weight: .semibold),
                                          containerFrame: .zero, alignment: .center, lineBreakMode: .byWordWrapping)
        labelMeshes[s] = m
        return m
    }

    private func buildLabel(_ e: ModelEntity, _ p: Primitive) {
        let mesh = textMesh(p.text ?? "")
        let b = mesh.bounds
        let child = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: p.color.scaled(1.1).uiColor)])
        child.position = [-b.center.x, -b.center.y, 0]
        let shadow = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: UIColor(red: 0.12, green: 0.09, blue: 0.07, alpha: 1))])
        shadow.position = [-b.center.x + 0.0045, -b.center.y - 0.0045, -0.006]
        e.addChild(shadow)
        e.addChild(child)
    }

    private func update(_ r: inout Record, to p: Primitive, animate: Bool) {
        let old = r.prim
        if old == p { return }
        let geometryChanged = old.shape != p.shape || old.points != p.points || old.path != p.path || old.text != p.text
            || (p.shape == .tube && old.scale != p.scale) || (p.shape == .cloud && old.scale != p.scale)
            || old.material != p.material
        if geometryChanged {
            buildGeometry(&r, p)
        } else if p.shape == .heatmap, old.heatmap != p.heatmap, let m = p.heatmap {
            if let h = r.heat, h.width == m.cols, h.height == m.rows {
                h.write(MeshBuilders.heatmapPixels(m, colormap: Colormap.sequential))   // in place
            } else { buildGeometry(&r, p) }
        }
        if old.color != p.color || old.emissive != p.emissive, !geometryChanged {
            if animate { colorTweens[p.id] = (from: old, start: clock) } else { setMaterial(r.entity, p) }
        }
        let t = transform(for: p)
        if animate, p.shape != .label {
            r.entity.move(to: t, relativeTo: r.entity.parent ?? content, duration: 0.3, timingFunction: .easeInOut)
        } else { r.entity.transform = t }
        r.prim = p
    }

    private func setMaterial(_ e: ModelEntity, _ p: Primitive) {
        switch p.shape {
        case .box, .sphere, .cylinder, .tube: e.model?.materials = [kit.make(for: p)]
        case .cloud: e.model?.materials = [kit.cloudMaterial(for: p)]
        case .heatmap:
            if var m = e.model?.materials.first as? UnlitMaterial { m.color.tint = p.color.uiColor; e.model?.materials = [m] }
        case .label:
            if e.children.count == 2, let c = e.children[1] as? ModelEntity {   // 0 is its shadow
                c.model?.materials = [UnlitMaterial(color: p.color.scaled(1.1).uiColor)] }
        }
    }

    private func applyLOD() {
        for r in records.values { r.entity.isEnabled = r.prim.lod <= maxLOD }
    }

    // MARK: Sky and light

    private func setupSky(_ g: SceneGraph) {
        let key = "\(g.sunDirection)\(g.hazeColor)"
        guard key != skyKey else { return }
        skyKey = key
        if let env = SkyEnvironment.make(sun: g.sunDirection, haze: g.hazeColor) {
            arView.environment.lighting.resource = env
            skyDome.removeFromParent()
            var um = UnlitMaterial()
            if let t = Textures.resource(SkyEnvironment.image(sun: g.sunDirection, haze: g.hazeColor)) { um.color = .init(tint: .white, texture: .init(t)) }
            um.faceCulling = .front
            skyDome = ModelEntity(mesh: .generateSphere(radius: 3000), materials: [um])
            if !inRoom { content.addChild(skyDome) }
            arView.environment.lighting.intensityExponent = -0.15
        }
        sunLight.removeFromParent()
        let l = Entity()
        var d = DirectionalLightComponent(color: UIColor(red: 1, green: 0.82, blue: 0.64, alpha: 1), intensity: 6500, isRealWorldProxy: false)
        d.isRealWorldProxy = false
        l.components.set(d)
        l.components.set(DirectionalLightComponent.Shadow(maximumDistance: 260, depthBias: 0.6))
        let toSun = simd_normalize(g.sunDirection.simd)
        l.look(at: -toSun, from: .zero, relativeTo: nil)
        content.addChild(l)
        sunLight = l
        postFX?.hazeColor = SIMD3(g.hazeColor.r, g.hazeColor.g, g.hazeColor.b)
    }

    // MARK: Pulses

    final class PulseNode {
        let root = Entity()
        var head: ModelEntity
        var trail: [ModelEntity] = []
        var label: Entity?
        var path: PulsePath
        var pulse: Pulse
        init(pulse: Pulse, path: PulsePath, head: ModelEntity) { self.pulse = pulse; self.path = path; self.head = head }
    }

    private func syncPulses(_ pulses: [Pulse]) {
        lightable = Set(pulses.flatMap { ($0.lights ?? []).flatMap(\.ids) })
        for r in records.values where r.prim.id.contains(".hot.") { r.entity.isEnabled = lit.contains(r.prim.id) && lightable.contains(r.prim.id) }
        var ids = Set<String>()
        for p in pulses {
            ids.insert(p.id)
            if let n = pulseNodes[p.id], n.pulse == p { continue }
            pulseNodes[p.id]?.root.removeFromParent()
            let mat = kit.pulseMaterial(p.color)
            let r = max(0.05, p.size / 2)
            let head = ModelEntity(mesh: .generateSphere(radius: r), materials: [mat])
            let node = PulseNode(pulse: p, path: PulsePath(control: p.path), head: head)
            node.root.addChild(head)
            for i in 0..<5 {
                let s = ModelEntity(mesh: .generateSphere(radius: r * pow(0.78, Float(i + 1))), materials: [mat])
                node.trail.append(s); node.root.addChild(s)
            }
            if let t = p.text, !t.isEmpty {
                let l = Entity()
                let mesh = textMesh(t)
                let tm = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: p.color.scaled(1.2).uiColor)])
                tm.position = [-mesh.bounds.center.x, -mesh.bounds.center.y, 0]
                l.addChild(tm)
                l.scale = SIMD3(repeating: (p.size < 0.3 ? p.size * 2 : max(0.45, p.size * 1.6)) / Self.labelFont * 0.5)
                node.label = l; node.root.addChild(l)
            }
            node.root.isEnabled = false
            content.addChild(node.root)
            pulseNodes[p.id] = node
        }
        for (id, n) in pulseNodes where !ids.contains(id) { n.root.removeFromParent(); pulseNodes[id] = nil }
    }

    /// Fraction along the path for a pulse at scene time `t`, or nil when it is not visible.
    static func pulseFraction(_ p: Pulse, at t: Double, loop: Bool) -> Float? {
        var local = t - p.startTime
        if local < 0 { return nil }
        if loop { local = local.truncatingRemainder(dividingBy: p.period ?? p.duration + 1.0) }
        let f = local / max(p.duration, 0.001)
        return f > 1 ? nil : Float(f)
    }

    private func updatePulses() {
        var now = Set<String>()
        for n in pulseNodes.values {
            guard let f = Self.pulseFraction(n.pulse, at: clock, loop: loopPulses), n.path.length > 0 else { n.root.isEnabled = false; continue }
            n.root.isEnabled = true
            let d = f * n.path.length
            let head = n.path.position(atDistance: d)
            n.head.position = head
            for l in n.pulse.lights ?? [] {
                guard let r = records[l.at] else { continue }
                let d = abs(head - r.prim.position.simd) - r.prim.scale.simd / 2
                if d.max() < 0.15 { now.formUnion(l.ids) }
            }
            let step = max(0.2, n.pulse.size * 0.7)
            for (i, s) in n.trail.enumerated() { s.position = n.path.position(atDistance: d - step * Float(i + 1)) }
            n.label?.position = head + [0, n.pulse.size < 0.3 ? n.pulse.size * 1.3 : max(0.7, n.pulse.size * 1.1), 0]
            let pulse = 1 + 0.12 * Float(sin(clock * 9))
            n.head.scale = SIMD3(repeating: pulse)
        }
        for id in lit.subtracting(now) { records[id]?.entity.isEnabled = false }
        for id in now.subtracting(lit) { records[id]?.entity.isEnabled = true }
        lit = now
    }

    // MARK: Per frame

    func tick(_ dt: Double) {
        clock += dt
        if follows { if let leader { loopPulses = leader.loopPulses; follow(leader) } }
        else if inRoom { tickRoom(dt) }
        else if camera.update(now: clock) { camera.apply(to: cameraEntity) }
        updatePulses()
        updateFlow()
        updateWater()
        updateLabels()
        updateColorTweens()
        dying.removeAll { (e, deadline) in
            if clock >= deadline { e.removeFromParent(); return true }
            return false
        }
        frameStats(dt)
    }

    private func updateWater() {
        for r in records.values where r.prim.material == .ground {
            guard var mc = r.entity.model, var m = mc.materials.first as? PhysicallyBasedMaterial else { continue }
            m.textureCoordinateTransform.offset = [Float(clock * 0.004).truncatingRemainder(dividingBy: 1), Float(clock * 0.0027).truncatingRemainder(dividingBy: 1)]
            mc.materials = [m]; r.entity.model = mc
        }
    }

    /// Turns text toward `eye` (model space). RealityKit's BillboardComponent crashes in CoreRE when one
    /// of two ARViews goes away, which is what leaving the room does.
    private func face(_ e: Entity, _ eye: SIMD3<Float>) {
        let d = eye - e.position, flat = (d.x * d.x + d.z * d.z).squareRoot()
        guard flat > 1e-4 else { return }
        e.orientation = simd_quatf(angle: atan2(d.x, d.z), axis: [0, 1, 0]) * simd_quatf(angle: -atan2(d.y, flat), axis: [1, 0, 0])
    }

    /// Far labels are hidden so the overview isn't a soup of tiny text.
    func updateLabels() {
        // Entity positions are in model space, so bring the phone into it.
        let cam = (leader ?? self).room.flatMap { s in s.placement?.model(s.viewEye.vec3).simd } ?? camera.position
        for r in records.values where r.prim.shape == .label {
            let d = simd_distance(cam, r.entity.position)
            let on = r.prim.lod <= maxLOD && d < (inRoom ? r.prim.scale.x * 60 : max(30, r.prim.scale.x * 110))
            if r.entity.isEnabled != on { r.entity.isEnabled = on }
            if on { face(r.entity, cam) }
        }
        for n in pulseNodes.values where n.root.isEnabled { if let l = n.label { face(l, cam) } }
    }

    private func updateFlow() {
        for id in flowIDs {
            guard let r = records[id], var mc = r.entity.model, var m = mc.materials.first as? PhysicallyBasedMaterial else { continue }
            m.textureCoordinateTransform.offset = [Float(-clock * 0.35).truncatingRemainder(dividingBy: 1), 0]
            let base = max(0.6, r.prim.emissive) * 1.6
            m.emissiveIntensity = base * (0.92 + 0.08 * Float(sin(clock * 2.2)))
            mc.materials = [m]
            r.entity.model = mc
        }
    }

    private func updateColorTweens() {
        for (id, tw) in colorTweens {
            guard let r = records[id] else { colorTweens[id] = nil; continue }
            let t = Float(min(1, (clock - tw.start) / 0.3))
            var p = r.prim
            p.color = RGBA(mixF(tw.from.color.r, p.color.r, t), mixF(tw.from.color.g, p.color.g, t),
                           mixF(tw.from.color.b, p.color.b, t), mixF(tw.from.color.a, p.color.a, t))
            p.emissive = mixF(tw.from.emissive, p.emissive, t)
            setMaterial(r.entity, p)
            if t >= 1 { colorTweens[id] = nil }
        }
    }

    private func frameStats(_ dt: Double) {
        fpsAccum += dt; fpsFrames += 1
        if dt > 1.0 / 24 { slowFrames += 1; fastFrames = 0 } else if dt < 1.0 / 45 { fastFrames += 1; slowFrames = 0 } else { slowFrames = 0 }
        #if !targetEnvironment(simulator)
        if adaptiveLOD {
            if slowFrames > 45, maxLOD > 0 { maxLOD = 0; applyLOD(); slowFrames = 0 }
            if fastFrames > 600, maxLOD < 1 { maxLOD = 1; applyLOD(); fastFrames = 0 }
        }
        #endif
        if fpsAccum >= 0.5 {
            fps = Double(fpsFrames) / fpsAccum
            onFrameStats?(fps)
            fpsAccum = 0; fpsFrames = 0
        }
    }

    // MARK: Camera and picking

    func flyTo(_ v: Viewpoint, duration: Double = 1.2) {
        if inRoom { stand(at: v.name); return }
        camera.fly(toPosition: v.position.simd, target: v.target.simd, now: clock, duration: duration)
    }

    func jump(to v: Viewpoint) {
        if inRoom { stand(at: v.name); return }
        camera.cancelFlight(); camera.set(position: v.position.simd, target: v.target.simd); camera.apply(to: cameraEntity)
    }

    /// Model-space bounds of everything that belongs to a component.
    func bounds(ofComponent id: String) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
        for r in records.values where (r.prim.componentID == id || (r.prim.componentID?.hasPrefix(id + ".") ?? false)) && r.prim.material != .ground && r.prim.shape != .label && !r.prim.id.hasPrefix("sel.") {
            let b = r.entity.visualBounds(relativeTo: content)
            guard b.extents.x.isFinite else { continue }
            lo = simd_min(lo, b.min); hi = simd_max(hi, b.max)
        }
        return lo.x.isFinite ? (lo, hi) : nil
    }

    func framing(componentID id: String) -> (position: SIMD3<Float>, target: SIMD3<Float>)? {
        guard let b = bounds(ofComponent: id) else { return nil }
        let c = (b.min + b.max) / 2, ext = b.max - b.min
        let r = max(ext.x, ext.y, ext.z) * 0.5
        let d = max(24, r * 3.8 + 12)
        let dir = simd_normalize(SIMD3<Float>(0.45, 0.5, -1))
        return (c + dir * d, c)
    }

    func flyTo(componentID id: String) {
        if inRoom { return }   // only the person moves the view in the room
        guard let f = framing(componentID: id) else { return }
        camera.fly(toPosition: f.position, target: f.target, now: clock)
    }

    func jump(toComponent id: String) {
        guard let f = framing(componentID: id) else { return }
        camera.cancelFlight(); camera.set(position: f.position, target: f.target); camera.apply(to: cameraEntity)
    }

    func hit(at point: CGPoint) -> SceneHit? {
        for h in arView.hitTest(point, query: .all, mask: .all) {
            var e: Entity? = h.entity
            while let x = e {
                if let r = records[x.name] { return SceneHit(primitiveID: r.prim.id, componentID: r.prim.componentID, drillTarget: r.prim.drillTarget) }
                e = x.parent
            }
        }
        return nil
    }
}
