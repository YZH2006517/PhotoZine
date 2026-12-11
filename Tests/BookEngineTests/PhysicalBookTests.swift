@testable import BookEngine
import CoreGraphics
import Metal
import simd
import XCTest

final class PhysicalBookTests: XCTestCase {
    func testClosedBookThicknessMatchesTheForeEdgeAndFollowsTheSelectedPaper() throws {
        var book = BookModel(pages: (0..<96).map { _ in .init() })
        XCTAssertEqual(book.leafCount, 48)
        XCTAssertEqual(book.textBlockThicknessMillimeters, 9.12, accuracy: 0.0001)
        XCTAssertEqual(book.closedThicknessMillimeters, 15.65, accuracy: 0.0001)
        func measure(_ book: BookModel) throws -> Float {
            let mesh = try PhysicalBook(model: book, frame: .resting(at: 0)).mesh
            let vertices = mesh.parts.filter(\.castsShadow).flatMap { mesh.indices[$0.indices] }
            let heights = vertices.map { mesh.vertices[Int($0)].position }.filter { $0.x > 181 }.map(\.y)
            return try XCTUnwrap(heights.max()) - XCTUnwrap(heights.min())
        }
        XCTAssertEqual(try measure(book), book.closedThicknessMillimeters, accuracy: 0.0001)
        book.paperStock = .mountedMatte
        XCTAssertEqual(book.closedThicknessMillimeters, 55.49, accuracy: 0.0001)
        XCTAssertEqual(try measure(book), book.closedThicknessMillimeters, accuracy: 0.0001)
    }

    func testTallTextBlockClearsTheForeBoardThroughoutOpening() throws {
        let book = BookModel(coverArtworkID: "cover", pages: (0..<96).map { _ in .init() }, paperStock: .mountedMatte)
        let top = Float(book.binding.boardThickness) + book.binding.pastedownThickness
            + 0.22 + BookBinding.pastedownClearance + book.textBlockThicknessMillimeters
        var materialCoordinates: [SIMD4<Float>]?
        for step in 0...120 {
            let p = Float(step) / 120
            let mesh = try PhysicalBook(model: book, frame: .init(source: 0, destination: 1, progress: p)).mesh
            let cover = try XCTUnwrap(mesh.parts.firstIndex { $0.artwork == "cover" })
            let foreVertices = mesh.parts[cover..<(cover + 6)].flatMap { mesh.indices[$0.indices] }.map { mesh.vertices[Int($0)].position }
            XCTAssertFalse(foreVertices.contains { $0.x > 2.5 && $0.y < top - 0.001 }, "Cover intersects the book block at \(p)")
            XCTAssertFalse(foreVertices.contains { $0.y < 0.219 }, "Cover intersects the desk at \(p)")
            let spine = mesh.parts.filter { $0.component == .caseSpine }
            XCTAssertEqual(spine.count, 4)
            XCTAssertTrue(spine.allSatisfy(\.castsShadow))
            let coordinates = spine.flatMap { mesh.indices[$0.indices] }.map { mesh.vertices[Int($0)].coordinates }
            if let materialCoordinates { XCTAssertEqual(coordinates, materialCoordinates) }
            materialCoordinates = coordinates
        }
    }

    func testSpineWrapReachesBothCoverSkinsAcrossTheFullLength() throws {
        for binding in BookBinding.allCases {
            let book = sampleBook(binding)
            let board = Float(binding.boardThickness)
            for step in 0...32 {
                let progress = Float(step) / 32
                let mesh = try PhysicalBook(model: book, frame: .init(source: 0, destination: 1, progress: progress)).mesh
                let exterior = try XCTUnwrap(mesh.parts.first { $0.component == .caseSpine })
                let points = Set(mesh.indices[exterior.indices]).sorted().map { mesh.vertices[Int($0)].position }
                let count = points.count / 2
                let rear = [points[0], points[count]]
                let front = [points[count - 1], points[points.count - 1]]
                let theta = progress * .pi
                let normal = SIMD2(-sin(theta), cos(theta))
                let along = SIMD2(cos(theta), sin(theta))
                let closing = 0.22 + book.closedThicknessMillimeters - board / 2
                let p = unit((progress - 0.42) / 0.58)
                let pivot = blend(closing, 0.22 + board / 2, p * p * (3 - 2 * p))
                for (back, forward) in zip(rear, front) {
                    XCTAssertEqual(back.y, 0.26, accuracy: 0.0001)
                    XCTAssertEqual(back.z, forward.z, accuracy: 0.0001)
                    let local = SIMD2(forward.x, forward.y - pivot)
                    XCTAssertEqual(simd_dot(local, normal), board / 2 - 0.04, accuracy: 0.0001)
                    XCTAssertEqual(simd_dot(local, along), back.x, accuracy: 0.0001)
                    XCTAssertGreaterThan(back.x, 1.5)
                }
            }
        }
    }

    func testBothPaperFacesContinueThroughTheBoundJoint() throws {
        for binding in BookBinding.allCases {
            let book = sampleBook(binding)
            for p: Float in [0, 0.22, 0.48, 0.6, 0.77, 1] {
                let mesh = try PhysicalBook(model: book, frame: .init(source: 1, destination: 2, progress: p)).mesh
                let joint = mesh.parts.filter { $0.component == .leafJoint }
                XCTAssertEqual(joint.count, 4)
                for (index, faceID) in ["p1", "p2"].enumerated() {
                    let face = try XCTUnwrap(mesh.parts.first { $0.artwork == faceID })
                    let root = Set(mesh.indices[face.indices]).map { mesh.vertices[Int($0)] }
                        .filter { $0.coordinates.z == (index == 0 ? 0 : 1) }
                    let facing = Set(mesh.indices[joint[index].indices]).map { mesh.vertices[Int($0)] }
                        .filter { $0.coordinates.x == 2.5 }
                    XCTAssertEqual(root.count, LeafBend.rows + 1)
                    XCTAssertEqual(facing.count, root.count)
                    for point in root {
                        XCTAssertTrue(facing.contains {
                            simd_distance($0.position, point.position) < 0.0001 && simd_distance($0.normal, point.normal) < 0.0001
                        }, "\(binding) at \(p), face \(faceID)")
                    }
                }
            }
        }
    }

    func testEarlyLeavesClearTheTallStackAtTheGutter() throws {
        for stock in BookPaperStock.allCases {
            let book = BookModel(pages: (1...96).map { .init(artworkID: "page-\($0)") }, paperStock: stock)
            let caliper = stock.thicknessMillimeters
            let topOfRightStack = 0.22 + Float(book.binding.boardThickness) + book.binding.pastedownThickness
                + BookBinding.pastedownClearance + Float(book.leafCount - 1) * caliper
            for step in 1..<48 {
                let p = Float(step) / 48
                let mesh = try PhysicalBook(model: book, frame: .init(source: 1, destination: 2, progress: p)).mesh
                let movingBack = try XCTUnwrap(mesh.parts.first { $0.artwork == "page-2" })
                let penetrates = Set(mesh.indices[movingBack.indices]).contains {
                    let point = mesh.vertices[Int($0)].position
                    return point.x > 2.55 && point.x < 179.9 && point.y < topOfRightStack - 0.075
                }
                XCTAssertFalse(penetrates, "\(stock) at \(p)")
            }
        }
    }

    func testSurfaceProfilesAndPaperCoreDiffer() throws {
        XCTAssertLessThan(BookCoverStock.linen.surfaceProperties.roughness, BookCoverStock.matteBoard.surfaceProperties.roughness)
        XCTAssertGreaterThan(BookCoverStock.linen.surfaceProperties.grazingReflectance,
                             BookCoverStock.matteBoard.surfaceProperties.grazingReflectance)
        XCTAssertLessThan(BookPaperStock.satinPhoto.surfaceProperties.roughness, BookPaperStock.uncoated.surfaceProperties.roughness)
        XCTAssertLessThan(BookPaperStock.mountedMatte.bendCompliance, BookPaperStock.uncoated.bendCompliance)
        XCTAssertEqual(BookRenderColorSpace.displayP3.cgColorSpace.name, CGColorSpace.displayP3)
        let mounted = sampleBook(.layflat)
        let mesh = try PhysicalBook(model: mounted, frame: .resting(at: 1)).mesh
        let edges = mesh.parts.filter { $0.finish.cutStock == .mountedMatte }
        XCTAssertFalse(edges.isEmpty)
        XCTAssertTrue(edges.allSatisfy { $0.finish.detail == BookPaperStock.mountedMatte.thicknessMillimeters })
    }

    func testCoverTextureCoordinatesStayJoinedAroundTheBevelDuringTurns() throws {
        let book = sampleBook(.cloth)
        func cover(at progress: Float) throws -> ([SIMD4<Float>], Int) {
            let mesh = try PhysicalBook(model: book, frame: .init(source: 0, destination: 1, progress: progress)).mesh
            let front = try XCTUnwrap(mesh.parts.firstIndex { $0.artwork == "cover" })
            let face = Set(mesh.indices[mesh.parts[front].indices]).map { mesh.vertices[Int($0)] }
            let sides = Set(mesh.parts[(front + 2)..<(front + 6)].flatMap { mesh.indices[$0.indices] }).sorted()
            var joined = 0
            for index in sides {
                let edge = mesh.vertices[Int(index)]
                if let point = face.first(where: { simd_distance($0.position, edge.position) < 1e-5 }) {
                    XCTAssertEqual(edge.coordinates.x, point.coordinates.x, accuracy: 0.0001)
                    XCTAssertEqual(edge.coordinates.y, point.coordinates.y, accuracy: 0.0001)
                    joined += 1
                }
            }
            return (sides.map { mesh.vertices[Int($0)].coordinates }, joined)
        }
        let closed = try cover(at: 0)
        let turned = try cover(at: 0.5)
        XCTAssertGreaterThan(closed.1, 65)
        XCTAssertEqual(closed.1, turned.1)
        XCTAssertEqual(closed.0, turned.0)
    }

    func testLegacyDocumentsResolveTheirMaterialsWithoutMigration() throws {
        let bytes = Data(#"{"binding":"layflat","surface":"limestone","coverColor":{"red":0.15,"green":0.22,"blue":0.30},"paperColor":{"red":0.96,"green":0.95,"blue":0.91},"pages":[]}"#.utf8)
        let book = try JSONDecoder().decode(BookModel.self, from: bytes)
        XCTAssertEqual(book.resolvedCoverStock, .matteBoard)
        XCTAssertEqual(book.resolvedPaperStock, .mountedMatte)
        XCTAssertEqual(book.resolvedPaperStock.thicknessMillimeters, 1.02)
        XCTAssertEqual(try JSONDecoder().decode(BookModel.self, from: JSONEncoder().encode(book)), book)
    }

    func testFrameReversalAndRepeatedFramesProduceSameGeometry() throws {
        let book = sampleBook(.cloth)
        for source in 0..<(book.spreads.count - 1) {
            for step in [0, 1, 17, 32, 63, 64] {
                let p = Float(step) / 64
                let forwards = BookFrame(source: source, destination: source + 1, progress: p)
                let backwards = BookFrame(source: source + 1, destination: source, progress: 1 - p)
                let a = try PhysicalBook(model: book, frame: forwards).mesh
                let b = try PhysicalBook(model: book, frame: backwards).mesh
                XCTAssertEqual(a.indices, b.indices)
                XCTAssertEqual(a.parts.map(\.artwork), b.parts.map(\.artwork))
                XCTAssertEqual(a.vertices.map(\.position), b.vertices.map(\.position))
                XCTAssertEqual(a.vertices.map(\.normal), b.vertices.map(\.normal))
            }
        }
        XCTAssertThrowsError(try PhysicalBook(model: book, frame: .init(source: 0, destination: 2, progress: 0.1))) {
            XCTAssertEqual($0 as? BookFrame.Error, .nonAdjacentSpreads)
        }
    }

    func testSolidCoverKeepsAContinuousLightSpaceSilhouette() throws {
        for binding in BookBinding.allCases {
            let book = sampleBook(binding)
            var last: [SIMD4<Float>]?
            var uprightWidth: Float = 0
            for tick in 0...240 {
                let p = Float(tick) / 240
                let mesh = try PhysicalBook(model: book, frame: .init(source: 0, destination: 1, progress: p)).mesh
                let face = try XCTUnwrap(mesh.parts.first { $0.artwork == "cover" })
                // A plate consists of two faces and four bevel/edge parts, all in the shadow pass.
                let index = try XCTUnwrap(mesh.parts.firstIndex { $0.indices == face.indices })
                XCTAssertTrue(mesh.parts[index..<(index + 6)].allSatisfy(\.castsShadow))
                let vertexIDs = Set(mesh.parts[index..<(index + 6)].flatMap { mesh.indices[$0.indices] }).sorted()
                let silhouette = vertexIDs.map { BookLight.matrix * mesh.vertices[Int($0)].position }
                if tick == 120 {
                    let x = vertexIDs.map { mesh.vertices[Int($0)].position.x }
                    uprightWidth = try XCTUnwrap(x.max()) - XCTUnwrap(x.min())
                }
                if let last {
                    let longest = zip(last, silhouette).map { simd_distance($0, $1) }.max() ?? 1
                    XCTAssertLessThan(longest, 0.009, "\(binding), frame \(tick)")
                }
                last = silhouette
            }
            XCTAssertEqual(uprightWidth, Float(binding.boardThickness), accuracy: 0.002)
        }
    }

    func testLeafGripBendsMoreThanMountedStockAndKeepsArtworkOrientation() throws {
        let loose = LeafBend(phase: 0.40, grip: .init(across: 0.98, down: 1), flexibility: BookPaperStock.uncoated.flexibility,
                             startHeight: 3.4, endHeight: 2.9, clearance: 0.7, gutterCurve: 0.035)
        let rigid = LeafBend(phase: loose.phase, grip: loose.grip, flexibility: BookPaperStock.mountedMatte.flexibility,
                             startHeight: loose.startHeight, endHeight: loose.endHeight, clearance: loose.clearance, gutterCurve: 0.035)
        func tipVariation(_ bend: LeafBend) throws -> Float {
            let first = try XCTUnwrap(bend.profile(row: 0).last)
            let last = try XCTUnwrap(bend.profile(row: LeafBend.rows).last)
            return simd_distance(SIMD2(first.x, first.y), SIMD2(last.x, last.y))
        }
        XCTAssertGreaterThan(try tipVariation(loose), try tipVariation(rigid) * 3)
        let book = sampleBook(.cloth)
        for (p, id) in [(0.0 as Float, "p1"), (1, "p2")] {
            let mesh = try PhysicalBook(model: book, frame: .init(source: 1, destination: 2, progress: p)).mesh
            let part = try XCTUnwrap(mesh.parts.first { $0.artwork == id })
            let vertices = mesh.indices[part.indices].map { mesh.vertices[Int($0)] }
            let left = try XCTUnwrap(vertices.first { $0.coordinates.z == 0 })
            let right = try XCTUnwrap(vertices.first { $0.coordinates.z == 1 })
            XCTAssertLessThan(left.position.x, right.position.x)
            XCTAssertGreaterThan(left.normal.y, 0.99)
            XCTAssertLessThan(left.position.z, 0)
        }
    }

    func testSettlingSupportsSlowDragFastTurnPauseAndReturn() {
        for binding in BookBinding.allCases {
            for (position, speed, target) in [(0.30 as Float, 0 as Float, 0 as Float), (0.30, 3.2, 1),
                                               (0.69, -3, 0), (0.69, 0.1, 1), (1, 0, 1)] {
                let motion = BookSettle(progress: position, velocity: speed, binding: binding)
                XCTAssertEqual(motion.progress(at: 0), position)
                XCTAssertEqual(motion.progress(at: Double.infinity), target)
                XCTAssertEqual(motion.progress(at: motion.duration), target)
                let sequence = (0...60).map { motion.progress(at: motion.duration * Double($0) / 60) }
                XCTAssertTrue(zip(sequence, sequence.dropFirst()).allSatisfy { target > 0 ? $0 <= $1 : $0 >= $1 })
                XCTAssertEqual(motion.progress(at: .nan), position)
            }
        }
    }

    func testMetalRendersIdenticalOffscreenPixelsForEquivalentPoses() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable in this test process") }
        let renderer = try BookMetalRenderer(device: device, quality: .interactive)
        let book = sampleBook(.cloth)
        let first = try renderer.image(book: book, frame: .init(source: 0, destination: 1, progress: 0.625), width: 640, height: 480)
        let second = try renderer.image(book: book, frame: .init(source: 1, destination: 0, progress: 0.375), width: 640, height: 480)
        XCTAssertEqual(first.image.dataProvider?.data as Data?, second.image.dataProvider?.data as Data?)
        XCTAssertGreaterThan(first.statistics.cpuMilliseconds, 0)
    }

    func testMetalPreservesLeftDeskShadowAcrossTheCoverSweep() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable in this test process") }
        let renderer = try BookMetalRenderer(device: device, quality: .high)
        let book = sampleBook(.cloth)
        let width = 640, height = 480
        let camera = BookCamera(target: SIMD3(0, 27, 0), distance: 700, azimuth: 0.16,
                                elevation: 0.95, verticalFieldOfView: 0.62)
        let view = camera.projection(aspect: Float(width) / Float(height)).matrix
        // A strip beyond the front edge remains visible to the camera throughout the turn.
        let samples = stride(from: -160, through: -15, by: 4).flatMap { x in
            stride(from: 129, through: 163, by: 4).map { z in
                let clip = view * SIMD4(Float(x), 0, Float(z), 1)
                let column = Int((0.5 + 0.5 * clip.x / clip.w) * Float(width))
                let row = Int((0.5 - 0.5 * clip.y / clip.w) * Float(height))
                return (row * width + column) * 4
            }
        }
        var brightness: [Double] = []
        for step in 0..<60 {
            let frame = BookFrame(source: 0, destination: 1, progress: Float(step) / 59)
            let image = try renderer.image(book: book, frame: frame, camera: camera, width: width, height: height).image
            let bytes = try XCTUnwrap(image.dataProvider?.data as Data?)
            let total = bytes.withUnsafeBytes { (pixels: UnsafeRawBufferPointer) in
                samples.reduce(0.0) {
                    $0 + Double(pixels[$1]) * 0.0722 + Double(pixels[$1 + 1]) * 0.7152 + Double(pixels[$1 + 2]) * 0.2126
                }
            }
            brightness.append(total / Double(samples.count))
        }
        XCTAssertLessThan(try XCTUnwrap(brightness.min()), brightness[0] - 14, "The cover must cast a visible shadow")
        let differences = zip(brightness, brightness.dropFirst()).map { abs($0 - $1) }
        XCTAssertLessThan(try XCTUnwrap(differences.max()), 5, "The sampled strip must not flash between adjacent frames")
        XCTAssertLessThan(differences[29], 4)
        XCTAssertLessThan(differences[0], 2)
        XCTAssertLessThan(differences[58], 2)
    }

    private func sampleBook(_ binding: BookBinding) -> BookModel {
        BookModel(binding: binding, coverArtworkID: "cover", pages: (1...8).map { .init(artworkID: "p\($0)") })
    }
}
