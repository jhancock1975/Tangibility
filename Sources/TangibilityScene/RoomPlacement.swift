import TangibilityModel

/// Pins the model to a real room, life size: a rotation about Y and a translation.
/// `anchor` (a point on the real floor, world space) and `origin` (a point in the model) coincide.
/// The renderer places the model; the person's own movement is the camera.
public struct RoomPlacement: Hashable, Sendable {
    public var anchor: Vec3
    public var origin: Vec3
    /// Sine and cosine of the yaw that takes the model's +Z to the direction the person faced.
    public private(set) var sin: Float
    public private(set) var cos: Float

    /// `facing` is the horizontal direction (world) the model should run toward. Nil if it has no
    /// usable horizontal part, e.g. the phone is pointed at the floor.
    public init?(anchor: Vec3, origin: Vec3, facing: Vec3) {
        let n = (facing.x * facing.x + facing.z * facing.z).squareRoot()
        guard n > 0.2 else { return nil }
        self.anchor = anchor; self.origin = origin
        sin = facing.x / n; cos = facing.z / n
    }

    public func world(_ m: Vec3) -> Vec3 {
        let x = m.x - origin.x, y = m.y - origin.y, z = m.z - origin.z
        return Vec3(anchor.x + cos * x + sin * z, anchor.y + y, anchor.z - sin * x + cos * z)
    }

    public func model(_ w: Vec3) -> Vec3 {
        let x = w.x - anchor.x, y = w.y - anchor.y, z = w.z - anchor.z
        return Vec3(origin.x + cos * x - sin * z, origin.y + y, origin.z + sin * x + cos * z)
    }

    /// Turns the person inside the model, about where they stand. Positive is to their right: the model
    /// swings left around them. Takes the angle's sine and cosine.
    public mutating func turnRight(sin s: Float, cos c: Float, foot: Vec3) {
        stand(at: model(foot), foot: foot)
        (sin, cos) = (sin * c + cos * s, cos * c - sin * s)
    }

    /// Moves the person `step` metres across the floor (world space), keeping them inside the hall.
    public mutating func move(_ step: Vec3, foot: Vec3, within g: SceneGraph) {
        let now = model(foot), p = model(Vec3(foot.x + step.x, foot.y, foot.z + step.z)), edge: Float = 0.45
        // Someone who has physically walked through a wall can come back, just not go further out.
        func clamp(_ v: Float, _ from: Float, _ lo: Float, _ hi: Float) -> Float { Swift.max(Swift.min(lo, from), Swift.min(Swift.max(hi, from), v)) }
        stand(at: Vec3(clamp(p.x, now.x, g.boundsMin.x + edge, g.boundsMax.x - edge), p.y,
                       clamp(p.z, now.z, g.boundsMin.z + edge, g.boundsMax.z - edge)), foot: foot)
    }

    /// Puts model point `p` on the floor under `foot`, keeping the heading.
    public mutating func stand(at p: Vec3, foot: Vec3) { anchor = foot; origin = p }
}
