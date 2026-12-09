import SwiftUI
import UIKit

extension PhotoBook {
    var coverPaper: Color { design?.coverColor?.color ?? template?.coverColor ?? style.paper }
    var coverInk: Color { design?.coverColor?.contrastInk ?? template?.coverInk ?? style.ink }

    func paper(for page: BookPage) -> Color {
        page.design?.paperColor?.color ?? page.paper?.paper ?? design?.paperColor?.color ?? style.paper
    }

    func ink(for page: BookPage) -> Color {
        if let ink = design?.inkColor { return ink.color }
        if let paper = page.design?.paperColor ?? (page.paper == nil ? design?.paperColor : nil) {
            return paper.contrastInk
        }
        return (page.paper ?? style).ink
    }
}

struct BookArtwork: View {
    static let ratio: CGFloat = 0.75

    let book: PhotoBook
    let page: BookPage?
    let number: Int
    let images: [UUID: UIImage]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let style = page?.paper ?? book.style
            let margin = size.width * 0.074

            ZStack(alignment: .topLeading) {
                if let page { book.paper(for: page) }
                else { book.coverPaper }
                if let grain = BookMaterial.grain {
                    Image(decorative: grain, scale: 1)
                        .resizable(resizingMode: .tile)
                        .blendMode(.softLight)
                        .opacity(page == nil ? 0.37 : 0.25)
                        .allowsHitTesting(false)
                }
                if let page {
                    content(page, size: size, margin: margin, style: style)
                } else {
                    cover(size: size, margin: margin, style: style)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
        }
        .aspectRatio(Self.ratio, contentMode: .fit)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func cover(size: CGSize, margin: CGFloat, style: BookStyle) -> some View {
        let template = book.template ?? .gallery
        let ink = book.coverInk
        switch template {
        case .gallery:
            VStack(alignment: .leading, spacing: size.width * 0.028) {
                Rectangle().fill(ink).frame(height: max(0.4, size.width * 0.006))
                coverTitle(size, style: style, ink: ink)
                coverPhoto(CGSize(width: size.width - 2 * margin, height: size.height * 0.55),
                           style: style, tint: ink)
                    .placed(book.cover?.appearance.placement ?? ArtworkPlacement(), on: size)
            }
            .padding(margin)
        case .street:
            ZStack(alignment: .bottomLeading) {
                coverPhoto(CGSize(width: size.width, height: size.height * 0.83), style: style, tint: ink)
                    .placed(book.cover?.appearance.placement ?? ArtworkPlacement(), on: size)
                    .frame(height: size.height, alignment: .top)
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.clear, book.coverPaper.opacity(0.92), book.coverPaper],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: size.height * 0.42)
                    }
                coverTitle(size, style: style, ink: ink)
                    .padding(margin)
            }
        case .field:
            VStack(spacing: size.height * 0.075) {
                let imageWidth = size.width * 0.52
                coverPhoto(CGSize(width: imageWidth, height: imageWidth * 0.97), style: style, tint: ink)
                    .padding(size.width * 0.015)
                    .background(ink)
                    .shadow(color: .black.opacity(0.32), radius: size.width * 0.018, y: size.width * 0.016)
                    .placed(book.cover?.appearance.placement ?? ArtworkPlacement(), on: size)
                coverTitle(size, style: style, ink: ink)
                    .padding(.horizontal, margin)
            }
            .frame(width: size.width, height: size.height)
        case .postcard:
            VStack(alignment: .leading, spacing: size.height * 0.055) {
                let photograph = CGSize(width: size.width - 2 * margin, height: size.height * 0.52)
                coverPhoto(photograph, style: style, tint: ink)
                    .padding(size.width * 0.014)
                    .background(Color(red: 0.97, green: 0.93, blue: 0.83))
                    .rotationEffect(.degrees(-3))
                    .shadow(color: .black.opacity(0.26), radius: size.width * 0.02, y: size.width * 0.016)
                    .placed(book.cover?.appearance.placement ?? ArtworkPlacement(), on: size)
                coverTitle(size, style: style, ink: ink)
            }
            .padding(margin)
        case .contact:
            VStack(alignment: .leading, spacing: size.height * 0.042) {
                coverTitle(size, style: style, ink: ink)
                let width = size.width - 2 * margin
                coverPhoto(CGSize(width: width, height: size.height * 0.48), style: style, tint: ink)
                    .overlay(alignment: .top) { contactEdge(width: width, ink: ink) }
                    .overlay(alignment: .bottom) { contactEdge(width: width, ink: ink) }
                    .placed(book.cover?.appearance.placement ?? ArtworkPlacement(), on: size)
            }
            .padding(margin)
        }
    }

    private func coverTitle(_ size: CGSize, style: BookStyle, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: size.width * 0.015) {
            artworkText(book.displayTitle, appearance: book.appearance.title, size: size,
                        pointSize: size.width * 0.105, weight: .semibold, style: style, ink: ink, lines: 2)
            if !book.subtitle.isEmpty {
                artworkText(book.subtitle, appearance: book.appearance.subtitle, size: size,
                            pointSize: size.width * 0.038, weight: .regular, style: style, ink: ink, lines: 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func artworkText(_ text: String, appearance: ArtworkTextStyle, size: CGSize,
                             pointSize: CGFloat, weight: Font.Weight, style: BookStyle,
                             ink: Color, lines: Int) -> some View {
        Text(text)
            .font(.system(size: pointSize, weight: appearance.bold ? .bold : weight, design: style.font))
            .lineLimit(lines)
            .minimumScaleFactor(0.48)
            .multilineTextAlignment(appearance.alignment.textAlignment)
            .foregroundStyle(appearance.color?.color ?? ink)
            .frame(maxWidth: .infinity, alignment: appearance.alignment.frameAlignment)
            .placed(appearance.placement, on: size)
    }

    @ViewBuilder
    private func coverPhoto(_ size: CGSize, style: BookStyle, tint: Color) -> some View {
        if let photo = book.cover {
            photoTile(photo, size: size, style: style)
        } else {
            ZStack {
                tint.opacity(0.13)
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: size.width * 0.19, weight: .ultraLight))
                    .foregroundStyle(tint.opacity(0.78))
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private func contactEdge(width: CGFloat, ink: Color) -> some View {
        HStack(spacing: width * 0.044) {
            ForEach(0..<10) { _ in
                RoundedRectangle(cornerRadius: width * 0.004)
                    .fill(Color.white.opacity(0.70))
                    .frame(width: width * 0.041, height: width * 0.016)
            }
        }
        .padding(width * 0.014)
        .frame(width: width)
        .background(ink)
    }

    private func content(_ page: BookPage, size: CGSize, margin: CGFloat, style: BookStyle) -> some View {
        let area = CGRect(x: margin, y: margin, width: size.width - 2 * margin,
                          height: size.height - 2 * margin - size.height * 0.17)
        let frames = page.layout.frames(count: page.photos.count, area: area, gap: size.width * 0.019)
        let ink = book.ink(for: page)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(zip(page.photos, frames)), id: \.0.id) { photo, frame in
                photoTile(photo, size: frame.size, style: style)
                    .placed(photo.appearance.placement, on: size)
                    .position(x: frame.midX, y: frame.midY)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    artworkText(page.caption, appearance: page.appearance.caption, size: size,
                                pointSize: size.width * 0.045, weight: .regular, style: style, ink: ink, lines: 3)
                    Spacer(minLength: size.width * 0.04)
                    Text(String(format: "%02d", number))
                        .font(.system(size: size.width * 0.033, weight: .medium, design: .monospaced))
                }
                .frame(height: size.height * 0.14, alignment: .topLeading)
                Rectangle().fill(ink.opacity(0.35)).frame(height: max(0.3, size.width * 0.003))
            }
            .foregroundStyle(ink)
            .frame(width: area.width)
            .offset(x: margin, y: area.maxY + size.height * 0.024)
        }
        .frame(width: size.width, height: size.height)
    }

    private func photoTile(_ photo: BookPhoto, size: CGSize, style: BookStyle) -> some View {
        ZStack {
            style.ink.opacity(photo.cutout == nil ? 0.10 : 0)
            if let image = images[photo.imageID] {
                let swivel = abs(photo.rotation * .pi / 180)
                let rotatedWidth = size.width * abs(cos(swivel)) + size.height * abs(sin(swivel))
                let rotatedHeight = size.width * abs(sin(swivel)) + size.height * abs(cos(swivel))
                let fit = photo.cutout == nil
                    ? max(rotatedWidth / image.size.width, rotatedHeight / image.size.height)
                    : min(size.width / image.size.width, size.height / image.size.height)
                let width = image.size.width * fit * photo.zoom
                let height = image.size.height * fit * photo.zoom
                let panX = photo.cutout == nil ? max(0, (width - rotatedWidth) / 2) : size.width / 3
                let panY = photo.cutout == nil ? max(0, (height - rotatedHeight) / 2) : size.height / 3
                let position = CGSize(width: photo.horizontal * panX, height: photo.vertical * panY)

                Image(uiImage: image)
                    .resizable()
                    .frame(width: width, height: height)
                    .offset(position)
                    .frame(width: size.width, height: size.height)
                    .rotationEffect(.degrees(photo.rotation))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: photo.appearance.finish == .rounded ? min(size.width, size.height) * 0.08 : 0))
        .overlay {
            if photo.appearance.finish == .whiteBorder {
                Rectangle().strokeBorder(.white, lineWidth: min(size.width, size.height) * 0.035)
            }
        }
        .opacity(photo.appearance.opacity)
    }
}

extension BookStore {
    func artwork(_ book: PhotoBook, index: Int, pageNumber: Int? = nil) -> BookArtwork {
        let page = index == 0 ? nil : book.pages[index - 1]
        let photos = index == 0 ? [book.cover].compactMap { $0 } : page?.photos ?? []
        var images: [UUID: UIImage] = [:]
        for photo in photos { images[photo.imageID] = thumbnail(photo.imageID) }
        return BookArtwork(book: book, page: page, number: pageNumber ?? index, images: images)
    }
}
