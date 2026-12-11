import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct VerificationFixture {
    let artwork: [String: CGImage]

    init() {
        var images = ["cover": Self.make { context, w, h in
            Self.text("INDEX OF LIGHT", width: 39, x: 0.108 * w, y: 0.77 * h, in: context, white: true)
            Self.text("FIELD NOTES  /  VOLUME ONE", width: 19, x: 0.11 * w, y: 0.734 * h, in: context, white: true)
            Self.text("P H O T O G R A P H I C   S T U D I E S", width: 12, x: 0.11 * w, y: 0.095 * h, in: context, white: true)
            context.setFillColor(CGColor(srgbRed: 0.84, green: 0.79, blue: 0.68, alpha: 1))
            context.fill(CGRect(x: 0.11 * w, y: 0.706 * h, width: 0.13 * w, height: 1.1))
        }]
        for index in 1...6 {
            images["page-\(index)"] = Self.make { context, w, h in
                Self.text("FIELD NOTES  /  01", width: 16, x: w * 0.105, y: h * 0.916, in: context)
                Self.text(String(format: "%02d  —  THE DISTANCE BETWEEN", index), width: 17,
                          x: w * 0.105, y: h * 0.123, in: context)
                let area = CGRect(x: w * 0.105, y: h * 0.16, width: w * 0.79, height: h * 0.69)
                Self.landscape(index, area: area, in: context)
            }
        }
        artwork = images
    }

    func book(_ binding: BookBinding) -> BookModel {
        BookModel(binding: binding, coverArtworkID: "cover", pages: (1...6).map { .init(artworkID: "page-\($0)") })
    }

    func inspectionBook(_ binding: BookBinding) -> BookModel {
        let leaves: Int = switch binding {
        case .cloth: 48
        case .layflat: 16
        case .booklet: 8
        }
        var sample = book(binding)
        sample.pages = (0..<(leaves * 2)).map { .init(artworkID: "page-\($0 % 6 + 1)") }
        return sample
    }

    static func write(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    func legacy(_ book: BookModel, source: Int, target: Int, phase: Float, width: Int, height: Int) -> CGImage {
        var opaque: [String: CGImage] = [:]
        func resolve(_ id: String) -> CGImage? {
            if let cached = opaque[id] { return cached }
            guard let image = artwork[id] else { return nil }
            // The Core Graphics renderer takes fully prepared faces, including the substrate color.
            let fill = id == book.coverArtworkID ? book.coverColor.cgColor : book.paperColor.cgColor
            let result = Self.make(width: image.width, height: image.height) { context, w, h in
                context.setFillColor(fill)
                context.fill(CGRect(x: 0, y: 0, width: w, height: h))
                context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            opaque[id] = result
            return result
        }
        return Self.make(width: width, height: height) { context, w, h in
            context.translateBy(x: 0, y: h)
            context.scaleBy(x: 1, y: -1)
            let start = book.spread(at: source, artwork: resolve)!
            let end = book.spread(at: target, artwork: resolve)!
            BookScene.draw(in: context, size: CGSize(width: w, height: h), from: start, to: end,
                           progress: CGFloat(phase), direction: source <= target ? .forward : .backward, style: book.sceneStyle)
        }
    }

    private static func make(width: Int = 900, height: Int = 1200,
                             draw: (CGContext, CGFloat, CGFloat) -> Void) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(context, CGFloat(width), CGFloat(height))
        return context.makeImage()!
    }

    private static func text(_ value: String, width: CGFloat, x: CGFloat, y: CGFloat, in context: CGContext,
                             white: Bool = false) {
        let tone: CGFloat = white ? 0.86 : 0.17
        let color = CGColor(srgbRed: tone, green: tone * 0.98, blue: tone * 0.91, alpha: 1)
        let attributed = NSAttributedString(string: value, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Medium" as CFString, width, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ])
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
    }

    private static func landscape(_ index: Int, area: CGRect, in context: CGContext) {
        // The deterministic fixture includes asymmetry, warm/cool tones and fine detail for UV/color checks.
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: area)
        let hue = CGFloat(index) * 0.021
        let palette = [CGColor(srgbRed: 0.80 + hue, green: 0.66, blue: 0.47, alpha: 1),
                       CGColor(srgbRed: 0.33, green: 0.45 + hue, blue: 0.53, alpha: 1)]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: palette as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: area.midX, y: area.minY),
                                   end: CGPoint(x: area.midX, y: area.maxY), options: [])
        let sun = CGFloat(index % 3) * 0.13 + 0.49
        context.setFillColor(CGColor(srgbRed: 0.95, green: 0.83, blue: 0.63, alpha: 0.8))
        context.fillEllipse(in: CGRect(x: area.minX + area.width * sun, y: area.minY + area.height * 0.69,
                                       width: area.width * 0.11, height: area.width * 0.11))
        for layer in 0..<12 {
            let l = CGFloat(layer)
            let height = area.height * (0.54 - l * 0.035)
            let shade = max(0.11, 0.64 - l * 0.043)
            context.setFillColor(CGColor(srgbRed: shade * (0.87 + hue), green: shade * 0.94, blue: shade, alpha: 1))
            context.beginPath()
            context.move(to: CGPoint(x: area.minX, y: area.minY))
            for step in 0...240 {
                let u = CGFloat(step) / 240
                let ridge = sin(u * 8 + l * 0.52 + hue * 6) * 0.18
                    + sin(u * 25 - l * 0.97) * 0.037 + cos(u * 84 + l) * 0.009 + sin(u * 200 + 2 * l) * 0.005
                context.addLine(to: CGPoint(x: area.minX + u * area.width, y: area.minY + height * (1 + ridge)))
            }
            context.addLine(to: CGPoint(x: area.maxX, y: area.minY))
            context.closePath()
            context.fillPath()
        }
    }
}
