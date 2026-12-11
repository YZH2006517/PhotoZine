import CoreGraphics
import Foundation

public enum BookPageFormat {
    public static let millimeters = CGSize(width: 180, height: 240)
    public static let ratio = millimeters.width / millimeters.height
    public static let pdfSize = CGSize(width: millimeters.width * 72 / 25.4,
                                height: millimeters.height * 72 / 25.4)
    public static let printPixelWidth = (millimeters.width * 300 / 25.4).rounded()
}

public enum BookBinding: String, CaseIterable, Codable, Identifiable {
    case cloth, layflat, booklet

    public var id: Self { self }
    public var title: String {
        switch self {
        case .cloth: "布面精装"
        case .layflat: "厚页平摊"
        case .booklet: "骑马钉小志"
        }
    }

    public var paperThickness: CGFloat {
        switch self {
        case .cloth: 0.18
        case .layflat: 1.02
        case .booklet: 0.12
        }
    }

    public var boardThickness: CGFloat {
        switch self {
        case .cloth: 2.8
        case .layflat: 2.2
        case .booklet: 0.42
        }
    }

    var pastedownThickness: Float { self == .booklet ? 0.11 : 0.31 }
    static let pastedownClearance: Float = 0.05
    static let closingClearance: Float = 0.26

    var flex: CGFloat {
        switch self {
        case .cloth: 1.38
        case .layflat: 0.21
        case .booklet: 1.75
        }
    }

    var gutterStrength: CGFloat {
        switch self {
        case .cloth: 0.22
        case .layflat: 0.055
        case .booklet: 0.12
        }
    }

    public var settleTime: Double {
        switch self {
        case .cloth: 0.48
        case .layflat: 0.62
        case .booklet: 0.39
        }
    }
}

public struct ReadingPages: Equatable {
    public private(set) var left: Int?
    public private(set) var right: Int?
    public private(set) var closed = false
    public private(set) var leftSheets = 0
    public private(set) var rightSheets = 0

    /// Page zero is the cover when supplied as the first index.
    public static func spreads(for indices: [Int]) -> [Self] {
        let hasCover = indices.first == 0
        let faces = Array(hasCover ? indices.dropFirst() : indices[...])
        let sheets = (faces.count + 1) / 2
        var result: [Self] = []
        if hasCover {
            result.append(Self(right: 0, closed: true, rightSheets: sheets))
            if let first = faces.first {
                result.append(Self(right: first, rightSheets: sheets))
            }
        }
        for index in stride(from: hasCover ? 1 : 0, to: faces.count, by: 2) {
            let leftSheets = (index + 1) / 2
            let right = faces.indices.contains(index + 1) ? faces[index + 1] : nil
            result.append(Self(left: faces[index], right: right, leftSheets: leftSheets,
                               rightSheets: max(0, sheets - leftSheets)))
        }
        return result
    }
}

public struct ReadingSpread {
    public let left: CGImage?
    public let right: CGImage?
    public let pages: ReadingPages

    public init(left: CGImage? = nil, right: CGImage? = nil, pages: ReadingPages) {
        self.left = left
        self.right = right
        self.pages = pages
    }

    public var closed: Bool { pages.closed }
}

public struct BookSceneStyle {
    public let binding: BookBinding
    public let cover: CGColor
    public let paper: CGColor
    public let surface: ReadingSurface
    public let desk: (light: CGColor, dark: CGColor)?

    public init(binding: BookBinding, cover: CGColor, paper: CGColor,
                surface: ReadingSurface = .limestone, desk: (light: CGColor, dark: CGColor)? = nil) {
        self.binding = binding
        self.cover = cover
        self.paper = paper
        self.surface = surface
        self.desk = desk
    }
}
