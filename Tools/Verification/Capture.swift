import Foundation
import CoreGraphics
import ImageIO
import Darwin
import QuartzCore

struct VerificationCapture {
    let fixture: VerificationFixture
    let renderer: BookMetalRenderer
    let camera = BookCamera(target: SIMD3(0, 27, 0), distance: 700, azimuth: 0.16, elevation: 0.95, verticalFieldOfView: 0.62)

    func capture(to folder: URL) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try renderer.prepareArtwork(ids: fixture.artwork.keys.sorted())
        let book = fixture.book(.cloth)
        let desktopMemory = processFootprint()
        let firstStart = CACurrentMediaTime()
        _ = try renderer.image(book: book, frame: .resting(at: 0), camera: camera, width: 1024, height: 768)
        let firstMilliseconds = (CACurrentMediaTime() - firstStart) * 1000
        let phases: [Float] = [0, 0.012, 0.16, 0.36, 0.49, 0.50, 0.51, 0.66, 0.86, 0.965, 0.991, 1]
        for (index, phase) in phases.enumerated() {
            let key = String(format: "%02d", index)
            try save(book, .init(source: 0, destination: 1, progress: phase), camera, "Metal-\(key)")
            try save(book, .init(source: 1, destination: 0, progress: phase), camera, "Reverse-\(key)")
        }
        for binding in BookBinding.allCases {
            let sample = fixture.book(binding)
            try save(sample, .init(source: 2, destination: 3, progress: 0.43), camera, "Binding-\(binding.rawValue)")
        }
        try save(book, .resting(at: 0), BookCamera(target: SIMD3(169, 4, 112), distance: 101, azimuth: 0.58,
                                                   elevation: 0.49, verticalFieldOfView: 0.48), "Linen-Close")
        for stock in BookPaperStock.allCases {
            var media = book
            media.paperStock = stock
            try save(media, .init(source: 1, destination: 2, progress: 0.09),
                     BookCamera(target: SIMD3(151, 8.8, 109), distance: 108, azimuth: 0.54, elevation: 0.52,
                                verticalFieldOfView: 0.53), "Paper-\(stock.rawValue)")
        }
        var times: [BookRenderStatistics] = []
        var wallTimes: [Double] = []
        var memorySamples: [UInt64] = []
        for index in 0..<120 {
            let phase = Float(index % 60) / 59
            let frame = BookFrame(source: index < 60 ? 0 : 1, destination: index < 60 ? 1 : 0, progress: phase)
            let start = CACurrentMediaTime()
            let measured = try renderer.image(book: book, frame: frame, camera: camera, width: 1024, height: 768)
            wallTimes.append((CACurrentMediaTime() - start) * 1000)
            times.append(measured.statistics)
            if let bytes = processFootprint() { memorySamples.append(bytes) }
            if index < 60 {
                let name = String(format: "Sweep-%02d.png", index)
                try VerificationFixture.write(measured.image, to: folder.appendingPathComponent(name))
            }
        }
        let gpu = times.compactMap(\.gpuMilliseconds)
        let memory = (times.map(\.metalAllocatedBytes).max() ?? 0) / (1024 * 1024)
        let equivalentA = try renderer.image(book: book, frame: .init(source: 0, destination: 1, progress: 0.625),
                                             camera: camera, width: 1024, height: 768).image
        let equivalentB = try renderer.image(book: book, frame: .init(source: 1, destination: 0, progress: 0.375),
                                             camera: camera, width: 1024, height: 768).image
        let identical = (equivalentA.dataProvider?.data as Data?) == (equivalentB.dataProvider?.data as Data?)
        let result = "\(renderer.device.name) · 1024×768 · 120 帧\n" +
            "CPU 编码中位 \(percentile(times.map(\.cpuMilliseconds), 0.50)) ms，P95 \(percentile(times.map(\.cpuMilliseconds), 0.95)) ms\n" +
            "GPU 中位 \(percentile(gpu, 0.50)) ms，P95 \(percentile(gpu, 0.95)) ms\n" +
            "同步出图中位 \(percentile(wallTimes, 0.50)) ms，P95 \(percentile(wallTimes, 0.95)) ms\n" +
            "预加载后的首次离屏帧 \(String(format: "%.2f", firstMilliseconds)) ms\n" +
            "进程物理内存 \(mebibytes(desktopMemory)) → \(mebibytes(memorySamples.max())) MiB\n" +
            "Metal 设备分配峰值 \(memory > 0 ? "\(memory) MiB" : "未报告")\n" +
            "同姿态正反向像素 \(identical ? "完全一致" : "存在差异")"
        for (index, phase) in phases.enumerated() { try saveLegacyFrame(phase, String(format: "Legacy-%02d", index)) }
        for index in 0..<60 { try saveLegacyFrame(Float(index) / 59, String(format: "Sweep-Legacy-%02d", index)) }
        try saveLegacyCrop(book, source: 0, target: 1, phase: 0, filename: "Linen-Legacy")
        try saveLegacyCrop(book, source: 1, target: 2, phase: 0.09, filename: "Paper-Legacy")
        try result.write(to: folder.appendingPathComponent("Timings.txt"), atomically: true, encoding: .utf8)
        return result

        func save(_ book: BookModel, _ frame: BookFrame, _ camera: BookCamera, _ name: String) throws {
            let rendered = try renderer.image(book: book, frame: frame, camera: camera, width: 1024, height: 768)
            try VerificationFixture.write(rendered.image, to: folder.appendingPathComponent("\(name).png"))
        }

        func saveLegacyFrame(_ phase: Float, _ name: String) throws {
            let image = fixture.legacy(book, source: 0, target: 1, phase: phase, width: 1024, height: 768)
            try VerificationFixture.write(image, to: folder.appendingPathComponent("\(name).png"))
        }

        func saveLegacyCrop(_ book: BookModel, source: Int, target: Int, phase: Float, filename: String) throws {
            let size = CGSize(width: 4096, height: 3072)
            let full = fixture.legacy(book, source: source, target: target, phase: phase,
                                      width: Int(size.width), height: Int(size.height))
            let page = BookScene.pageFrame(in: size, closed: source == 0)
            let bounds = CGRect(x: page.maxX - 690, y: page.maxY - 535, width: 935, height: 700)
            guard let cropped = full.cropping(to: bounds) else { throw CocoaError(.fileWriteUnknown) }
            try VerificationFixture.write(cropped, to: folder.appendingPathComponent("\(filename).png"))
        }

        func percentile(_ values: [Double], _ p: Double) -> String {
            guard !values.isEmpty else { return "—" }
            return String(format: "%.2f", values.sorted()[Int(Double(values.count - 1) * p)])
        }

        func mebibytes(_ bytes: UInt64?) -> String {
            bytes.map { String(format: "%.1f", Double($0) / 1_048_576) } ?? "—"
        }
    }

    private func processFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }
}
