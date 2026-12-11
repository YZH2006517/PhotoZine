import CoreGraphics
import Foundation

public enum ReadingSurface: String, CaseIterable, Codable, Identifiable {
    case limestone, walnut, graphite

    public var id: Self { self }

    public var title: String {
        switch self {
        case .limestone: "灰砂"
        case .walnut: "暖木"
        case .graphite: "炭灰"
        }
    }

    public var colors: (light: CGColor, dark: CGColor) {
        switch self {
        case .limestone: (rgb(0.91, 0.89, 0.85), rgb(0.72, 0.69, 0.63))
        case .walnut: (rgb(0.64, 0.47, 0.34), rgb(0.30, 0.21, 0.16))
        case .graphite: (rgb(0.37, 0.39, 0.41), rgb(0.19, 0.20, 0.22))
        }
    }
}

private let sceneColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

private func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
}

private func mixed(_ color: CGColor, _ neutral: CGFloat, _ amount: CGFloat) -> CGColor {
    guard let converted = color.converted(to: sceneColorSpace, intent: .defaultIntent, options: nil),
          let c = converted.components, c.count >= 3 else { return rgb(neutral, neutral, neutral) }
    return rgb(c[0] * (1 - amount) + neutral * amount,
               c[1] * (1 - amount) + neutral * amount,
               c[2] * (1 - amount) + neutral * amount)
}

enum BookMaterial {
    static let grain: CGImage? = makeTexture(isWoven: false)
    static let weave: CGImage? = makeTexture(isWoven: true)

    private static func makeTexture(isWoven: Bool) -> CGImage? {
        let side = 160
        var seed: UInt32 = isWoven ? 149 : 2707
        var pixels = [UInt8]()
        pixels.reserveCapacity(side * side)
        for y in 0..<side {
            for x in 0..<side {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Int((seed >> 24) & 31) - 15
                var fiber = 0
                if isWoven {
                    let crossing = (x / 4 + y / 4).isMultiple(of: 2)
                    let thread = crossing ? x % 4 : y % 4
                    fiber = thread == 0 ? -33 : (thread == 2 ? 33 : 4)
                }
                pixels.append(UInt8(clamping: 128 + noise + fiber))
            }
        }
        guard let data = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: data, decode: nil, shouldInterpolate: true,
                       intent: .defaultIntent)
    }

    static func texture(_ context: CGContext, rect: CGRect, strength: CGFloat,
                        tile: CGSize, woven: Bool = false) {
        guard let image = woven ? weave : grain else { return }
        context.saveGState()
        context.clip(to: rect)
        context.setBlendMode(.softLight)
        context.setAlpha(strength)
        context.draw(image, in: CGRect(origin: rect.origin, size: tile), byTiling: true)
        context.restoreGState()
    }
}

public enum BookScene {
    private static let clear = rgb(0, 0, 0, 0)
    private static let shade = rgb(0.15, 0.13, 0.11, 0.36)

    public enum DrawingTarget {
        case bitmap, canvas

        func shadowOffset(right: CGFloat, down: CGFloat) -> CGSize {
            // Quartz uses the original coordinate system for shadow offsets. A
            // flipped bitmap and the SwiftUI context have different originals.
            CGSize(width: right, height: self == .canvas ? down : -down)
        }
    }

    public enum TurnDirection: Int {
        case forward = 1
        case backward = -1
    }

    public static func pageFrame(in size: CGSize, closed: Bool = false) -> CGRect {
        let width = max(0, min(size.width * (closed ? 0.66 : 0.446), size.height * 0.55))
        return CGRect(x: (size.width - (closed ? width : 0)) / 2,
                      y: (size.height - width / BookPageFormat.ratio) / 2 - width * 0.024,
                      width: width, height: width / BookPageFormat.ratio)
    }

    /// Renders into a top-left-origin context. Flipped Core Graphics bitmaps use `.bitmap`.
    public static func draw(in context: CGContext, size: CGSize, from source: ReadingSpread,
                            to target: ReadingSpread? = nil, progress: CGFloat = 0,
                            direction: TurnDirection = .forward, grab: CGFloat = 0.73,
                            style: BookSceneStyle, bottomInset: CGFloat = 0, drawingTarget: DrawingTarget = .bitmap) {
        guard size.width.isFinite, size.height.isFinite, size.width > 1,
              bottomInset.isFinite, bottomInset >= 0, size.height > bottomInset + 1 else { return }
        let direction = direction.rawValue
        let bounds = CGRect(origin: .zero, size: size)
        let desk = style.desk ?? style.surface.colors
        gradient(context, CGPoint(x: size.width * 0.16, y: 0),
                 CGPoint(x: size.width, y: size.height), [desk.light, desk.dark])
        BookMaterial.texture(context, rect: bounds, strength: 0.20,
                             tile: CGSize(width: size.width * 0.36, height: size.width * 0.35))

        let p = progress.isFinite ? min(1, max(0, progress)) : 0
        let viewport = CGSize(width: size.width, height: size.height - bottomInset)
        if p <= 0 || target == nil {
            resting(context, spread: source, viewport: viewport, style: style, target: drawingTarget)
            return
        }
        guard let target else { return }
        if p >= 1 {
            resting(context, spread: target, viewport: viewport, style: style, target: drawingTarget)
            return
        }

        let movesCover = source.closed || target.closed
        let motion = p * p * (3 - 2 * p)
        let right = interpolate(pageFrame(in: viewport, closed: source.closed),
                                pageFrame(in: viewport, closed: target.closed), motion)
        let left = right.offsetBy(dx: -right.width, dy: 0)
        let rigid = movesCover && style.binding != .booklet
        let strips = PageCurl.strips(in: right, progress: p, direction: direction,
                                     grab: grab.isFinite ? grab : 0.73, flex: style.binding.flex, rigid: rigid)
        let coverOutline = movesCover ? PageCurl.coverOutline(strips) : nil
        // The board underneath stays on the right while the cover's shadow follows its sweep.
        let shadowLeft = coverOutline.map { max(left.minX, min(right.minX, $0.boundingBoxOfPath.minX)) }
        let openness = source.closed ? p : 1 - p
        let contact = min(1, max(0, (openness - 0.88) / 0.12))
        // The stationary faces belong to different spreads while one leaf is raised.
        let leftSpread = direction > 0 ? source : target
        let rightSpread = direction > 0 ? target : source
        let leftExists = !movesCover
        stacks(context, left: left, right: right, showsLeft: leftExists,
               leftSheets: leftSpread.pages.leftSheets, rightSheets: rightSpread.pages.rightSheets,
               style: style, target: drawingTarget, shadowLeft: shadowLeft,
               coverContact: contact * contact * (3 - 2 * contact))
        if leftExists {
            leaf(context, image: leftSpread.left, rect: left, rightHand: false, style: style,
                 endpaper: leftSpread.pages.left == nil)
        }
        leaf(context, image: rightSpread.right, rect: right, rightHand: true, style: style,
             endpaper: rightSpread.pages.right == nil)

        let lift = sin(.pi * p)
        castShadow(context, strips: strips, coverOutline: coverOutline, extent: left.union(right),
                   width: right.width, amount: lift, target: drawingTarget)
        let front = direction > 0 ? source.right : source.left
        let back = direction > 0 ? target.left : target.right
        let frontIndex = direction > 0 ? source.pages.right : source.pages.left
        let backIndex = direction > 0 ? target.pages.left : target.pages.right
        PageCurl.draw(context, strips: strips, in: right, direction: direction, front: front,
                      back: back, frontColor: faceColor(style, cover: source.closed, endpaper: frontIndex == nil),
                      backColor: faceColor(style, cover: target.closed, endpaper: backIndex == nil),
                      coverBinding: movesCover ? style.binding : nil)
        if let coverOutline {
            let board = right.width * style.binding.boardThickness / BookPageFormat.millimeters.width
            PageCurl.drawCoverEdge(context, outline: coverOutline, color: mixed(style.cover, 0.09, 0.22),
                                   width: max(0.65, board * (0.85 + 0.23 * lift)))
        }

        if style.binding == .booklet && !movesCover {
            staples(context, right: right)
        }
    }

    private static func resting(_ context: CGContext, spread: ReadingSpread, viewport: CGSize,
                                style: BookSceneStyle, target: DrawingTarget) {
        let right = pageFrame(in: viewport, closed: spread.closed)
        let left = right.offsetBy(dx: -right.width, dy: 0)
        stacks(context, left: left, right: right, showsLeft: !spread.closed,
               leftSheets: spread.pages.leftSheets, rightSheets: spread.pages.rightSheets, style: style, target: target)
        if !spread.closed {
            leaf(context, image: spread.left, rect: left, rightHand: false, style: style,
                 endpaper: spread.pages.left == nil)
        }
        leaf(context, image: spread.right, rect: right, rightHand: true, style: style,
             cover: spread.closed, endpaper: spread.pages.right == nil)
        if style.binding == .booklet && !spread.closed { staples(context, right: right) }
    }

    private static func stacks(_ context: CGContext, left: CGRect, right: CGRect, showsLeft: Bool,
                               leftSheets: Int, rightSheets: Int, style: BookSceneStyle, target: DrawingTarget,
                               shadowLeft: CGFloat? = nil, coverContact: CGFloat = 0) {
        let scale = right.width / 180
        let overhang = scale * (style.binding == .booklet ? 0.9 : 2.1)
        let board = max(scale * style.binding.boardThickness, 0.5)
        let depth = max(0.7, right.width * 0.006)
        let leftDepth = min(right.width * 0.07, scale * style.binding.paperThickness * CGFloat(leftSheets)) + depth
        let rightDepth = min(right.width * 0.07, scale * style.binding.paperThickness * CGFloat(rightSheets)) + depth
        let leftEdge = showsLeft ? left.minX : right.minX
        let outline = boardOutline(leftEdge, depth: max(showsLeft ? leftDepth : 0, rightDepth))
        let caster = shadowLeft.map { boardOutline($0, depth: rightDepth) } ?? outline
        let blur = right.width * 0.088
        let padding = blur * 3 + board * 4
        let boardColor = mixed(style.cover, 0.09, 0.22)
        context.saveGState()
        // Let the shadow widen under the moving cover without painting a second solid board.
        context.addRect(caster.boundingBoxOfPath.insetBy(dx: -padding, dy: -padding))
        context.addPath(caster)
        context.clip(using: .evenOdd)
        context.setFillColor(boardColor)
        context.setShadow(offset: target.shadowOffset(right: board * 3.0, down: board * 3.6),
                          blur: blur, color: rgb(0.10, 0.09, 0.08, 0.43))
        context.addPath(caster)
        context.fillPath()
        context.setShadow(offset: target.shadowOffset(right: 0.3, down: board),
                          blur: max(1.2, board * 1.15), color: rgb(0.12, 0.10, 0.08, 0.38))
        context.addPath(caster)
        context.fillPath()
        context.restoreGState()
        if let shadowLeft, shadowLeft < right.minX, coverContact > 0 {
            let bounds = caster.boundingBoxOfPath
            context.saveGState()
            context.clip(to: CGRect(x: bounds.minX, y: bounds.minY, width: right.minX - bounds.minX,
                                    height: bounds.height))
            context.setFillColor(boardColor)
            context.setAlpha(coverContact)
            context.addPath(caster)
            context.fillPath()
            context.restoreGState()
        }
        context.setFillColor(boardColor)
        context.addPath(outline)
        context.fillPath()
        context.setStrokeColor(rgb(1, 0.98, 0.95, 0.24))
        context.setLineWidth(max(0.35, board * 0.17))
        context.addPath(outline)
        context.strokePath()
        if showsLeft { textBlock(context, face: left, depth: leftDepth, sheets: leftSheets, style: style) }
        textBlock(context, face: right, depth: rightDepth, sheets: rightSheets, style: style)

        func boardOutline(_ x: CGFloat, depth: CGFloat) -> CGPath {
            var base = CGRect(x: x, y: right.minY, width: right.maxX - x, height: right.height)
            base = base.insetBy(dx: -overhang, dy: -overhang)
            base.size.height += depth + board
            return CGPath(roundedRect: base, cornerWidth: overhang, cornerHeight: overhang, transform: nil)
        }
    }

    private static func textBlock(_ context: CGContext, face: CGRect, depth: CGFloat,
                                  sheets: Int, style: BookSceneStyle) {
        let foreEdge = CGRect(x: face.minX, y: face.maxY - 0.25, width: face.width, height: depth + 0.25)
        context.saveGState()
        context.clip(to: foreEdge)
        gradient(context, CGPoint(x: 0, y: foreEdge.minY), CGPoint(x: 0, y: foreEdge.maxY),
                 [mixed(style.paper, 0.96, 0.45), mixed(style.paper, 0.38, 0.32)])
        let lines = min(max(0, sheets), Int(depth * 1.4))
        if lines > 0 {
            for i in 0..<lines {
                let y = foreEdge.minY + depth * (CGFloat(i) + 0.7) / CGFloat(lines)
                context.setStrokeColor(rgb(0.30, 0.25, 0.20, i.isMultiple(of: 3) ? 0.24 : 0.12))
                context.setLineWidth(0.38)
                context.move(to: CGPoint(x: face.minX, y: y))
                context.addQuadCurve(to: CGPoint(x: face.maxX, y: y + 0.30),
                                     control: CGPoint(x: face.midX, y: y + 0.75))
                context.strokePath()
            }
        }
        context.restoreGState()
    }

    private static func leaf(_ context: CGContext, image: CGImage?, rect: CGRect, rightHand: Bool,
                             style: BookSceneStyle, cover: Bool = false, endpaper: Bool = false) {
        let radius = rect.width * (cover ? 0.011 : 0.004)
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.saveGState()
        context.addPath(path)
        context.clip()
        let paper = faceColor(style, cover: cover, endpaper: endpaper)
        artwork(context, image, rect, paper: paper)
        if image == nil {
            BookMaterial.texture(context, rect: rect, strength: 0.29,
                                 tile: CGSize(width: rect.width * 0.62, height: rect.width * 0.62))
        }
        gutter(context, rect: rect, rightHand: rightHand, binding: style.binding, cover: cover)
        context.setStrokeColor(rgb(1, 0.99, 0.94, cover ? 0.36 : 0.62))
        context.setLineWidth(max(0.45, rect.width * 0.004))
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }

    static func gutter(_ context: CGContext, rect: CGRect, rightHand: Bool, binding: BookBinding, cover: Bool) {
        let inner = rightHand ? rect.minX : rect.maxX
        let band = rect.width * (cover ? 0.086 : binding == .layflat ? 0.064 : 0.16)
        let side: CGFloat = rightHand ? 1 : -1
        let opacity = cover ? 0.37 : binding.gutterStrength
        gradient(context, CGPoint(x: inner, y: rect.midY), CGPoint(x: inner + band * side, y: rect.midY),
                 [rgb(0.13, 0.11, 0.10, opacity), rgb(0.16, 0.14, 0.12, opacity * 0.30), clear],
                 locations: [0, 0.32, 1])
        if cover {
            let hinge = inner + 0.37 * band
            gradient(context, CGPoint(x: hinge - band * 0.24, y: rect.midY),
                     CGPoint(x: hinge + band * 0.24, y: rect.midY),
                     [clear, rgb(0.08, 0.07, 0.07, 0.19), rgb(1, 0.98, 0.94, 0.18), clear],
                     locations: [0, 0.42, 0.58, 1], extends: false)
        }
    }

    private static func faceColor(_ style: BookSceneStyle, cover: Bool, endpaper: Bool) -> CGColor {
        if cover { return style.cover }
        return endpaper ? mixed(style.cover, 0.96, 0.86) : style.paper
    }

    private static func castShadow(_ context: CGContext, strips: [PageCurl.Strip], coverOutline: CGPath?,
                                   extent: CGRect, width: CGFloat, amount: CGFloat, target: DrawingTarget) {
        guard amount > 0.015 else { return }
        let outline = CGMutablePath()
        if let coverOutline {
            outline.addPath(coverOutline)
        } else {
            for strip in strips { outline.addPath(strip.path) }
        }
        guard !outline.isEmpty else { return }
        let area = coverOutline == nil ? extent : extent.insetBy(dx: -width * 0.13, dy: -width * 0.13)
        context.saveGState()
        context.clip(to: area)
        context.setShadow(offset: target.shadowOffset(right: width * 0.084 * amount, down: width * 0.065 * amount),
                          blur: width * (0.028 + 0.067 * amount),
                          color: shade.copy(alpha: amount * 0.33) ?? shade)
        let tone = rgb(0.16, 0.14, 0.12, amount * 0.075)
        context.setFillColor(tone)
        context.addPath(outline)
        if coverOutline != nil {
            context.setLineWidth(max(0.75, width * 0.01))
            context.setStrokeColor(tone)
            context.drawPath(using: .fillStroke)
        } else {
            context.fillPath()
        }
        context.restoreGState()
    }

    private static func staples(_ context: CGContext, right: CGRect) {
        for fraction in [0.24, 0.76] {
            let y = right.minY + right.height * fraction
            let size = right.width * 0.021
            context.setStrokeColor(rgb(0.33, 0.32, 0.30, 0.70))
            context.setLineWidth(max(0.8, size * 0.25))
            context.move(to: CGPoint(x: right.minX, y: y - size))
            context.addLine(to: CGPoint(x: right.minX, y: y + size))
            context.strokePath()
            context.setStrokeColor(rgb(0.90, 0.89, 0.86, 0.75))
            context.setLineWidth(0.44)
            context.move(to: CGPoint(x: right.minX + 0.25, y: y - size * 0.86))
            context.addLine(to: CGPoint(x: right.minX + 0.25, y: y + size * 0.86))
            context.strokePath()
        }
    }

    static func artwork(_ context: CGContext, _ image: CGImage?, _ rect: CGRect, paper: CGColor) {
        guard let image else {
            context.setFillColor(paper)
            context.fill(rect)
            return
        }
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private static func interpolate(_ from: CGRect, _ to: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: from.minX + (to.minX - from.minX) * t,
               y: from.minY + (to.minY - from.minY) * t,
               width: from.width + (to.width - from.width) * t,
               height: from.height + (to.height - from.height) * t)
    }

    private static func gradient(_ context: CGContext, _ start: CGPoint, _ end: CGPoint,
                                 _ colors: [CGColor], locations: [CGFloat]? = nil, extends: Bool = true) {
        guard let ramp = CGGradient(colorsSpace: sceneColorSpace, colors: colors as CFArray,
                                    locations: locations) else { return }
        context.drawLinearGradient(ramp, start: start, end: end,
                                   options: extends ? [.drawsBeforeStartLocation, .drawsAfterEndLocation] : [])
    }
}
