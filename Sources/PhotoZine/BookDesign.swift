import Foundation
import CoreGraphics

struct BookColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double

    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

    var usesLightInk: Bool {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue) < 0.18
    }

    var deskGradient: (light: CGColor, dark: CGColor) {
        let light = CGColor(srgbRed: red * 0.86 + 0.14, green: green * 0.86 + 0.14,
                            blue: blue * 0.86 + 0.14, alpha: 1)
        let dark = CGColor(srgbRed: red * 0.76, green: green * 0.76, blue: blue * 0.76, alpha: 1)
        return (light, dark)
    }
}

struct ArtworkPlacement: Codable, Equatable {
    var scale = 1.0
    var horizontal = 0.0
    var vertical = 0.0
    var rotation = 0.0
}

enum ArtworkTextAlignment: String, CaseIterable, Codable, Identifiable {
    case leading, center, trailing

    var id: Self { self }
    var title: String {
        switch self {
        case .leading: "左对齐"
        case .center: "居中"
        case .trailing: "右对齐"
        }
    }
    var icon: String {
        switch self {
        case .leading: "text.alignleft"
        case .center: "text.aligncenter"
        case .trailing: "text.alignright"
        }
    }
}

struct ArtworkTextStyle: Codable, Equatable {
    var placement = ArtworkPlacement()
    var color: BookColor?
    var alignment = ArtworkTextAlignment.leading
    var bold = false
}

enum PhotoFinish: String, CaseIterable, Codable, Identifiable {
    case square, rounded, whiteBorder

    var id: Self { self }
    var title: String {
        switch self {
        case .square: "直角"
        case .rounded: "圆角"
        case .whiteBorder: "白边"
        }
    }
}

struct PhotoDesign: Codable, Equatable {
    var placement = ArtworkPlacement()
    var finish = PhotoFinish.square
    var opacity = 1.0
}

struct BookDesign: Codable, Equatable {
    var coverColor: BookColor?
    var paperColor: BookColor?
    var inkColor: BookColor?
    var deskColor: BookColor?
    var title = ArtworkTextStyle()
    var subtitle = ArtworkTextStyle()
}

struct PageDesign: Codable, Equatable {
    var paperColor: BookColor?
    var caption = ArtworkTextStyle()
}

struct SavedBookTemplate: Codable, Identifiable {
    let id: UUID
    let name: String
    private let baseTemplate: BookTemplate?
    private let style: BookStyle
    private let readingSurface: ReadingSurface?
    private let design: BookDesign?
    private let coverStyle: PhotoSlot?
    private let pages: [PagePattern]

    init(name: String, book: PhotoBook) {
        id = UUID()
        self.name = name
        baseTemplate = book.template
        style = book.style
        readingSurface = book.readingSurface
        design = book.design
        coverStyle = book.cover.map(PhotoSlot.init)
        pages = book.pages.map(PagePattern.init)
    }

    var pageCount: Int { max(1, pages.count) }

    var preview: PhotoBook {
        var book = PhotoBook(title: name)
        applyBookStyle(to: &book)
        return book
    }

    func assemble(title: String, photos: [BookPhoto]) -> PhotoBook {
        var book = PhotoBook(title: title, cover: photos.first)
        applyBookStyle(to: &book)
        var patterns = pages.isEmpty ? [PagePattern(layout: baseTemplate?.layout(at: 0) ?? .grid)] : pages
        if patterns.allSatisfy({ $0.slots.isEmpty }) {
            // A blank book can define a template before any images are added.
            for index in patterns.indices { patterns[index].slots = [PhotoSlot(BookPhoto())] }
        }
        let repeats = patterns.filter { !$0.slots.isEmpty }
        var offset = 0

        func page(from pattern: PagePattern) -> BookPage {
            let end = min(photos.count, offset + pattern.slots.count)
            let content = Array(photos[offset..<end])
            offset = end
            var page = BookPage(photos: content)
            pattern.apply(to: &page)
            return page
        }

        for pattern in patterns { book.pages.append(page(from: pattern)) }
        var overflow = 0
        while offset < photos.count {
            book.pages.append(page(from: repeats[overflow % repeats.count]))
            overflow += 1
        }
        return book
    }

    func apply(to book: inout PhotoBook) {
        applyBookStyle(to: &book)
        guard !pages.isEmpty else { return }
        for index in book.pages.indices {
            pages[index % pages.count].apply(to: &book.pages[index])
        }
    }

    private func applyBookStyle(to book: inout PhotoBook) {
        book.template = baseTemplate
        book.savedTemplateID = id
        book.style = style
        book.readingSurface = readingSurface
        book.design = design
        if let coverStyle, var cover = book.cover {
            coverStyle.apply(to: &cover)
            book.cover = cover
        }
    }

    private struct PhotoSlot: Codable {
        let zoom: Double
        let horizontal: Double
        let vertical: Double
        let rotation: Double
        let design: PhotoDesign?

        init(_ photo: BookPhoto) {
            zoom = photo.zoom
            horizontal = photo.horizontal
            vertical = photo.vertical
            rotation = photo.rotation
            design = photo.design
        }

        func apply(to photo: inout BookPhoto) {
            photo.zoom = zoom
            photo.horizontal = horizontal
            photo.vertical = vertical
            photo.rotation = rotation
            photo.design = design
        }
    }

    private struct PagePattern: Codable {
        let layout: PageLayout
        let paper: BookStyle?
        let design: PageDesign?
        var slots: [PhotoSlot]

        init(layout: PageLayout) {
            self.layout = layout
            paper = nil
            design = nil
            slots = []
        }

        init(_ page: BookPage) {
            layout = page.layout
            paper = page.paper
            design = page.design
            slots = page.photos.map(PhotoSlot.init)
        }

        func apply(to page: inout BookPage) {
            page.layout = layout
            page.paper = paper
            page.design = design
            for index in 0..<min(page.photos.count, slots.count) {
                slots[index].apply(to: &page.photos[index])
            }
        }
    }
}
