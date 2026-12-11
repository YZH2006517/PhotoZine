import BookEngine
import CoreGraphics
import Foundation
import XCTest

final class BookEngineTests: XCTestCase {
    func testModelsRoundTripAndResolveOnlyTheVisibleFaces() throws {
        let book = BookModel(binding: .layflat, coverArtworkID: "cover", pages: [
            .init(artworkID: "page-1"), .init(artworkID: "page-2"), .init(), .init(artworkID: "page-4")
        ])
        let decoded = try JSONDecoder().decode(BookModel.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(decoded, book)
        XCTAssertEqual(book.spreads.map(\.left), [nil, nil, 2, 4])
        XCTAssertEqual(book.spreads.map(\.right), [0, 1, 3, nil])
        XCTAssertEqual(book.spreads.map(\.leftSheets), [0, 0, 1, 2])
        XCTAssertEqual(book.spreads.map(\.rightSheets), [2, 2, 1, 0])
        XCTAssertTrue(book.spreads[0].closed)

        var requested: [String] = []
        let spread = book.spread(at: 2) { id in
            requested.append(id)
            return nil
        }
        XCTAssertEqual(spread?.pages, book.spreads[2])
        XCTAssertEqual(requested, ["page-2"])
        XCTAssertNil(book.spread(at: -1) { _ in nil })
        XCTAssertNil(book.spread(at: 4) { _ in nil })
    }

    func testLayoutKeepsPanoramasAndAvoidsNegativeFrames() {
        XCTAssertEqual(BookLayoutGuide.suggested(for: [2.7], preferred: .grid), .matted)
        XCTAssertEqual(BookLayoutGuide.suggested(for: [0.55, 0.55], preferred: .band), .grid)
        XCTAssertEqual(BookLayoutGuide.suggested(for: [1.6, 1.6], preferred: .grid), .band)
        XCTAssertEqual(BookLayoutGuide.suggested(for: [.nan, -1], preferred: .feature), .feature)
        let area = CGRect(x: 0, y: 0, width: 15, height: 10)
        for layout in PageLayout.allCases {
            for count in [1, 2, 3, 9] {
                let frames = layout.frames(count: count, area: area, gap: 100)
                XCTAssertEqual(frames.count, count)
                for frame in frames {
                    XCTAssertGreaterThan(frame.width, 0)
                    XCTAssertGreaterThan(frame.height, 0)
                    XCTAssertLessThanOrEqual(frame.maxX, area.maxX + 0.0001)
                    XCTAssertLessThanOrEqual(frame.maxY, area.maxY + 0.0001)
                }
            }
        }
    }

    func testBlueCoverStillHasAVisibleEdgeAtNinetyDegrees() throws {
        let book = sampleBook(binding: .cloth)
        let size = CGSize(width: 540, height: 610)
        let closed = BookScene.pageFrame(in: size, closed: true)
        let open = BookScene.pageFrame(in: size)
        let hinge = Int((closed.minX + open.minX) / 2)
        let context = try frame(book, size: size, source: 0, target: 1, progress: 0.5, direction: .forward)
        // Sample the upright cover above the stationary board.
        let blueEdge = ((hinge - 3)...(hinge + 3)).contains { x in
            let color = pixel(context, x, 40)
            return color.blue - color.red > 28 && color.blue - color.green > 18
        }
        XCTAssertTrue(blueEdge)
    }

    func testLeftShadowKeepsItsStrengthAsTheCoverLandsAndLifts() throws {
        let size = CGSize(width: 540, height: 610)
        let rightPage = BookScene.pageFrame(in: size)
        let leftX = Int(rightPage.minX) - Int(rightPage.width) - 8
        let spineX = Int(rightPage.minX) - 4
        let y = Int(rightPage.midY) + 18
        for binding in BookBinding.allCases {
            let book = sampleBook(binding: binding)
            let open = try frame(book, size: size, source: 1, target: 0, progress: 0, direction: .backward)
            let closed = try frame(book, size: size, source: 1, target: 0, progress: 1, direction: .backward)
            let shadow = pixel(open, leftX, y).red
            let gutter = pixel(open, spineX, y).red
            XCTAssertLessThan(shadow, pixel(closed, leftX, y).red - 7)

            for progress: CGFloat in [0.001, 0.005, 0.01, 0.015] {
                let lifting = try frame(book, size: size, source: 1, target: 0, progress: progress, direction: .backward)
                let landing = try frame(book, size: size, source: 0, target: 1, progress: 1 - progress, direction: .forward)
                for turning in [lifting, landing] {
                    XCTAssertEqual(pixel(turning, leftX, y).red, shadow, accuracy: 5)
                }
                if progress == 0.001 {
                    XCTAssertEqual(pixel(lifting, spineX, y).red, gutter, accuracy: 5)
                    XCTAssertEqual(pixel(landing, spineX, y).red, gutter, accuracy: 5)
                    if binding != .booklet {
                        let edgeX = Int(rightPage.minX - rightPage.width / 2)
                        let edgeY = Int(rightPage.maxY) + 4
                        XCTAssertEqual(pixel(lifting, edgeX, edgeY).red, pixel(open, edgeX, edgeY).red, accuracy: 5)
                        XCTAssertEqual(pixel(landing, edgeX, edgeY).red, pixel(open, edgeX, edgeY).red, accuracy: 5)
                    }
                }
            }
        }
    }

    private func sampleBook(binding: BookBinding) -> BookModel {
        BookModel(binding: binding, coverColor: .init(red: 0.13, green: 0.28, blue: 0.74),
                  paperColor: .init(red: 0.95, green: 0.92, blue: 0.85),
                  pages: (0..<4).map { _ in .init() })
    }

    private func frame(_ book: BookModel, size: CGSize, source: Int, target: Int, progress: CGFloat,
                       direction: BookScene.TurnDirection) throws -> CGContext {
        let width = Int(size.width), height = Int(size.height)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        BookScene.draw(in: context, size: size, from: try XCTUnwrap(book.spread(at: source) { _ in nil }),
                       to: book.spread(at: target) { _ in nil }, progress: progress,
                       direction: direction, style: book.sceneStyle)
        return context
    }

    private func pixel(_ context: CGContext, _ x: Int, _ y: Int) -> (red: Int, green: Int, blue: Int) {
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        let index = y * context.bytesPerRow + x * 4
        return (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]))
    }
}
