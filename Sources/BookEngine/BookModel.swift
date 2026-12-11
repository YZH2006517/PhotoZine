import CoreGraphics
import Foundation

/// A book's physical configuration and ordered faces, independent of artwork storage.
public struct BookModel: Codable, Equatable {
    public struct Page: Codable, Equatable, Identifiable {
        public let id: UUID
        public var artworkID: String?

        public init(id: UUID = UUID(), artworkID: String? = nil) {
            self.id = id
            self.artworkID = artworkID
        }
    }

    public var binding: BookBinding
    public var surface: ReadingSurface
    public var coverColor: BookColor
    public var paperColor: BookColor
    public var coverArtworkID: String?
    public var pages: [Page]
    /// Omit to use the material appropriate to the binding.
    public var coverStock: BookCoverStock?
    public var paperStock: BookPaperStock?

    public init(binding: BookBinding = .cloth, surface: ReadingSurface = .limestone,
                coverColor: BookColor = .init(red: 38.0 / 255, green: 56.0 / 255, blue: 75.0 / 255),
                paperColor: BookColor = .init(red: 245.0 / 255, green: 241.0 / 255, blue: 232.0 / 255),
                coverArtworkID: String? = nil, pages: [Page] = [],
                coverStock: BookCoverStock? = nil, paperStock: BookPaperStock? = nil) {
        self.binding = binding
        self.surface = surface
        self.coverColor = coverColor
        self.paperColor = paperColor
        self.coverArtworkID = coverArtworkID
        self.pages = pages
        self.coverStock = coverStock
        self.paperStock = paperStock
    }

    public var spreads: [ReadingPages] {
        ReadingPages.spreads(for: Array(0...pages.count))
    }

    public var sceneStyle: BookSceneStyle {
        BookSceneStyle(binding: binding, cover: coverColor.cgColor, paper: paperColor.cgColor, surface: surface)
    }

    public var resolvedCoverStock: BookCoverStock {
        coverStock ?? (binding == .cloth ? .linen : .matteBoard)
    }

    public var resolvedPaperStock: BookPaperStock {
        paperStock ?? (binding == .layflat ? .mountedMatte : binding == .booklet ? .satinPhoto : .uncoated)
    }

    /// Two facing surfaces share one physical leaf. An unpaired final face still has a back.
    public var leafCount: Int { pages.count / 2 + pages.count % 2 }

    public var textBlockThicknessMillimeters: Float { Float(leafCount) * resolvedPaperStock.thicknessMillimeters }

    /// Fore-edge thickness with the cover shut, including boards, pastedowns and closing clearances.
    public var closedThicknessMillimeters: Float {
        textBlockThicknessMillimeters + 2 * (Float(binding.boardThickness) + binding.pastedownThickness)
            + BookBinding.pastedownClearance + BookBinding.closingClearance
    }

    /// The host resolves only the visible faces; blank faces still use their modeled paper color.
    public func spread(at index: Int, artwork: (String) -> CGImage?) -> ReadingSpread? {
        let orderedSpreads = spreads
        guard orderedSpreads.indices.contains(index) else { return nil }
        let spread = orderedSpreads[index]
        return ReadingSpread(left: image(for: spread.left), right: image(for: spread.right), pages: spread)

        func image(for index: Int?) -> CGImage? {
            guard let index else { return nil }
            let id = index == 0 ? coverArtworkID : pages[index - 1].artworkID
            return id.flatMap(artwork)
        }
    }
}

public struct BookColor: Codable, Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: channel(red), green: channel(green), blue: channel(blue), alpha: 1)
    }

    private func channel(_ value: Double) -> CGFloat {
        value.isFinite ? CGFloat(min(1, max(0, value))) : 0
    }
}
