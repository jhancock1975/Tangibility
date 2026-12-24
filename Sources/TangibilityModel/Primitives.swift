// What the shared scene layout produces and both renderers draw.
// Renderers contain no layout logic: they diff primitives by id and animate.
// Coordinates: right-handed, +Y up, meters. The model flows along +Z
// (input at z = 0, output at larger z). Ground plane is y = 0.

public struct Vec3: Codable, Hashable, Sendable {
    public var x: Float, y: Float, z: Float
    public init(_ x: Float, _ y: Float, _ z: Float) { self.x = x; self.y = y; self.z = z }
    public static let zero = Vec3(0, 0, 0)
    public static let one = Vec3(1, 1, 1)
}

/// Linear-light RGB plus alpha.
public struct RGBA: Codable, Hashable, Sendable {
    public var r: Float, g: Float, b: Float, a: Float
    public init(_ r: Float, _ g: Float, _ b: Float, _ a: Float = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
}

/// Look families, so the two renderers pick matching materials.
/// Visual direction follows Atlantis (github.com/Noniv/atlantis): white marble,
/// turquoise "light-liquid", crystal with dispersion, warm low sun, bloom, haze.
public enum Material: String, Codable, Sendable {
    case marble        // structure: blocks, platforms, layer slabs
    case crystal       // attention heads: translucent, refractive, self-lit
    case lightLiquid   // residual stream / data flow: emissive turquoise
    case glass         // containers you can see into (drilled-in components)
    case glow          // pure emissive: tokens, activations, highlights
    case ground        // terrain / floor
}

public enum PrimitiveShape: Codable, Hashable, Sendable {
    case box
    case cylinder
    case sphere
    /// Flat quad in the local XY plane showing `heatmap` as a texture (attention maps).
    case heatmap
    /// Instanced point/cube cloud: `points` holds x,y,z,value per instance (local space).
    case cloud
    /// Polyline tube through `path` (local space) with `radius` = scale.x.
    case tube
    /// Camera-facing text.
    case label
}

public struct Primitive: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var shape: PrimitiveShape
    public var material: Material
    public var position: Vec3
    /// Euler angles in radians, applied Y then X then Z.
    public var rotation: Vec3
    public var scale: Vec3
    public var color: RGBA
    /// 0 = lit only by scene, >0 = self-lit (feeds bloom).
    public var emissive: Float
    /// Component this primitive represents; tapping/clicking selects it.
    public var componentID: String?
    /// If set, tapping drills into this component (expands it in place).
    public var drillTarget: String?
    public var text: String?
    public var heatmap: Matrix?
    public var points: [Float]?
    public var path: [Vec3]?
    /// 0 = always draw; higher = first to drop on weak devices.
    public var lod: Int

    public init(id: String, shape: PrimitiveShape, material: Material,
                position: Vec3, rotation: Vec3 = .zero, scale: Vec3 = .one,
                color: RGBA, emissive: Float = 0, componentID: String? = nil,
                drillTarget: String? = nil, text: String? = nil, heatmap: Matrix? = nil,
                points: [Float]? = nil, path: [Vec3]? = nil, lod: Int = 0) {
        self.id = id; self.shape = shape; self.material = material; self.position = position
        self.rotation = rotation; self.scale = scale; self.color = color; self.emissive = emissive
        self.componentID = componentID; self.drillTarget = drillTarget; self.text = text
        self.heatmap = heatmap; self.points = points; self.path = path; self.lod = lod
    }
}

/// While a pulse is inside primitive `at`, every primitive in `ids` is lit.
public struct PulseLight: Codable, Hashable, Sendable {
    public var at: String, ids: [String]
    public init(at: String, ids: [String]) { self.at = at; self.ids = ids }
}

/// Moving light pulses (tokens flowing). Renderers animate them along `path`
/// over `duration` seconds starting at `startTime` (scene clock).
public struct Pulse: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var path: [Vec3]
    public var color: RGBA
    public var size: Float
    public var startTime: Double
    public var duration: Double
    public var text: String?
    /// Seconds between repeats when the renderer loops pulses. Nil: one second after it arrives.
    public var period: Double?
    /// Primitives that stay dark until this pulse reaches them.
    public var lights: [PulseLight]?
    public init(id: String, path: [Vec3], color: RGBA, size: Float,
                startTime: Double, duration: Double, text: String? = nil) {
        self.id = id; self.path = path; self.color = color; self.size = size
        self.startTime = startTime; self.duration = duration; self.text = text
    }
}

public struct Viewpoint: Codable, Hashable, Sendable {
    public var name: String
    public var position: Vec3
    public var target: Vec3
    public init(name: String, position: Vec3, target: Vec3) {
        self.name = name; self.position = position; self.target = target
    }
}

/// A part of the hall a person can look at, and what to tell them about it.
public struct HallPanel: Codable, Hashable, Sendable, Identifiable {
    public var id: String, title: String, body: String
    public var min: Vec3, max: Vec3
    public init(id: String, title: String, body: String, min: Vec3, max: Vec3) {
        self.id = id; self.title = title; self.body = body; self.min = min; self.max = max
    }
}

/// One attention bay's real weights and where its squares hang, for showing what a letter looks back at.
public struct LookBack: Codable, Hashable, Sendable {
    public struct Head: Codable, Hashable, Sendable {
        public var index: Int, panel: String
        /// +1 is the left wall.
        public var side: Float, y: Float, z: Float, size: Float
        public var weights: Matrix
        public init(index: Int, panel: String, side: Float, y: Float, z: Float, size: Float, weights: Matrix) {
            self.index = index; self.panel = panel; self.side = side; self.y = y; self.z = z; self.size = size; self.weights = weights
        }
    }
    public var id: String
    public var z0: Float, z1: Float
    public var letters: [String]
    public var heads: [Head]
    public init(id: String, z0: Float, z1: Float, letters: [String], heads: [Head]) {
        self.id = id; self.z0 = z0; self.z1 = z1; self.letters = letters; self.heads = heads
    }
}

public struct SceneGraph: Codable, Hashable, Sendable {
    public var primitives: [Primitive]
    public var pulses: [Pulse]
    /// Number keys 1-9 / quick-jump buttons.
    public var viewpoints: [Viewpoint]
    /// Places to stand inside the model, input to output. Only the inside view has them.
    public var standpoints: [Viewpoint]
    /// What there is to look at in there, with captions.
    public var panels: [HallPanel] = []
    /// One per attention bay that has weights to show.
    public var lookBacks: [LookBack] = []
    public var boundsMin: Vec3
    public var boundsMax: Vec3
    /// Sun direction (toward the sun) and warm haze color, so both renderers light alike.
    public var sunDirection: Vec3
    public var hazeColor: RGBA
    public init(primitives: [Primitive], pulses: [Pulse], viewpoints: [Viewpoint],
                boundsMin: Vec3, boundsMax: Vec3,
                sunDirection: Vec3 = Vec3(-0.4, 0.35, -0.85),
                hazeColor: RGBA = RGBA(1.0, 0.82, 0.62),
                standpoints: [Viewpoint] = []) {
        self.primitives = primitives; self.pulses = pulses; self.viewpoints = viewpoints
        self.boundsMin = boundsMin; self.boundsMax = boundsMax
        self.sunDirection = sunDirection; self.hazeColor = hazeColor
        self.standpoints = standpoints
    }
}

public enum AppMode: String, Codable, Sendable {
    case architecture   // edit the model; compare runs
    case training       // watch it learn
    case inference      // prompt it, watch each token go through
}

/// UI state the layout needs.
public struct ViewState: Codable, Hashable, Sendable {
    public var mode: AppMode
    /// Components drilled into (shown opened up, with their children).
    public var expanded: Set<String>
    public var selected: String?
    /// Scene clock in seconds; pulses are scheduled relative to it.
    public var time: Double
    /// Lay the model out as a life-size hall to stand in (room mode) instead of the city.
    public var inside = false
    public init(mode: AppMode = .architecture, expanded: Set<String> = [],
                selected: String? = nil, time: Double = 0) {
        self.mode = mode; self.expanded = expanded; self.selected = selected; self.time = time
    }
}
