import CoreGraphics
import Foundation

/// A double-sided sheet. Its horizontal surface lengths are integrated before
/// projection, so the photograph bends with the page instead of scaling on its hinge.
enum PageCurl {
    struct Strip {
        var points: [CGPoint]
        let u: CGFloat
        let end: CGFloat
        let depth: CGFloat
        let front: Bool
        let light: CGFloat

        var path: CGPath {
            let path = CGMutablePath()
            path.addLines(between: points)
            path.closeSubpath()
            return path
        }
    }

    private struct Edge {
        let top: CGPoint
        let bottom: CGPoint
        let depth: CGFloat
    }

    static func strips(in rect: CGRect, progress: CGFloat, direction: Int,
                       grab: CGFloat, flex: CGFloat, rigid: Bool) -> [Strip] {
        let count = rigid ? 12 : 32
        let step = 1 / CGFloat(count)
        let sign: CGFloat = direction > 0 ? 1 : -1
        let sweep = sin(.pi * progress)
        let baseAngle = .pi * progress
        let peak = rigid ? 0 : sweep * flex
        let corner = min(1, max(0, grab)) - 0.5
        let distance = max(rect.width * 3.9, 1)
        var topX: CGFloat = 0, topZ: CGFloat = 0
        var bottomX: CGFloat = 0, bottomZ: CGFloat = 0
        var edges = [Edge(top: CGPoint(x: rect.minX, y: rect.minY),
                          bottom: CGPoint(x: rect.minX, y: rect.maxY), depth: 0)]
        var normals: [CGFloat] = []
        edges.reserveCapacity(count + 1)
        normals.reserveCapacity(count)

        for index in 0..<count {
            let u = (CGFloat(index) + 0.5) * step
            let angle = baseAngle + peak * (u - 0.46)
            let skew = peak * corner * u * 0.52
            let top = angle + skew
            let bottom = angle - skew
            let length = rect.width * step
            topX += length * cos(top)
            bottomX += length * cos(bottom)
            topZ += length * sin(top)
            bottomZ += length * sin(bottom)
            normals.append(angle)
            edges.append(Edge(top: project(topX, topZ, y: rect.minY),
                              bottom: project(bottomX, bottomZ, y: rect.maxY),
                              depth: (topZ + bottomZ) * 0.5))
        }

        return (0..<count).map { index in
            let first = edges[index], last = edges[index + 1]
            let advance = ((last.top.x - first.top.x) + (last.bottom.x - first.bottom.x)) * 0.5
            return Strip(points: [first.top, last.top, last.bottom, first.bottom],
                         u: CGFloat(index) * step, end: CGFloat(index + 1) * step,
                         depth: (first.depth + last.depth) * 0.5,
                         front: advance * sign > 0, light: sweep * sin(normals[index]))
        }.sorted { $0.depth < $1.depth }

        func project(_ x: CGFloat, _ z: CGFloat, y: CGFloat) -> CGPoint {
            let scale = distance / max(distance - z, distance * 0.62)
            return CGPoint(x: rect.minX + sign * x * scale,
                           y: rect.midY + (y - rect.midY) * scale - z * 0.105)
        }
    }

    static func draw(_ context: CGContext, strips: [Strip], in rect: CGRect,
                     direction: Int, front: CGImage?, back: CGImage?,
                     frontColor: CGColor, backColor: CGColor, coverBinding: BookBinding?) {
        for strip in strips {
            let advance = ((strip.points[1].x - strip.points[0].x) + (strip.points[2].x - strip.points[3].x)) * 0.5
            guard abs(advance) > 0.025 else { continue }
            let image = strip.front ? front : back
            let paper = strip.front ? frontColor : backColor
            let mirrored = (direction < 0) == strip.front
            let start = rect.width * (mirrored ? 1 - strip.u : strip.u)
            let end = rect.width * (mirrored ? 1 - strip.end : strip.end)
            let source = [CGPoint(x: start, y: 0), CGPoint(x: end, y: 0),
                          CGPoint(x: end, y: rect.height), CGPoint(x: start, y: rect.height)]
            let tile = textureStrip(image, start: start, end: end, size: rect.size)
            let gutterBinding = strip.u < 0.16 ? coverBinding : nil
            for triangle in [[0, 1, 3], [2, 3, 1]] {
                paint(context, source: triangle.map { source[$0] },
                      target: triangle.map { strip.points[$0] },
                      image: tile.image, paper: paper, texture: tile.frame, pageSize: rect.size,
                      gutterBinding: gutterBinding, rightHand: !mirrored, cover: (direction > 0) == strip.front)
            }
            let shadow = max(0, strip.light) * (strip.front ? 0.13 : 0.21)
            if shadow > 0 {
                context.saveGState()
                context.setShouldAntialias(false)
                context.setFillColor(CGColor(srgbRed: 0.23, green: 0.20, blue: 0.16, alpha: shadow))
                context.addPath(strip.path)
                context.fillPath()
                context.restoreGState()
            }
        }
    }

    static func coverOutline(_ strips: [Strip]) -> CGPath? {
        let ordered = strips.sorted { $0.u < $1.u }
        guard let first = ordered.first else { return nil }
        let boundary = CGMutablePath()
        boundary.move(to: first.points[0])
        for strip in ordered { boundary.addLine(to: strip.points[1]) }
        for strip in ordered.reversed() { boundary.addLine(to: strip.points[2]) }
        boundary.addLine(to: first.points[3])
        boundary.closeSubpath()
        return boundary
    }

    static func drawCoverEdge(_ context: CGContext, outline: CGPath, color: CGColor, width: CGFloat) {
        // The face can be edge-on with no screen area while the binding still has thickness.
        context.saveGState()
        context.setLineWidth(width)
        context.setLineJoin(.round)
        context.setStrokeColor(color)
        context.addPath(outline)
        context.strokePath()
        context.restoreGState()
    }

    private static func textureStrip(_ image: CGImage?, start: CGFloat, end: CGFloat,
                                     size: CGSize) -> (image: CGImage?, frame: CGRect) {
        let full = CGRect(origin: .zero, size: size)
        guard let image, size.width > 0 else { return (image, full) }
        let scale = CGFloat(image.width) / size.width
        let left = max(0, floor(min(start, end) * scale) - 2)
        let right = min(CGFloat(image.width), ceil(max(start, end) * scale) + 2)
        let width = right - left
        let pixels = CGRect(x: left, y: 0, width: width, height: CGFloat(image.height))
        guard let tile = image.cropping(to: pixels) else { return (image, full) }
        return (tile, CGRect(x: left / scale, y: 0, width: width / scale, height: size.height))
    }

    private static func paint(_ context: CGContext, source: [CGPoint], target: [CGPoint],
                              image: CGImage?, paper: CGColor, texture: CGRect, pageSize: CGSize,
                              gutterBinding: BookBinding?, rightHand: Bool, cover: Bool) {
        let a = source[0], b = source[1], c = source[2]
        let p = target[0], q = target[1], r = target[2]
        guard abs(b.x - a.x) > 0.001, abs(c.y - a.y) > 0.001 else { return }
        let xx = (q.x - p.x) / (b.x - a.x), xy = (q.y - p.y) / (b.x - a.x)
        let yx = (r.x - p.x) / (c.y - a.y), yy = (r.y - p.y) / (c.y - a.y)
        guard abs(xx * yy - xy * yx) > 0.00001 else { return }
        let transform = CGAffineTransform(a: xx, b: xy, c: yx, d: yy,
                                          tx: p.x - xx * a.x - yx * a.y,
                                          ty: p.y - xy * a.x - yy * a.y)
        // Rasterize adjacent faces from the same projected vertices, without
        // independently antialiasing their shared edges over the lower page.
        let outline = CGMutablePath()
        outline.addLines(between: target)
        outline.closeSubpath()
        context.saveGState()
        context.setShouldAntialias(false)
        context.interpolationQuality = .low
        context.addPath(outline)
        context.clip()
        context.concatenate(transform)
        BookScene.artwork(context, image, texture, paper: paper)
        if let gutterBinding {
            BookScene.gutter(context, rect: CGRect(origin: .zero, size: pageSize),
                             rightHand: rightHand, binding: gutterBinding, cover: cover)
        }
        context.restoreGState()
    }
}
