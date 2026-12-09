import Foundation
import Observation
import PhotosUI
import SwiftUI
import ImageIO
import Vision
import CoreImage

enum BookStyle: String, CaseIterable, Codable, Identifiable {
    case ivory, indigo, moss
    var id: Self { self }
    var title: String {
        switch self {
        case .ivory: "米白画册"
        case .indigo: "蓝调笔记"
        case .moss: "苔绿档案"
        }
    }
    var paper: Color {
        switch self {
        case .ivory: Color(red: 0.97, green: 0.94, blue: 0.87)
        case .indigo: Color(red: 0.88, green: 0.91, blue: 0.98)
        case .moss: Color(red: 0.89, green: 0.92, blue: 0.83)
        }
    }
    var ink: Color {
        switch self {
        case .ivory: Color(red: 0.24, green: 0.18, blue: 0.12)
        case .indigo: Color(red: 0.16, green: 0.23, blue: 0.44)
        case .moss: Color(red: 0.16, green: 0.26, blue: 0.16)
        }
    }
    var font: Font.Design { self == .indigo ? .monospaced : .serif }

}

enum BookTemplate: String, Codable, CaseIterable, Identifiable {
    case gallery, street, field, postcard, contact

    var id: Self { self }
    var title: String {
        switch self {
        case .gallery: "留白画册"
        case .street: "城市日记"
        case .field: "自然笔记"
        case .postcard: "旅途明信片"
        case .contact: "胶片索引"
        }
    }

    var detail: String {
        switch self {
        case .gallery: "单图留白 · 少量文字"
        case .street: "跨页节奏 · 大小图混排"
        case .field: "主图与细节 · 章节式编排"
        case .postcard: "横幅双图 · 旅行图注"
        case .contact: "密集网格 · 连续影像"
        }
    }

    var style: BookStyle {
        switch self {
        case .gallery, .postcard: .ivory
        case .street, .contact: .indigo
        case .field: .moss
        }
    }

    var coverColor: Color {
        switch self {
        case .gallery: style.paper
        case .street: Color(red: 0.20, green: 0.25, blue: 0.39)
        case .field: Color(red: 0.35, green: 0.40, blue: 0.27)
        case .postcard: Color(red: 0.72, green: 0.38, blue: 0.27)
        case .contact: Color(red: 0.81, green: 0.74, blue: 0.57)
        }
    }

    var coverInk: Color {
        switch self {
        case .gallery, .contact: style.ink
        case .street, .field, .postcard: Color(red: 0.99, green: 0.96, blue: 0.88)
        }
    }

    var rhythm: [Int] {
        switch self {
        case .gallery: [1]
        case .street: [1, 3, 2]
        case .field: [3, 2, 1]
        case .postcard: [2, 1]
        case .contact: [6, 4]
        }
    }

    func layout(at index: Int) -> PageLayout {
        switch self {
        case .gallery, .contact: .grid
        case .street: index.isMultiple(of: 3) ? .grid : .feature
        case .field: .feature
        case .postcard: .band
        }
    }
}

enum PageLayout: String, CaseIterable, Codable, Identifiable {
    case grid, feature, band
    var id: Self { self }
    var title: String {
        switch self {
        case .grid: "网格"
        case .feature: "主图"
        case .band: "横排"
        }
    }

    func frames(count: Int, area: CGRect, gap: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        switch self {
        case .grid:
            let columns = count == 1 ? 1 : (count <= 4 ? 2 : 3)
            let rows = (count + columns - 1) / columns
            let height = (area.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
            return (0..<rows).flatMap { row in
                let items = min(columns, count - row * columns)
                let width = (area.width - CGFloat(items - 1) * gap) / CGFloat(items)
                return (0..<items).map { column in
                    CGRect(x: area.minX + CGFloat(column) * (width + gap),
                           y: area.minY + CGFloat(row) * (height + gap), width: width, height: height)
                }
            }
        case .feature:
            guard count > 1 else { return [area] }
            let main = CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height * 0.61)
            let rest = CGRect(x: area.minX, y: main.maxY + gap, width: area.width,
                              height: area.maxY - main.maxY - gap)
            return [main] + Self.grid.frames(count: count - 1, area: rest, gap: gap)
        case .band:
            let rows = min(3, count)
            let height = (area.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
            return (0..<rows).flatMap { row in
                let items = count / rows + (row < count % rows ? 1 : 0)
                let width = (area.width - CGFloat(items - 1) * gap) / CGFloat(items)
                return (0..<items).map { column in
                    CGRect(x: area.minX + CGFloat(column) * (width + gap),
                           y: area.minY + CGFloat(row) * (height + gap), width: width, height: height)
                }
            }
        }
    }
}

struct BookPhoto: Codable, Identifiable, Equatable {
    var id = UUID()
    var cutout: UUID?
    var zoom = 1.0
    var horizontal = 0.0
    var vertical = 0.0
    var rotation = 0.0
    var design: PhotoDesign?

    var appearance: PhotoDesign {
        get { design ?? PhotoDesign() }
        set { design = newValue == PhotoDesign() ? nil : newValue }
    }

    var imageID: UUID { cutout ?? id }

    func replacingImage(with imported: BookPhoto) -> BookPhoto {
        var replacement = self
        replacement.id = imported.id
        replacement.cutout = imported.cutout
        return replacement
    }
}

struct BookPage: Codable, Identifiable, Equatable {
    var id = UUID()
    var caption = ""
    var layout = PageLayout.grid
    var paper: BookStyle?
    var design: PageDesign?
    var photos: [BookPhoto] = []

    var appearance: PageDesign {
        get { design ?? PageDesign() }
        set { design = newValue == PageDesign() ? nil : newValue }
    }
}

struct PhotoBook: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = "未命名照片书"
    var subtitle = ""
    var style = BookStyle.ivory
    var cover: BookPhoto?
    var template: BookTemplate?
    var savedTemplateID: UUID?
    var readingSurface: ReadingSurface?
    var design: BookDesign?
    var pages: [BookPage] = []
    var edited = Date()

    var appearance: BookDesign {
        get { design ?? BookDesign() }
        set { design = newValue == BookDesign() ? nil : newValue }
    }

    var displayTitle: String {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "未命名照片书" : text
    }

    static func assembled(title: String, template: BookTemplate, photos: [BookPhoto]) -> Self {
        let rhythm = template.rhythm
        var pages: [BookPage] = []
        var offset = 0
        while offset < photos.count {
            let count = rhythm[pages.count % rhythm.count]
            let end = min(offset + count, photos.count)
            pages.append(BookPage(layout: template.layout(at: pages.count),
                                  photos: Array(photos[offset..<end])))
            offset = end
        }
        return Self(title: title, style: template.style, cover: photos.first, template: template,
                    pages: pages.isEmpty ? [BookPage(layout: template.layout(at: 0))] : pages)
    }

    mutating func applyTemplate(_ template: BookTemplate) {
        self.template = template
        savedTemplateID = nil
        style = template.style
        for index in pages.indices { pages[index].layout = template.layout(at: index) }
    }
}

enum BookError: LocalizedError {
    case unreadableImage, noSubject, render
    var errorDescription: String? {
        switch self {
        case .unreadableImage: "无法读取这张照片。"
        case .noSubject: "未识别到可抠出的主体。"
        case .render: "导出失败，请重试。"
        }
    }
}

@MainActor @Observable
final class BookStore {
    private(set) var books: [PhotoBook] = []
    private(set) var loadError: String?
    private(set) var savedTemplates: [SavedBookTemplate] = []
    private(set) var templateLoadError: String?
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let thumbnails = NSCache<NSString, UIImage>()
    private var index: URL { root.appending(path: "books.json") }
    private var templateIndex: URL { root.appending(path: "templates.json") }

    init(root: URL? = nil) {
        self.root = root ?? URL.applicationSupportDirectory.appending(path: "PaperVolume")
        thumbnails.totalCostLimit = 48 * 1024 * 1024
        do {
            try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: index.path) {
                books = try JSONDecoder().decode([PhotoBook].self, from: Data(contentsOf: index))
            }
        } catch {
            loadError = "无法读取本地书库。\n" + error.localizedDescription
        }

        do {
            if FileManager.default.fileExists(atPath: templateIndex.path) {
                savedTemplates = try JSONDecoder().decode([SavedBookTemplate].self, from: Data(contentsOf: templateIndex))
            }
        } catch {
            templateLoadError = "无法读取我的模板。"
        }
    }

    func saveTemplate(named name: String, from book: PhotoBook) throws {
        guard templateLoadError == nil else { throw CocoaError(.fileWriteUnknown) }
        let template = SavedBookTemplate(name: name, book: book)
        let revised = [template] + savedTemplates
        try JSONEncoder().encode(revised).write(to: templateIndex, options: .atomic)
        savedTemplates = revised
    }

    func save(_ book: PhotoBook) throws {
        guard loadError == nil else { throw CocoaError(.fileWriteUnknown) }
        var latest = book
        latest.edited = Date()
        var revised = books.filter { $0.id != book.id }
        revised.insert(latest, at: 0)
        try JSONEncoder().encode(revised).write(to: index, options: .atomic)
        books = revised
    }

    func remove(_ id: UUID) throws {
        guard loadError == nil else { throw CocoaError(.fileWriteUnknown) }
        let revised = books.filter { $0.id != id }
        try JSONEncoder().encode(revised).write(to: index, options: .atomic)
        books = revised
    }

    func thumbnail(_ id: UUID?) -> UIImage? {
        guard let id else { return nil }
        let key = id.uuidString as NSString
        if let image = thumbnails.object(forKey: key) { return image }
        guard let image = PhotoFiles.image(url: imageURL(id), maxPixels: 560) else { return nil }
        thumbnails.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4))
        return image
    }

    func imageURL(_ id: UUID) -> URL {
        root.appending(path: id.uuidString).appendingPathExtension("image")
    }

    func importPhotos(_ items: [PhotosPickerItem]) async -> (photos: [BookPhoto], failed: Int) {
        var photos: [BookPhoto] = []
        for item in items {
            let photo = BookPhoto()
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw BookError.unreadableImage
                }
                try await PhotoFiles.store(data, at: imageURL(photo.id))
                photos.append(photo)
            } catch {
                continue
            }
        }
        return (photos, items.count - photos.count)
    }

    func makeCutout(_ id: UUID) async throws -> UUID {
        let output = UUID()
        try await PhotoFiles.cutout(input: imageURL(id), output: imageURL(output))
        return output
    }
}

enum PhotoFiles {
    nonisolated static func image(url: URL, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(source, maxPixels: maxPixels).map { UIImage(cgImage: $0) }
    }

    nonisolated static func store(_ data: Data, at url: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cgImage = thumbnail(source, maxPixels: 2600),
                  let jpeg = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.92) else {
                throw BookError.unreadableImage
            }
            try jpeg.write(to: url, options: .atomic)
        }.value
    }

    nonisolated private static func thumbnail(_ source: CGImageSource, maxPixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    nonisolated static func cutout(input: URL, output: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            guard let source = image(url: input, maxPixels: 2000)?.cgImage else { throw BookError.unreadableImage }
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: source)
            try handler.perform([request])
            guard let result = request.results?.first, !result.allInstances.isEmpty else {
                throw BookError.noSubject
            }
            let buffer = try result.generateMaskedImage(
                ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false
            )
            let image = CIImage(cvPixelBuffer: buffer)
            guard let rendered = CIContext().createCGImage(image, from: image.extent),
                  let png = UIImage(cgImage: rendered).pngData() else { throw BookError.noSubject }
            try png.write(to: output, options: .atomic)
        }.value
    }
}
