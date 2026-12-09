import Foundation
import CoreGraphics

enum ReadingSurface: String, CaseIterable, Codable, Identifiable {
    case limestone, walnut, graphite

    var id: Self { self }
    var title: String {
        switch self {
        case .limestone: "灰砂"
        case .walnut: "暖木"
        case .graphite: "炭灰"
        }
    }
    var colors: (light: CGColor, dark: CGColor) {
        switch self {
        case .limestone: (rgb(0.88, 0.85, 0.80), rgb(0.66, 0.61, 0.54))
        case .walnut: (rgb(0.70, 0.54, 0.38), rgb(0.43, 0.29, 0.19))
        case .graphite: (rgb(0.39, 0.43, 0.43), rgb(0.20, 0.23, 0.24))
        }
    }
}

struct ReadingPages {
    let left: Int?
    let right: Int?
    var closed = false

    static func spreads(for indices: [Int]) -> [Self] {
        guard indices.first == 0 else { return pairs(indices) }
        let pages = Array(indices.dropFirst())
        let cover = Self(left: nil, right: 0, closed: true)
        guard let first = pages.first else { return [cover] }
        return [cover, Self(left: nil, right: first)] + pairs(Array(pages.dropFirst()))
    }

    private static func pairs(_ indices: [Int]) -> [Self] {
        stride(from: 0, to: indices.count, by: 2).map { index in
            Self(left: indices[index], right: index + 1 < indices.count ? indices[index + 1] : nil)
        }
    }
}

struct ReadingSpread {
    var left: CGImage?
    var right: CGImage?
    var closed = false
}

private func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: red, green: green, blue: blue, alpha: alpha)
}

enum BookMaterial {
    static let grain: CGImage? = {
        let width = 160
        var seed: UInt64 = 6047
        let samples = (0..<(width * width)).map { index -> UInt8 in
            seed = 2862933555777941757 &* seed &+ 3037000493
            let noise = Int((seed >> 32) & 0xFF)
            let fibers = (index.isMultiple(of: 4) ? 13 : 0) + (index / width % 3 == 0 ? 9 : 0)
            return UInt8(min(255, 62 + noise / 2 + fibers))
        }
        guard let provider = CGDataProvider(data: Data(samples) as CFData) else { return nil }
        return CGImage(width: width, height: width, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()

    static func texture(_ context: CGContext, rect: CGRect, strength: CGFloat, size: CGSize) {
        guard let grain else { return }
        context.saveGState()
        context.clip(to: rect)
        context.setAlpha(strength)
        context.setBlendMode(.softLight)
        context.interpolationQuality = .none
        context.draw(grain, in: CGRect(origin: rect.origin, size: size), byTiling: true)
        context.restoreGState()
    }
}

enum BookScene {
    private static let paper = rgb(0.956, 0.937, 0.890)
    private static let board = rgb(0.25, 0.28, 0.23)
    private static let clear = rgb(0, 0, 0, 0)

    static func pageFrame(in size: CGSize, closed: Bool = false) -> CGRect {
        let width = min(size.width * (closed ? 0.64 : 0.445), size.height * 0.60)
        let height = width / 0.75
        return CGRect(x: size.width / 2 - (closed ? width / 2 : 0),
                      y: (size.height - height) / 2 - height * 0.012,
                      width: width, height: height)
    }

    static func draw(in context: CGContext, size: CGSize, from source: ReadingSpread,
                     to target: ReadingSpread? = nil, progress: CGFloat = 0,
                     direction: Int = 1, surface: ReadingSurface, deskColor: BookColor? = nil,
                     bottomInset: CGFloat = 0) {
        guard size.width > 1, size.height > 1 else { return }
        let bounds = CGRect(origin: .zero, size: size)
        let colors = deskColor?.deskGradient ?? surface.colors
        gradient(context, from: CGPoint(x: size.width * 0.2, y: 0),
                 to: CGPoint(x: size.width * 0.82, y: size.height), colors: [colors.light, colors.dark])
        let scale = max(0.75, min(size.width / 440, 2.2))
        let grainSize = surface == .walnut && deskColor == nil
            ? CGSize(width: 84 * scale, height: 33 * scale) : CGSize(width: 81 * scale, height: 84 * scale)
        BookMaterial.texture(context, rect: bounds, strength: 0.35, size: grainSize)

        let p = min(max(progress, 0), 1)
        let viewport = CGSize(width: size.width, height: max(0, size.height - bottomInset))
        let start = pageFrame(in: viewport, closed: source.closed)
        let end = target.map { pageFrame(in: viewport, closed: $0.closed) } ?? start
        let right = CGRect(x: start.minX + (end.minX - start.minX) * p,
                           y: start.minY + (end.minY - start.minY) * p,
                           width: start.width + (end.width - start.width) * p,
                           height: start.height + (end.height - start.height) * p)
        let left = right.offsetBy(dx: -right.width, dy: 0)

        if p == 0 || target == nil {
            binding(context, left: left, right: right, closed: source.closed)
            if !source.closed { leaf(context, image: source.left, rect: left, rightHand: false) }
            leaf(context, image: source.right, rect: right, rightHand: true, cover: source.closed)
            return
        }
        guard let target else { return }
        if p == 1 {
            binding(context, left: left, right: right, closed: target.closed)
            if !target.closed { leaf(context, image: target.left, rect: left, rightHand: false) }
            leaf(context, image: target.right, rect: right, rightHand: true, cover: target.closed)
            return
        }

        // During a turn the stationary side keeps its current leaf. The next
        // leaf underneath is exposed as the moving recto curls off the stack.
        let opening = source.closed
        let closing = target.closed
        binding(context, left: left, right: right, closed: false,
                leftReveal: opening ? p : closing ? 1 - p : 1)
        if direction > 0 {
            if !opening { leaf(context, image: source.left, rect: left, rightHand: false) }
            leaf(context, image: target.right, rect: right, rightHand: true)
        } else {
            leaf(context, image: source.right, rect: right, rightHand: true)
            if !closing { leaf(context, image: target.left, rect: left, rightHand: false) }
        }
        turningShadow(context, right: right, amount: sin(.pi * p), direction: direction,
                      requiresMask: opening || closing)
        curl(context, right: right, progress: p, direction: direction,
             front: direction > 0 ? source.right : source.left,
             back: direction > 0 ? target.left : target.right)
    }

    private static func binding(_ context: CGContext, left: CGRect, right: CGRect,
                                closed: Bool, leftReveal: CGFloat = 1) {
        let edge = right.width * 0.024
        let depth = right.width * 0.042
        let extent = closed ? right : right.union(CGRect(x: left.maxX - left.width * leftReveal,
                                                         y: left.minY, width: left.width * leftReveal,
                                                         height: left.height))
        let cover = extent.insetBy(dx: -edge, dy: -edge * 0.65).offsetBy(dx: 0, dy: depth / 2)
        let border = CGPath(roundedRect: cover, cornerWidth: edge * 1.15, cornerHeight: edge * 1.15,
                            transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: edge * 1.3, height: -depth * 1.15),
                          blur: right.width * 0.105, color: rgb(0.08, 0.07, 0.04, 0.60))
        context.setFillColor(board)
        context.addPath(border)
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(border)
        context.clip()
        gradient(context, from: cover.origin, to: CGPoint(x: cover.maxX, y: cover.maxY),
                 colors: [rgb(0.38, 0.40, 0.33), board, rgb(0.16, 0.19, 0.15)])
        BookMaterial.texture(context, rect: cover, strength: 0.37, size: CGSize(width: 70, height: 47))
        context.restoreGState()

        let stack = extent.offsetBy(dx: 0, dy: depth * 0.76)
        context.setFillColor(rgb(0.71, 0.67, 0.58))
        context.fill(stack)
        context.setLineWidth(max(0.29, depth * 0.065))
        for sheet in 0..<5 {
            let fraction = CGFloat(sheet) / 5
            let y = stack.maxY - depth * fraction * 0.77
            context.setStrokeColor(sheet.isMultiple(of: 2) ? rgb(0.93, 0.89, 0.80) : rgb(0.61, 0.56, 0.47))
            context.move(to: CGPoint(x: stack.minX + edge * 0.1, y: y))
            context.addQuadCurve(to: CGPoint(x: stack.maxX - edge * 0.1, y: y + edge * 0.09),
                                 control: CGPoint(x: stack.midX, y: y + edge * 0.3))
            context.strokePath()
        }
    }

    private static func leaf(_ context: CGContext, image: CGImage?, rect: CGRect,
                             rightHand: Bool, cover: Bool = false) {
        context.saveGState()
        let path = CGPath(roundedRect: rect, cornerWidth: rect.width * 0.006,
                          cornerHeight: rect.width * 0.006, transform: nil)
        context.addPath(path)
        context.clip()
        artwork(context, image, rect)
        if image == nil {
            BookMaterial.texture(context, rect: rect, strength: 0.28, size: CGSize(width: 72, height: 68))
        }

        let inner = rightHand ? rect.minX : rect.maxX
        let step = rect.width * (cover ? 0.105 : 0.174) * (rightHand ? 1 : -1)
        gradient(context, from: CGPoint(x: inner, y: rect.minY), to: CGPoint(x: inner + step, y: rect.minY),
                 colors: [rgb(0.16, 0.11, 0.07, cover ? 0.40 : 0.34), rgb(0.19, 0.15, 0.12, 0.07), clear],
                 locations: [0, 0.35, 1])
        gradient(context, from: CGPoint(x: inner + step * 0.16, y: rect.minY),
                 to: CGPoint(x: inner + step * 0.58, y: rect.minY),
                 colors: [clear, rgb(1, 0.99, 0.96, 0.13), clear])
        context.setStrokeColor(rgb(1, 0.99, 0.94, 0.54))
        context.setLineWidth(max(0.4, rect.width * 0.004))
        context.move(to: rect.origin)
        context.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        context.strokePath()
        context.restoreGState()
    }

    private static func turningShadow(_ context: CGContext, right: CGRect, amount: CGFloat,
                                      direction: Int, requiresMask: Bool) {
        let spine = right.minX
        let radius = right.width * (0.10 + 0.65 * amount)
        let shadow = CGRect(x: direction > 0 ? spine : spine - radius, y: right.minY,
                            width: radius, height: right.height)
        context.saveGState()
        context.clip(to: shadow)
        let alpha = amount * (requiresMask ? 0.20 : 0.34)
        gradient(context, from: CGPoint(x: spine, y: right.midY),
                 to: CGPoint(x: spine + CGFloat(direction) * radius, y: right.midY),
                 colors: [rgb(0.13, 0.10, 0.07, alpha), clear])
        context.restoreGState()
    }

    private struct Edge {
        var x: CGFloat
        var top: CGFloat
        var bottom: CGFloat
    }

    private static func curl(_ context: CGContext, right: CGRect, progress: CGFloat, direction: Int,
                             front: CGImage?, back: CGImage?) {
        let strips = 36
        let backing = CGFloat(direction)
        let force = sin(.pi * progress)
        let angle = progress * .pi
        let flex = force * 1.28
        let step = right.width / CGFloat(strips)
        var previous = Edge(x: right.minX, top: right.minY, bottom: right.maxY)

        for strip in 0..<strips {
            let fraction = CGFloat(strip + 1) / CGFloat(strips)
            let bend = angle + flex * (fraction - 0.54)
            let projected = cos(bend)
            let rise = sin(bend) * force * fraction
            let edge = Edge(x: previous.x + step * projected * backing,
                            top: right.minY - rise * right.height * 0.065,
                            bottom: right.maxY + rise * right.height * 0.024)
            defer { previous = edge }
            let dx = edge.x - previous.x
            guard abs(dx) >= 0.07 else { continue }
            paintStrip(context, front: front, back: back, right: right, previous: previous, edge: edge,
                       fraction: fraction, stripWidth: step, bend: bend, force: force,
                       direction: direction, isFront: projected >= 0)
        }
    }

    private static func paintStrip(_ context: CGContext, front: CGImage?, back: CGImage?, right: CGRect,
                                   previous: Edge, edge: Edge, fraction: CGFloat, stripWidth: CGFloat,
                                   bend: CGFloat, force: CGFloat, direction: Int, isFront: Bool) {
        let dx = edge.x - previous.x
        let xScale = dx / stripWidth
        let seam = min(0.9, abs(dx))
        let sign: CGFloat = dx < 0 ? -1 : 1
        let path = CGMutablePath()
        path.move(to: CGPoint(x: previous.x - seam * sign, y: previous.top))
        path.addLine(to: CGPoint(x: edge.x + seam * sign, y: edge.top))
        path.addLine(to: CGPoint(x: edge.x + seam * sign, y: edge.bottom))
        path.addLine(to: CGPoint(x: previous.x - seam * sign, y: previous.bottom))
        path.closeSubpath()

        context.saveGState()
        context.setShouldAntialias(false)
        context.addPath(path)
        context.clip()
        // Warp the artwork and its reverse independently. The image follows
        // the sheet around the binding while both sides keep readable text.
        context.saveGState()
        let mirrored = (direction < 0) == isFront
        let offset = (fraction - stripWidth / right.width) * right.width
        let origin = mirrored ? right.width - offset : offset
        let shear = (edge.top - previous.top) / stripWidth
        let verticalScale = ((edge.bottom - edge.top) + (previous.bottom - previous.top)) / (2 * right.height)
        context.translateBy(x: previous.x, y: previous.top)
        context.concatenate(CGAffineTransform(a: mirrored ? -xScale : xScale,
                                              b: mirrored ? -shear : shear,
                                              c: 0, d: verticalScale, tx: 0, ty: 0))
        artwork(context, isFront ? front : back,
                CGRect(x: -origin, y: 0, width: right.width, height: right.height))
        context.restoreGState()

        let shadow = max(0, sin(bend)) * force * (isFront ? 0.22 : 0.34)
        context.setFillColor(rgb(0.20, 0.15, 0.10, shadow))
        context.fill(path.boundingBox)
        let reflection = force * pow(max(0, cos((bend - 0.9) * 1.5)), 5) * 0.22
        context.setFillColor(rgb(1, 0.99, 0.93, reflection))
        context.fill(path.boundingBox)
        context.restoreGState()
    }

    private static func artwork(_ context: CGContext, _ image: CGImage?, _ rect: CGRect) {
        context.setFillColor(paper)
        context.fill(rect)
        guard let image else { return }
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private static func gradient(_ context: CGContext, from: CGPoint, to: CGPoint,
                                 colors: [CGColor], locations: [CGFloat]? = nil) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray, locations: locations) else { return }
        context.drawLinearGradient(gradient, start: from, end: to,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}
