import CoreGraphics
import simd

/// Dimensions and optical constants for the procedural substrate before artwork is applied.
public struct BookSurfaceProperties: Equatable {
    /// Warp and weft spacing for cloth, or the two principal scales of paper grain.
    public let grainMillimeters: SIMD2<Float>
    public let roughness: Float
    public let grazingReflectance: Float
}

extension BookCoverStock {
    public var surfaceProperties: BookSurfaceProperties {
        switch self {
        case .linen: .init(grainMillimeters: SIMD2(0.34, 0.27), roughness: 0.64, grazingReflectance: 0.26)
        case .matteBoard: .init(grainMillimeters: SIMD2(0.21, 0.18), roughness: 0.87, grazingReflectance: 0.052)
        }
    }
}

extension BookPaperStock {
    /// Reference unprinted paper white in sRGB. A document tint can be applied on top.
    public var paperWhite: BookColor {
        switch self {
        case .uncoated: .init(red: 245.0 / 255, green: 241.0 / 255, blue: 232.0 / 255)
        case .satinPhoto: .init(red: 244.0 / 255, green: 246.0 / 255, blue: 249.0 / 255)
        case .mountedMatte: .init(red: 241.0 / 255, green: 238.0 / 255, blue: 232.0 / 255)
        }
    }

    public var surfaceProperties: BookSurfaceProperties {
        switch self {
        case .uncoated: .init(grainMillimeters: SIMD2(0.17, 0.49), roughness: 0.83, grazingReflectance: 0.073)
        case .satinPhoto: .init(grainMillimeters: SIMD2(0.072, 0.088), roughness: 0.41, grazingReflectance: 0.15)
        case .mountedMatte: .init(grainMillimeters: SIMD2(0.12, 0.14), roughness: 0.91, grazingReflectance: 0.043)
        }
    }

    /// Relative bend compliance. Lower values give a stiffer sheet at the same turn progress.
    public var bendCompliance: Float { flexibility }
}

/// Both output gamuts use the same sRGB transfer curve. Tag a drawable's layer with the chosen color space.
public enum BookRenderColorSpace {
    case sRGB, displayP3

    public var cgColorSpace: CGColorSpace {
        CGColorSpace(name: self == .displayP3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!
    }

    func encodeLinearSubstrate(_ rgb: SIMD3<Float>) -> SIMD3<Float> {
        guard self == .displayP3 else { return rgb }
        // D65-to-D65 conversion from linear sRGB primaries to linear Display P3 primaries.
        return SIMD3(simd_dot(rgb, SIMD3(0.822462, 0.177538, 0)),
                     simd_dot(rgb, SIMD3(0.033194, 0.966806, 0)),
                     simd_dot(rgb, SIMD3(0.017083, 0.072397, 0.910520)))
    }
}

/// The low-angle setup makes fiber relief and coated-paper sheen easier to inspect.
public enum BookLighting {
    case studio, grazing
}
