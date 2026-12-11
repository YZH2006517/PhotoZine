import CoreGraphics
import Foundation

struct MaterialVerification {
    let fixture: VerificationFixture
    let renderer: BookMetalRenderer

    func capture(to folder: URL) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rake = try BookMetalRenderer(device: renderer.device, outputColorSpace: .displayP3, lighting: .grazing)
        let studio = try BookMetalRenderer(device: renderer.device, outputColorSpace: .displayP3)
        for candidate in [rake, studio] {
            candidate.setArtwork(fixture.artwork)
            try candidate.prepareArtwork(ids: ["cover", "page-1", "page-2"])
        }
        let base = fixture.book(.cloth)
        let coverCamera = BookCamera(target: SIMD3(174, 6.6, 114), distance: 66,
                                     azimuth: -0.54, elevation: 0.41, verticalFieldOfView: 0.51)
        let paperCamera = BookCamera(target: SIMD3(171, 6.15, 114), distance: 67,
                                     azimuth: -0.57, elevation: 0.43, verticalFieldOfView: 0.51)
        let whole = BookCamera(target: SIMD3(0, 22, 0), distance: 645,
                               azimuth: 0.30, elevation: 0.87, verticalFieldOfView: 0.62)
        for stock in BookCoverStock.allCases {
            var book = base
            book.coverStock = stock
            try save(book, .resting(at: 0), coverCamera, "\(stock.rawValue)-macro", rake)
            try save(book, .resting(at: 0), coverCamera, "\(stock.rawValue)-studio", studio)
            try save(book, .resting(at: 0), whole, "\(stock.rawValue)-read", studio)
        }
        for stock in BookPaperStock.allCases {
            var book = base
            book.paperStock = stock
            let frame = BookFrame.resting(at: 1)
            try save(book, frame, paperCamera, "\(stock.rawValue)-macro", rake)
            try save(book, frame, paperCamera, "\(stock.rawValue)-studio", studio)
            try save(book, frame, whole, "\(stock.rawValue)-read", studio)
        }
        // A complete sweep with studio lighting catches unintended shading changes on the desk.
        for step in 0..<60 {
            let phase = Float(step) / 59
            let camera = VerificationCapture(fixture: fixture, renderer: renderer).camera
            let frame = BookFrame(source: 0, destination: 1, progress: phase)
            let image = try renderer.image(book: base, frame: frame, camera: camera, width: 1024, height: 768).image
            try VerificationFixture.write(image, to: folder.appendingPathComponent(String(format: "Sweep-%02d.png", step)))
        }
        let message = "15 张 Display P3 材质样张与 60 张阴影复核帧已导出"
        try message.write(to: folder.appendingPathComponent("Complete.txt"), atomically: true, encoding: .utf8)
        return message

        func save(_ book: BookModel, _ frame: BookFrame, _ camera: BookCamera, _ title: String,
                  _ engine: BookMetalRenderer) throws {
            let image = try engine.image(book: book, frame: frame, camera: camera, width: 1440, height: 1000).image
            guard image.colorSpace?.name == CGColorSpace.displayP3 else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
            try VerificationFixture.write(image, to: folder.appendingPathComponent(title + ".png"))
        }
    }
}
