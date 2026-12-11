import Foundation
import simd

public enum BookCoverStock: String, Codable, CaseIterable {
    case linen, matteBoard
}

public enum BookPaperStock: String, Codable, CaseIterable {
    case uncoated, satinPhoto, mountedMatte

    public var thicknessMillimeters: Float {
        switch self {
        case .uncoated: 0.19
        case .satinPhoto: 0.27
        case .mountedMatte: 1.02
        }
    }

    var flexibility: Float {
        switch self {
        case .uncoated: 0.96
        case .satinPhoto: 0.68
        case .mountedMatte: 0.16
        }
    }
}

/// Coordinates on the moving leaf in its right-hand rest pose. Height runs from head to tail.
public struct BookGrip: Equatable {
    public let across: Float
    public let down: Float

    public init(across: Float = 0.96, down: Float = 0.82) {
        self.across = unit(across)
        self.down = unit(down)
    }
}

public struct BookFrame: Equatable {
    public enum Error: Swift.Error, Equatable { case nonAdjacentSpreads, spreadOutOfRange }

    public let source: Int
    public let destination: Int
    public let progress: Float
    public let grip: BookGrip

    public static func resting(at spread: Int) -> Self {
        Self(source: spread, destination: spread, progress: 0, grip: BookGrip())
    }

    /// Feed gesture progress directly. Reversing the same progress produces the same pose.
    public init(source: Int, destination: Int, progress: Float, grip: BookGrip = BookGrip()) {
        self.source = source
        self.destination = destination
        self.progress = unit(progress)
        self.grip = grip
    }

    func resolved(count: Int) throws -> (pair: Int, phase: Float) {
        guard (0..<count).contains(source), (0..<count).contains(destination) else {
            throw Error.spreadOutOfRange
        }
        if source == destination {
            if source < count - 1 { return (source, 0) }
            return (max(0, source - 1), count == 1 ? 0 : 1)
        }
        guard abs(source - destination) == 1 else { throw Error.nonAdjacentSpreads }
        return (min(source, destination), source < destination ? progress : 1 - progress)
    }
}

/// Analytic, monotone settling after release. Velocity is in turns per second.
public struct BookSettle {
    public let start: Float
    public let target: Float
    public let duration: Double
    private let slope: Float

    public init(progress: Float, velocity: Float, binding: BookBinding) {
        start = unit(progress)
        let speed = velocity.isFinite ? max(-8, min(8, velocity)) : 0
        target = start + speed * 0.14 >= 0.5 ? 1 : 0
        let distance = abs(target - start)
        duration = distance == 0 ? 0 : max(0.10, binding.settleTime * Double(sqrt(distance)))
        slope = distance == 0 ? 0 : max(0, min(3, speed * Float(duration) / (target - start)))
    }

    public func progress(at seconds: Double) -> Float {
        guard duration > 0 else { return target }
        if seconds >= duration { return target }
        let t = unit(Float(seconds / duration)), t2 = t * t
        let fraction = t2 * (3 - 2 * t) + slope * t * (1 - t) * (1 - t)
        return start + (target - start) * fraction
    }
}

/// Distance is measured from the target in millimeters. Positive azimuth views from the fore edge.
public struct BookCamera: Equatable {
    public var target: SIMD3<Float>
    public var distance: Float
    public var azimuth: Float
    public var elevation: Float
    public var verticalFieldOfView: Float

    public init(target: SIMD3<Float> = SIMD3(0, 19, 0), distance: Float = 625,
                azimuth: Float = 0.17, elevation: Float = 0.92, verticalFieldOfView: Float = 0.66) {
        self.target = target
        self.distance = distance
        self.azimuth = azimuth
        self.elevation = elevation
        self.verticalFieldOfView = verticalFieldOfView
    }

    static func look(from eye: SIMD3<Float>, at target: SIMD3<Float>) -> simd_float4x4 {
        let back = simd_normalize(eye - target)
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), back))
        let up = simd_cross(back, right)
        return simd_float4x4(rows: [SIMD4(right, -simd_dot(right, eye)),
                                    SIMD4(up, -simd_dot(up, eye)),
                                    SIMD4(back, -simd_dot(back, eye)), SIMD4(0, 0, 0, 1)])
    }

    func projection(aspect: Float) -> (matrix: simd_float4x4, eye: SIMD3<Float>) {
        let origin = SIMD3(target.x.isFinite ? target.x : 0,
                           target.y.isFinite ? target.y : 19, target.z.isFinite ? target.z : 0)
        let yaw = azimuth.isFinite ? azimuth : 0.17
        let pitch = elevation.isFinite ? max(0.06, min(1.54, elevation)) : 0.92
        let radius = distance.isFinite ? max(16, min(2200, distance)) : 625
        let eye = origin + radius * SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
        let fov = verticalFieldOfView.isFinite ? max(0.12, min(1.30, verticalFieldOfView)) : 0.66
        let scale = 1 / tan(fov / 2)
        let near: Float = 2, far: Float = 5000
        let depth = far / (near - far)
        // Metal depth range is [0, 1].
        let projection = simd_float4x4(rows: [SIMD4(scale / aspect, 0, 0, 0), SIMD4(0, scale, 0, 0),
                                               SIMD4(0, 0, depth, near * depth), SIMD4(0, 0, -1, 0)])
        return (projection * Self.look(from: eye, at: origin), eye)
    }
}

func unit(_ value: Float) -> Float { value.isFinite ? max(0, min(1, value)) : 0 }
func blend(_ a: Float, _ b: Float, _ amount: Float) -> Float { a + (b - a) * amount }
