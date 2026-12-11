import Foundation

/// Camera poses shared by the interactive inspector and the recorded verification frames.
enum InspectionView: Int, CaseIterable {
    case book, spine, foreEdge

    var title: String {
        switch self {
        case .book: "全书"
        case .spine: "书脊"
        case .foreEdge: "书口"
        }
    }

    func camera(for book: BookModel) -> BookCamera {
        let height = book.closedThicknessMillimeters
        return switch self {
        case .book: BookCamera(target: SIMD3(26, 30, 0), distance: max(605, 580 + height), azimuth: 0.13,
                               elevation: 0.68, verticalFieldOfView: 0.64)
        case .spine: BookCamera(target: SIMD3(0, max(4, height * 0.48), 110), distance: max(124, 102 + height), azimuth: -0.53,
                                elevation: 0.31, verticalFieldOfView: 0.55)
        case .foreEdge: BookCamera(target: SIMD3(171, max(4, height * 0.52), 105), distance: max(139, 110 + height), azimuth: 0.58,
                                   elevation: 0.30, verticalFieldOfView: 0.55)
        }
    }
}

struct SpineVerification {
    let renderer: BookMetalRenderer

    func capture(_ book: BookModel, to folder: URL) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let poses: [(String, BookFrame, InspectionView)] = [
            ("Closed-Fore-Edge", .resting(at: 0), .foreEdge),
            ("Closed-Spine", .resting(at: 0), .spine),
            ("Cover-45", .init(source: 0, destination: 1, progress: 0.25), .spine),
            ("Cover-90", .init(source: 0, destination: 1, progress: 0.50), .spine),
            ("Cover-135", .init(source: 0, destination: 1, progress: 0.75), .spine),
            ("Cover-Near-Landing", .init(source: 0, destination: 1, progress: 0.84), .spine),
            ("Open-Spine", .resting(at: 1), .spine),
            ("First-Leaf", .init(source: 1, destination: 2, progress: 0.48), .spine),
            ("First-Leaf-Late", .init(source: 1, destination: 2, progress: 0.60), .spine),
            ("Middle-Leaf", .init(source: book.leafCount / 2, destination: book.leafCount / 2 + 1, progress: 0.55), .spine)
        ]
        for (name, frame, view) in poses {
            let result = try renderer.image(book: book, frame: frame, camera: view.camera(for: book), width: 1280, height: 920)
            try VerificationFixture.write(result.image, to: folder.appendingPathComponent(name + ".png"))
        }
        let detail = String(format: "%@ · %d 张纸 · 书芯 %.2f mm · 合书 %.2f mm",
                            book.binding.title, book.leafCount, book.textBlockThicknessMillimeters, book.closedThicknessMillimeters)
        try detail.write(to: folder.appendingPathComponent("Dimensions.txt"), atomically: true, encoding: .utf8)
        return "\(poses.count) 张装订检查图已导出\n" + detail
    }
}
