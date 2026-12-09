import SwiftUI
import UIKit
import AVFoundation

private enum ExportKind: String, CaseIterable, Identifiable {
    case jpg = "JPG"
    case pdf = "PDF"
    case mp4 = "MP4"

    var id: Self { self }
    var detail: String {
        switch self {
        case .jpg: "逐页导出，900 × 1200 或 1800 × 2400"
        case .pdf: "将所选页面合并为一个文件"
        case .mp4: "900 × 1200 竖版翻页视频"
        }
    }
}

struct ExportView: View {
    let book: PhotoBook
    let store: BookStore
    @Binding var exporting: Bool
    @State private var kind = ExportKind.pdf
    @State private var selected: Set<Int>
    @State private var highResolution = true
    @State private var progress = 0.0
    @State private var shared: SharePayload?
    @State private var error: String?

    init(book: PhotoBook, store: BookStore, exporting: Binding<Bool>) {
        self.book = book
        self.store = store
        _exporting = exporting
        _selected = State(initialValue: Set(0...book.pages.count))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.medium) {
            Picker("格式", selection: $kind) {
                ForEach(ExportKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(kind.detail).font(.footnote).foregroundStyle(.secondary)
            if kind == .jpg { Toggle("高清", isOn: $highResolution).font(.subheadline) }

            DisclosureGroup("页面 · \(selected.count) / \(book.pages.count + 1)") {
                Button(selected.count == book.pages.count + 1 ? "全不选" : "全选") {
                    selected = selected.count == book.pages.count + 1 ? [] : Set(0...book.pages.count)
                }
                .font(.caption.weight(.medium))
                .padding(.vertical, AppSpacing.small)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: AppSpacing.small) {
                        ForEach(0...book.pages.count, id: \.self) { index in
                            pageChoice(index)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .font(.subheadline)
            .padding(AppSpacing.medium)
            .background(AppInterface.field, in: RoundedRectangle(cornerRadius: AppCorner.control))

            if exporting {
                ProgressView(value: progress) { Text("正在生成 \(kind.rawValue)") }
            } else {
                Button(action: start) {
                    Label("生成并分享", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .prominentActionStyle()
                .disabled(selected.isEmpty)
            }
        }
        .disabled(exporting)
        .sheet(item: $shared) { payload in ShareFiles(files: payload.files) }
        .bookError($error)
    }

    private func pageChoice(_ index: Int) -> some View {
        Button {
            if !selected.insert(index).inserted { selected.remove(index) }
        } label: {
            VStack(spacing: AppSpacing.extraSmall) {
                store.artwork(book, index: index)
                    .frame(width: 46)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: selected.contains(index) ? "checkmark.circle.fill" : "circle")
                            .font(.caption)
                            .foregroundStyle(AppInterface.accent)
                            .background(.white, in: Circle())
                            .padding(AppSpacing.extraSmall)
                    }
                Text(index == 0 ? "封面" : "第 \(index) 页").font(.caption2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected.contains(index) ? .isSelected : [])
    }

    private func start() {
        exporting = true
        progress = 0
        Task {
            defer { exporting = false }
            do {
                let files = try await BookExporter.export(
                    book: book, indices: selected.sorted(), format: kind,
                    highResolution: highResolution, store: store
                ) { progress = $0 }
                shared = SharePayload(files: files)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct SharePayload: Identifiable {
    let id = UUID()
    let files: [URL]
}

private struct ShareFiles: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor
private enum BookExporter {
    static func export(book: PhotoBook, indices: [Int], format: ExportKind, highResolution: Bool,
                       store: BookStore, progress: (Double) -> Void) async throws -> [URL] {
        guard !indices.isEmpty else { throw BookError.render }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let blocked = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let name = String(book.displayTitle.components(separatedBy: blocked).joined(separator: "_").prefix(40))
        let base = directory.appending(path: name.hasPrefix(".") ? "照片书" + name : name)
        do {
            switch format {
            case .jpg:
                var files: [URL] = []
                let width: CGFloat = highResolution ? 1800 : 900
                for (offset, index) in indices.enumerated() {
                    try Task.checkCancellation()
                    let file = base.deletingLastPathComponent()
                        .appending(path: "\(base.lastPathComponent)-\(String(format: "%03d", index)).jpg")
                    try autoreleasepool {
                        let image = try snapshot(book: book, index: index, width: width, store: store)
                        guard let jpeg = image.jpegData(compressionQuality: 0.94) else { throw BookError.render }
                        try jpeg.write(to: file, options: .atomic)
                    }
                    files.append(file)
                    progress(Double(offset + 1) / Double(indices.count))
                    await Task.yield()
                }
                return files
            case .pdf:
                let url = base.appendingPathExtension("pdf")
                try await writePDF(book: book, indices: indices, output: url, store: store, progress: progress)
                return [url]
            case .mp4:
                let url = base.appendingPathExtension("mp4")
                try await video(book: book, indices: indices, output: url, store: store, progress: progress)
                return [url]
            }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private static func writePDF(book: PhotoBook, indices: [Int], output: URL,
                                 store: BookStore, progress: (Double) -> Void) async throws {
        // Embed compressed page artwork at 240 dpi, keeping the paper texture
        // and image layout consistent with the JPG output.
        var bounds = CGRect(x: 0, y: 0, width: 540, height: 720)
        guard let document = CGContext(output as CFURL, mediaBox: &bounds, nil) else {
            throw BookError.render
        }
        defer { document.closePDF() }

        for (offset, index) in indices.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let artwork = try snapshot(book: book, index: index, width: 1800, store: store)
                guard let jpeg = artwork.jpegData(compressionQuality: 0.86),
                      let source = CGDataProvider(data: jpeg as CFData),
                      let embeddedPage = CGImage(jpegDataProviderSource: source, decode: nil,
                                                 shouldInterpolate: true, intent: .defaultIntent) else {
                    throw BookError.render
                }
                document.beginPDFPage(nil)
                document.draw(embeddedPage, in: bounds)
                document.endPDFPage()
            }
            progress(Double(offset + 1) / Double(indices.count))
            await Task.yield()
        }
    }

    private static func artworkRenderer(book: PhotoBook, index: Int, width: CGFloat, maxPixels: Int,
                                        store: BookStore) -> ImageRenderer<some View> {
        let page = index == 0 ? nil : book.pages[index - 1]
        let photos = index == 0 ? [book.cover].compactMap { $0 } : page?.photos ?? []
        let limit = photos.count > 4 ? min(1450, maxPixels) : maxPixels
        var images: [UUID: UIImage] = [:]
        for photo in photos {
            images[photo.imageID] = PhotoFiles.image(url: store.imageURL(photo.imageID), maxPixels: limit)
        }
        let artwork = BookArtwork(book: book, page: page, number: index, images: images)
            .frame(width: width, height: width / BookArtwork.ratio)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: artwork)
        renderer.scale = 1
        renderer.isOpaque = true
        return renderer
    }

    private static func snapshot(book: PhotoBook, index: Int, width: CGFloat, store: BookStore) throws -> UIImage {
        guard let image = artworkRenderer(book: book, index: index, width: width,
                                          maxPixels: Int(width / BookArtwork.ratio), store: store).uiImage else {
            throw BookError.render
        }
        return image
    }

    private static func video(book: PhotoBook, indices: [Int], output: URL, store: BookStore,
                              progress: (Double) -> Void) async throws {
        let width = 900
        let height = 1200
        let fps: Int32 = 20
        let framesPerSpread = 27
        let turnFrames = 11
        let spreads = ReadingPages.spreads(for: indices)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        guard writer.canAdd(input) else { throw BookError.render }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? BookError.render }
        writer.startSession(atSourceTime: .zero)
        do {
            guard let pool = adaptor.pixelBufferPool else { throw BookError.render }
            func image(_ index: Int?) throws -> CGImage? {
                guard let index else { return nil }
                return try snapshot(book: book, index: index, width: 740, store: store).cgImage
            }
            func loadSpread(_ spread: ReadingPages) throws -> ReadingSpread {
                try ReadingSpread(left: image(spread.left), right: image(spread.right), closed: spread.closed)
            }

            var current = try loadSpread(spreads[0])
            var frameNumber: Int64 = 0
            for (offset, _) in spreads.enumerated() {
                try Task.checkCancellation()
                let next = offset + 1 < spreads.count ? try loadSpread(spreads[offset + 1]) : nil
                let surface = book.readingSurface ?? .limestone
                guard let still = pixelBuffer(pool: pool, width: width, height: height,
                                              from: current, surface: surface,
                                              deskColor: book.design?.deskColor) else { throw BookError.render }
                for frame in 0..<framesPerSpread {
                    while !input.isReadyForMoreMediaData {
                        guard writer.status == .writing else { throw writer.error ?? BookError.render }
                        try await Task.sleep(for: .milliseconds(12))
                    }
                    try Task.checkCancellation()
                    let time = CMTime(value: frameNumber, timescale: fps)
                    try autoreleasepool {
                        let buffer: CVPixelBuffer
                        if let next, frame >= framesPerSpread - turnFrames {
                            let step = CGFloat(frame - (framesPerSpread - turnFrames) + 1) / CGFloat(turnFrames + 1)
                            let eased = step * step * (3 - 2 * step)
                            guard let animated = pixelBuffer(pool: pool, width: width, height: height,
                                                            from: current, to: next, progress: eased, surface: surface,
                                                            deskColor: book.design?.deskColor)
                            else { throw BookError.render }
                            buffer = animated
                        } else {
                            buffer = still
                        }
                        guard adaptor.append(buffer, withPresentationTime: time) else {
                            throw writer.error ?? BookError.render
                        }
                    }
                    frameNumber += 1
                }
                if let next { current = next }
                progress(Double(offset + 1) / Double(spreads.count))
                await Task.yield()
            }
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? BookError.render }
        } catch {
            writer.cancelWriting()
            throw error
        }
    }

    private static func pixelBuffer(pool: CVPixelBufferPool, width: Int, height: Int,
                                    from: ReadingSpread, to: ReadingSpread? = nil, progress: CGFloat = 0,
                                    surface: ReadingSurface, deskColor: BookColor?) -> CVPixelBuffer? {
        var pointer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pointer) == kCVReturnSuccess,
              let buffer = pointer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        BookScene.draw(in: context, size: CGSize(width: width, height: height),
                       from: from, to: to, progress: progress, surface: surface, deskColor: deskColor)
        return buffer
    }
}
