import CoreGraphics

import Foundation
import simd

struct BookVertex {
    var position: SIMD4<Float>
    var normal: SIMD4<Float>
    var coordinates: SIMD4<Float> // Material millimeters and face UVs.
}

struct BookFinish {
    enum Kind: Int { case desk, linen, board, uncoated, satin, mounted, edge, metal }
    let kind: Kind
    let color: SIMD3<Float>
    var detail: Float = 0
    var cutStock: BookPaperStock? = nil

    var optics: SIMD4<Float> {
        let profile: BookSurfaceProperties = switch kind {
        case .linen: BookCoverStock.linen.surfaceProperties
        case .board: BookCoverStock.matteBoard.surfaceProperties
        case .uncoated: BookPaperStock.uncoated.surfaceProperties
        case .satin: BookPaperStock.satinPhoto.surfaceProperties
        case .mounted: BookPaperStock.mountedMatte.surfaceProperties
        case .edge: (cutStock ?? .uncoated).surfaceProperties
        case .desk: .init(grainMillimeters: SIMD2(repeating: 1), roughness: 0.81, grazingReflectance: 0.04)
        case .metal: .init(grainMillimeters: SIMD2(repeating: 1), roughness: 0.28, grazingReflectance: 0.22)
        }
        return SIMD4(profile.grainMillimeters.x, profile.grainMillimeters.y, profile.roughness, profile.grazingReflectance)
    }

    var parameters: SIMD4<Float> {
        let cut: Float = switch cutStock {
        case .none, .uncoated: 0
        case .satinPhoto: 1
        case .mountedMatte: 2
        }
        return SIMD4(Float(kind.rawValue), detail, 0, cut)
    }
}

struct BookMesh {
    struct Part {
        let indices: Range<Int>
        let finish: BookFinish
        let artwork: String?
        let castsShadow: Bool
        let component: Component
    }

    enum Component { case surface, caseSpine, textBlockHinge, leafJoint }

    var vertices: [BookVertex] = []
    var indices: [UInt32] = []
    var parts: [Part] = []

    mutating func surface(columns: Int, rows: Int, finish: BookFinish, artwork: String? = nil,
                          castsShadow: Bool = true, component: Component = .surface, point: (Int, Int) -> BookVertex) {
        let base = UInt32(vertices.count)
        let start = indices.count
        for row in 0...rows {
            for column in 0...columns { vertices.append(point(column, row)) }
        }
        let width = UInt32(columns + 1)
        for row in 0..<UInt32(rows) {
            for column in 0..<UInt32(columns) {
                let a = base + row * width + column
                indices.append(contentsOf: [a, a + width, a + 1, a + 1, a + width, a + width + 1])
            }
        }
        parts.append(Part(indices: start..<indices.count, finish: finish, artwork: artwork, castsShadow: castsShadow, component: component))
    }
}

private struct Plate {
    var left: Float
    var right: Float
    var halfLength: Float
    var thickness: Float
    var bevel: Float = 0
    var cornerRadius: Float = 0
    var columns = 2
    var rows = 2

    /// The middle surface and its oriented normal, sampled in undeformed millimeters.
    typealias Shape = (Float, Float) -> (position: SIMD3<Float>, normal: SIMD3<Float>)

    func append(to mesh: inout BookMesh, above: BookFinish, below: BookFinish, edge: BookFinish,
                front: String? = nil, back: String? = nil, reverse: Bool = false, sealSpine: Bool = true, shape: Shape) {
        let inset = min(bevel, thickness * 0.44)
        let half = thickness / 2
        let width = right - left, length = halfLength * 2
        let wrapped = edge.kind == .linen || edge.kind == .board
        let wrapLength = thickness - 2 * inset + .pi * inset
        func roundedPoint(_ x: Float, _ z: Float, inset: Float) -> SIMD2<Float> {
            let radius = max(0, cornerRadius - inset)
            let center = SIMD2(max(left + cornerRadius, min(right - cornerRadius, x)),
                               max(-halfLength + cornerRadius, min(halfLength - cornerRadius, z)))
            let delta = SIMD2(x, z) - center
            let length = simd_length(delta)
            return length > radius && length > 0 ? center + delta * (radius / length) : SIMD2(x, z)
        }
        func sample(_ index: Int, _ count: Int, from: Float, to: Float) -> Float {
            guard cornerRadius > 0, count > 4 else { return blend(from, to, Float(index) / Float(count)) }
            if index == 0 { return from }
            if index == count { return to }
            if index == 1 { return from + cornerRadius * 0.38 }
            if index == count - 1 { return to - cornerRadius * 0.38 }
            let shoulder = cornerRadius * 1.4
            return blend(from + shoulder, to - shoulder, Float(index - 2) / Float(count - 4))
        }
        for side: Float in [1, -1] {
            mesh.surface(columns: columns, rows: rows, finish: side > 0 ? above : below,
                         artwork: side > 0 ? front : back) { column, row in
                let x = sample(column, columns, from: left + inset, to: right - inset)
                let z = sample(row, rows, from: -halfLength + inset, to: halfLength - inset)
                let local = roundedPoint(x, z, inset: inset)
                let (point, normal) = shape(local.x, local.y)
                var material = local
                if wrapped && side < 0 {
                    // The turned-in material is attached to the underside below the pastedown.
                    let across = min(x - left, right - x)
                    let down = halfLength - abs(z)
                    let end: SIMD2<Float> = across < down ? SIMD2(x < (left + right) / 2 ? -1 : 1, 0)
                                                          : SIMD2(0, z < 0 ? -1 : 1)
                    let corner = SIMD2(x - max(left + cornerRadius, min(right - cornerRadius, x)),
                                       z - max(-halfLength + cornerRadius, min(halfLength - cornerRadius, z)))
                    let outward = simd_length_squared(corner) > 0.0001 ? simd_normalize(corner) : end
                    let depth = max(0, min(across, down) - inset)
                    let turnIn = max(0, 1 - depth / 8)
                    material += outward * (wrapLength + 2 * depth) * turnIn
                }
                let u = (x - left - inset) / (width - 2 * inset)
                let v = (z + halfLength - inset) / (length - 2 * inset)
                let flip = (side < 0) != reverse
                return vertex(point + normal * side * half, normal * side,
                              SIMD4(material.x, material.y, flip ? 1 - u : u, v))
            }
        }
        // Rings share the same material millimeter coordinates as the faces at the join.
        let layers = inset > 0 ? 5 : 1
        for wall in 0..<4 where sealSpine || wall != 3 {
            let horizontal = wall.isMultiple(of: 2)
            mesh.surface(columns: horizontal ? columns : rows, rows: layers, finish: edge) { col, row in
                let axis: SIMD2<Float> = switch wall {
                case 0: SIMD2(0, -1)
                case 1: SIMD2(1, 0)
                case 2: SIMD2(0, 1)
                default: SIMD2(-1, 0)
                }
                let ring: (offset: Float, height: Float, radial: Float, top: Float, arc: Float)
                if layers == 1 {
                    ring = (0, row == 0 ? half : -half, 1, 0, row == 0 ? 0 : thickness)
                } else {
                    let angle = Float(row % 3) * .pi / 4
                    let isTop = row < 3
                    let turn = isTop ? angle : .pi / 2 - angle
                    ring = (inset * (1 - sin(turn)), (half - inset + inset * cos(turn)) * (isTop ? 1 : -1),
                            sin(turn), cos(turn) * (isTop ? 1 : -1),
                            isTop ? inset * turn : wrapLength - inset * turn)
                }
                let x = horizontal ? sample(col, columns, from: left + ring.offset, to: right - ring.offset)
                                   : wall == 1 ? right - ring.offset : left + ring.offset
                let z = horizontal ? axis.y * (halfLength - ring.offset)
                                   : sample(col, rows, from: -halfLength + ring.offset, to: halfLength - ring.offset)
                let local = roundedPoint(x, z, inset: ring.offset)
                let (point, normal) = shape(local.x, local.y)
                let alongX = simd_normalize(shape(x + 0.04, z).position - shape(x - 0.04, z).position)
                let alongZ = simd_normalize(shape(x, z + 0.04).position - shape(x, z - 0.04).position)
                let corner = SIMD2(x - max(left + cornerRadius, min(right - cornerRadius, x)),
                                   z - max(-halfLength + cornerRadius, min(halfLength - cornerRadius, z)))
                let outer = simd_length_squared(corner) > 0.0001 ? simd_normalize(corner) : axis
                let radial = alongX * outer.x + alongZ * outer.y
                let edgeNormal = simd_normalize(radial * ring.radial + normal * ring.top)
                let material = wrapped ? local + outer * (ring.arc - (inset - ring.offset))
                                       : SIMD2(horizontal ? local.x : local.y, ring.height + half)
                return vertex(point + normal * ring.height, edgeNormal,
                              SIMD4(material.x, material.y, (x - left) / width, (z + halfLength) / length))
            }
        }
    }
}

private func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: SIMD4<Float>) -> BookVertex {
    BookVertex(position: SIMD4(p, 1), normal: SIMD4(n, 0), coordinates: uv)
}

/// Integrates local tangents over stock length. The grid remains fixed while a gesture reverses.
struct LeafBend {
    static let columns = 44
    static let rows = 28
    let phase: Float
    let grip: BookGrip
    let flexibility: Float
    let startHeight: Float
    let endHeight: Float
    let clearance: Float
    var gutterCurve: Float
    var thickness: Float = 0.19

    func profile(row: Int) -> [SIMD3<Float>] {
        let v = Float(row) / Float(Self.rows)
        let z = blend(-120, 120, v)
        let wave = sin(.pi * phase)
        // Follow the grasped edge first, with lag increasing towards the opposite corner.
        let distanceFromGrip = abs(v - grip.down)
        let local = unit(phase + wave * flexibility * (0.13 - 0.29 * distanceFromGrip) * (0.36 + 0.64 * grip.across))
        let angle = Float.pi * local
        let bend = flexibility * wave * (0.88 + 0.66 * grip.across) * (1 - distanceFromGrip * 0.48)
        let heightProgress = unit((phase - 0.19) / 0.62)
        let anchor = blend(startHeight, endHeight, heightProgress * heightProgress * (3 - 2 * heightProgress))
        var position = SIMD3<Float>(2.5 * cos(angle), anchor + clearance * wave * wave, z)
        var result = [position]
        let step: Float = 177.5 / Float(Self.columns)
        for column in 0..<Self.columns {
            let u = (Float(column) + 0.5) / Float(Self.columns)
            let finger = (u - grip.across) / 0.30
            let localPull = 0.22 * wave * flexibility * exp(-finger * finger - 3 * distanceFromGrip * distanceFromGrip)
            var direction = min(.pi, max(0, angle + bend * (u - 0.46) + localPull))
            // Lift out of the joint before crossing a shoulder. Retain each segment's arc length.
            let rightward = direction <= .pi / 2
            let shoulder = rightward ? startHeight : endHeight
            if position.y < shoulder {
                let side: Float = rightward ? 1 : -1
                let stockClearance = thickness * 0.5 + 0.025
                let distance = max(0, 2.5 - side * position.x - stockClearance)
                let climb = atan2(shoulder - position.y, distance)
                direction = rightward ? max(direction, climb) : min(direction, .pi - climb)
            }
            position.x += cos(direction) * step
            position.y += sin(direction) * step
            var sculpted = position
            sculpted.y -= gutterCurve * exp(-u * 12) * (1 - wave)
            result.append(sculpted)
        }
        result[0].y -= gutterCurve * (1 - wave)
        return result
    }
}

struct PhysicalBook {
    let model: BookModel
    let mesh: BookMesh

    init(model: BookModel, frame: BookFrame) throws {
        self.model = model
        let spreads = model.spreads
        let pose = try frame.resolved(count: spreads.count)
        let p = pose.phase
        let opening = pose.pair == 0 ? p : 1
        let a = spreads[pose.pair]
        let b = spreads[min(pose.pair + 1, spreads.count - 1)]
        let turningCover = pose.pair == 0
        let isBooklet = model.binding == .booklet
        let board = Float(model.binding.boardThickness)
        let overhang: Float = isBooklet ? 0.9 : 2.55
        let liner = model.binding.pastedownThickness
        let base: Float = 0.22 + board + liner + BookBinding.pastedownClearance
        let cover = BookFinish(kind: model.resolvedCoverStock == .linen ? .linen : .board, color: linear(model.coverColor))
        let stock = model.resolvedPaperStock
        let paperKind: BookFinish.Kind = switch stock {
        case .uncoated: .uncoated
        case .satinPhoto: .satin
        case .mountedMatte: .mounted
        }
        let paper = BookFinish(kind: paperKind, color: linear(model.paperColor) * linear(stock.paperWhite) / linear(BookPaperStock.uncoated.paperWhite))
        let endpaper = BookFinish(kind: .uncoated, color: SIMD3(0.65, 0.66, 0.625))
        let edgeColor = paper.color * SIMD3(0.93, 0.92, 0.89)
        let caliper = stock.thicknessMillimeters
        let total = model.leafCount
        let gutter: Float = model.binding == .layflat ? 0.11 : isBooklet ? 0.13 : 0.19
        let rightCount = turningCover ? total : max(0, b.rightSheets)
        let leftCount = turningCover ? 0 : a.leftSheets
        let closedCoverCenter = 0.22 + model.closedThicknessMillimeters - board / 2
        let rotation = Float.pi * opening
        let openCenter = 0.22 + board / 2
        // Lower only after the fore board has cleared even a tall text block.
        let lowering = unit((opening - 0.42) / 0.58)
        let pivot = blend(closedCoverCenter, openCenter, lowering * lowering * (3 - 2 * lowering))
        let coverNormal = SIMD3(-sin(rotation), cos(rotation), 0)
        var geometry = BookMesh()
        let tableColors = model.surface.colors.light.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components
        let tableColor: SIMD3<Float> = switch model.surface {
        case .limestone: SIMD3(0.54, 0.515, 0.471)
        default: tableColors.map { linear(BookColor(red: Double($0[0]), green: Double($0[1]), blue: Double($0[2]))) } ?? SIMD3(repeating: 0.48)
        }
        geometry.surface(columns: 1, rows: 1, finish: BookFinish(kind: .desk, color: tableColor), castsShadow: false) { x, z in
            let point = SIMD3<Float>(Float(x * 2 - 1) * 6000, 0, Float(z * 2 - 1) * 6000)
            return vertex(point, SIMD3(0, 1, 0), SIMD4(point.x, point.z, 0, 0))
        }
        let boardPlate = Plate(left: 1.25, right: 180 + overhang, halfLength: 120 + overhang,
                               thickness: board, bevel: isBooklet ? 0.13 : 0.88, cornerRadius: isBooklet ? 0.52 : 1.8,
                               columns: 24, rows: 12)
        boardPlate.append(to: &geometry, above: cover, below: cover, edge: cover) { x, z in
            (SIMD3(x, openCenter, z), SIMD3(0, 1, 0))
        }
        boardPlate.append(to: &geometry, above: cover, below: cover, edge: cover, front: model.coverArtworkID) { x, z in
            (SIMD3(x * cos(rotation), pivot + x * sin(rotation), z), coverNormal)
        }

        // The pastedowns follow their parent boards, including around the opening hinge.
        let pastedown = Plate(left: 2.4, right: 180.05, halfLength: 120.05, thickness: liner, bevel: 0.04)
        pastedown.append(to: &geometry, above: endpaper, below: endpaper, edge: endpaper) { x, z in
            (SIMD3(x, openCenter + (board + liner) / 2 + 0.012, z), SIMD3(0, 1, 0))
        }
        pastedown.append(to: &geometry, above: endpaper, below: endpaper, edge: endpaper, reverse: true) { x, z in
            (SIMD3(x * cos(rotation), pivot + x * sin(rotation), z) - coverNormal * ((board + liner) / 2 + 0.012), coverNormal)
        }

        let outerWrapReach = boardPlate.left + boardPlate.cornerRadius + 0.22
        let outerWrapLength = boardPlate.halfLength - min(boardPlate.bevel, board * 0.44)
        let alongFront = SIMD2<Float>(cos(rotation), sin(rotation))
        let outerFront = SIMD2<Float>(0, pivot) + outerWrapReach * alongFront
            + SIMD2(coverNormal.x, coverNormal.y) * (board / 2 - 0.04)
        let outerRear = SIMD2<Float>(outerWrapReach, openCenter - board / 2 + 0.04)
        appendSpine(to: &geometry, rear: outerRear, front: outerFront, frontAxis: alongFront,
                    closedHeight: model.closedThicknessMillimeters, opening: opening,
                    cover: cover, length: outerWrapLength, sewn: isBooklet)
        appendStack(count: rightCount, side: 1, face: b.right)
        appendStack(count: leftCount, side: -1, face: a.left)
        if total > 0 {
            let leftLip = SIMD2<Float>(blend(1.3, -2.5, opening), base + Float(leftCount) * caliper)
            let rightLip = SIMD2<Float>(2.5, base + Float(rightCount) * caliper)
            let insideRear = SIMD2<Float>(2.4, openCenter + board / 2 + liner)
            let insideFront3 = SIMD3(2.4 * cos(rotation), pivot + 2.4 * sin(rotation), 0) - coverNormal * (board / 2 + liner)
            let insideFront = SIMD2(insideFront3.x, insideFront3.y)
            let hingeMaterial = BookFinish(kind: .uncoated, color: isBooklet ? paper.color * 0.88 : endpaper.color * 0.78)
            if turningCover {
                appendTextBlockHinge(to: &geometry, left: leftLip, right: rightLip, leftBoard: insideFront,
                                     rightBoard: insideRear, base: base, finish: hingeMaterial, roots: nil)
            } else {
                let bend = LeafBend(phase: p, grip: frame.grip, flexibility: stock.flexibility,
                                    startHeight: base + (Float(rightCount) + 0.5) * caliper,
                                    endHeight: base + (Float(leftCount) + 0.5) * caliper,
                                    clearance: min(0.62, 0.28 + caliper * 0.21), gutterCurve: min(caliper * 0.22, gutter),
                                    thickness: caliper)
                let sheet = BoundLeaf(bend: bend)
                appendTextBlockHinge(to: &geometry, left: leftLip, right: rightLip, leftBoard: insideFront,
                                     rightBoard: insideRear, base: base, finish: hingeMaterial, roots: sheet.pins)
                appendLeaf(sheet, front: artwork(a.right), back: artwork(b.left))
            }
        }
        mesh = geometry

        func artwork(_ index: Int?) -> String? {
            guard let index, model.pages.indices.contains(index - 1) else { return nil }
            return model.pages[index - 1].artworkID
        }

        func appendStack(count: Int, side: Float, face: Int?) {
            guard count > 0 else { return }
            let thickness = Float(count) * caliper
            let bank = Plate(left: 2.5, right: 180, halfLength: 120, thickness: thickness, columns: 22, rows: 10)
            let stackEdge = BookFinish(kind: .edge, color: edgeColor, detail: caliper, cutStock: stock)
            bank.append(to: &geometry, above: paper, below: paper, edge: stackEdge, front: artwork(face), reverse: side < 0) { x, z in
                let rise = min(caliper * 0.22, gutter) * exp(-(x - 2.5) / 14.8)
                return (SIMD3(side * x, base + thickness / 2 - rise, z),
                        simd_normalize(SIMD3(-side * rise / 14.8, 1, 0)))
            }
        }

        func appendLeaf(_ sheet: BoundLeaf, front: String?, back: String?) {
            let leaf = Plate(left: 2.5, right: 180, halfLength: 120, thickness: caliper,
                             columns: LeafBend.columns, rows: LeafBend.rows)
            let cut = BookFinish(kind: .edge, color: edgeColor, detail: caliper, cutStock: stock)
            leaf.append(to: &geometry, above: paper, below: paper, edge: cut,
                        front: front, back: back, sealSpine: false, shape: sheet.point)
            sheet.appendJoint(to: &geometry, paper: paper, cut: cut)
        }
    }
}

private struct BoundLeaf {
    let profiles: [[SIMD3<Float>]]
    let normals: [[SIMD3<Float>]]
    let pins: [SIMD3<Float>]
    let thickness: Float

    init(bend: LeafBend) {
        thickness = bend.thickness
        let profiles = (0...LeafBend.rows).map(bend.profile)
        self.profiles = profiles
        let fold = sin(.pi * bend.phase)
        pins = profiles.map { row in
            let root = row[0]
            return SIMD3(0, root.y - 0.22 - 0.70 * fold, root.z)
        }
        normals = profiles.indices.map { row in
            profiles[row].indices.map { column in
                let across = profiles[row][min(column + 1, LeafBend.columns)] - profiles[row][max(0, column - 1)]
                let down = profiles[min(row + 1, LeafBend.rows)][column] - profiles[max(0, row - 1)][column]
                return simd_normalize(simd_cross(down, across))
            }
        }
    }

    func point(_ x: Float, _ z: Float) -> (position: SIMD3<Float>, normal: SIMD3<Float>) {
        let u = (x - 2.5) * Float(LeafBend.columns) / 177.5
        let v = (z + 120) * Float(LeafBend.rows) / 240
        let i = max(0, min(LeafBend.columns - 1, Int(u.rounded(.down))))
        let j = max(0, min(LeafBend.rows - 1, Int(v.rounded(.down))))
        let across = SIMD3<Float>(repeating: u - Float(i)), down = SIMD3<Float>(repeating: v - Float(j))
        func interpolate(_ grid: [[SIMD3<Float>]]) -> SIMD3<Float> {
            simd_mix(simd_mix(grid[j][i], grid[j][i + 1], across),
                     simd_mix(grid[j + 1][i], grid[j + 1][i + 1], across), down)
        }
        return (interpolate(profiles), simd_normalize(interpolate(normals)))
    }

    /// Both paper faces continue from the sewn strip across a shared boundary with the leaf.
    func appendJoint(to mesh: inout BookMesh, paper: BookFinish, cut: BookFinish) {
        let columns = 10
        let rows = LeafBend.rows
        let half = thickness / 2
        let anchors = (0...rows).map { row -> (root: SIMD3<Float>, normal: SIMD3<Float>, tangent: SIMD3<Float>) in
            let z = blend(-120, 120, Float(row) / Float(rows))
            let sample = point(2.5, z)
            return (sample.position, sample.normal, simd_normalize(point(2.6, z).position - sample.position))
        }
        let curves = (0...rows).map { row -> [SIMD3<Float>] in
            let anchor = anchors[row]
            let pin = pins[row]
            let handle = min(0.86, simd_distance(pin, anchor.root) * 0.46)
            let nearRoot = anchor.root - anchor.tangent * handle
            let nearPin = simd_mix(pin, nearRoot, SIMD3(repeating: 0.35))
            return (0...columns).map { column in
                let t = Float(column) / Float(columns), u = 1 - t
                return pin * (u * u * u) + nearPin * (3 * u * u * t) + nearRoot * (3 * u * t * t) + anchor.root * (t * t * t)
            }
        }
        func sample(_ column: Int, _ row: Int, _ side: Float) -> BookVertex {
            let p = curves[row][column]
            var normal = anchors[row].normal
            if column < columns {
                let tangent = curves[row][column + 1] - curves[row][max(0, column - 1)]
                let down = curves[min(rows, row + 1)][column] - curves[max(0, row - 1)][column]
                let n = simd_cross(down, tangent)
                if simd_length_squared(n) > 0.000001 { normal = simd_normalize(n) }
            }
            return vertex(p + normal * (half * side), normal * side, SIMD4(2.5 * Float(column) / Float(columns), p.z, 0, 0))
        }
        for side: Float in [1, -1] {
            mesh.surface(columns: columns, rows: rows, finish: paper, component: .leafJoint) { c, r in sample(c, r, side) }
        }
        for row in [0, rows] {
            mesh.surface(columns: columns, rows: 1, finish: cut, component: .leafJoint) { c, r in
                var edge = sample(c, row, r == 0 ? -1 : 1)
                edge.normal = SIMD4(0, 0, row == 0 ? -1 : 1, 0)
                return edge
            }
        }
    }
}

private func appendSpine(to mesh: inout BookMesh, rear: SIMD2<Float>, front: SIMD2<Float>, frontAxis: SIMD2<Float>,
                         closedHeight: Float, opening: Float, cover: BookFinish, length: Float, sewn: Bool) {
    let columns = 36
    let thickness: Float = sewn ? 0.12 : 0.52
    func curve(_ t: Float, front: SIMD2<Float>, tangent: SIMD2<Float>, opening: Float) -> SIMD2<Float> {
        let u = 1 - t
        let unfold = unit((opening - 0.35) / 0.65)
        let eased = unfold * unfold * (3 - 2 * unfold)
        let reach = blend(max(4.3, 4.1 + closedHeight * 0.24), rear.x * 0.88, eased)
        let controlA = SIMD2(rear.x - reach, rear.y - blend(0.07, 0.13, eased))
        var controlB = front - tangent * reach
        controlB.y = max(0.12, controlB.y - 0.08 * eased)
        return rear * (u * u * u) + controlA * (3 * u * u * t) + controlB * (3 * u * t * t) + front * (t * t * t)
    }
    let closedFront = SIMD2<Float>(rear.x, 0.22 + closedHeight - 0.04)
    let closedPoints = (0...columns).map { curve(Float($0) / Float(columns), front: closedFront, tangent: SIMD2(1, 0), opening: 0) }
    var unrolled: [Float] = [0]
    for column in 1...columns {
        unrolled.append(unrolled[column - 1] + simd_distance(closedPoints[column], closedPoints[column - 1]))
    }
    let profile = (0...columns).map { curve(Float($0) / Float(columns), front: front, tangent: frontAxis, opening: opening) }
    func surface(_ column: Int, _ z: Float, _ outer: Bool) -> BookVertex {
        let tangent = simd_normalize(profile[min(columns, column + 1)] - profile[max(0, column - 1)])
        let inward = SIMD2(tangent.y, -tangent.x)
        let p = outer ? profile[column] : profile[column] + inward * thickness
        let n = outer ? -inward : inward
        return vertex(SIMD3(p.x, p.y, z), SIMD3(n.x, n.y, 0), SIMD4(unrolled[column], z, 0, 0))
    }
    for outer in [true, false] {
        mesh.surface(columns: columns, rows: 1, finish: cover, component: .caseSpine) { c, r in
            surface(c, r == 0 ? -length : length, outer)
        }
    }
    for z in [-length, length] {
        mesh.surface(columns: columns, rows: 1, finish: cover, component: .caseSpine) { c, r in
            var edge = surface(c, z, r == 0)
            edge.normal = SIMD4(0, 0, z.sign == .minus ? -1 : 1, 0)
            return edge
        }
    }
    if sewn {
        let metal = BookFinish(kind: .metal, color: SIMD3(0.29, 0.31, 0.32))
        for z in [-69.0 as Float, 69] {
            let staple = Plate(left: -0.44, right: 0.44, halfLength: 5.5, thickness: 0.35, bevel: 0.13)
            let top = max(0.65, min(rear.y, front.y) + 0.34)
            staple.append(to: &mesh, above: metal, below: metal, edge: metal) { x, localZ in
                (SIMD3(x, top, z + localZ), SIMD3(0, 1, 0))
            }
        }
    }
}

/// The paper spine is attached under the pastedowns and reaches the inner edge of the turning leaf.
/// Its head and tail are capped so a macro camera can inspect below the fold.
private func appendTextBlockHinge(to mesh: inout BookMesh, left: SIMD2<Float>, right: SIMD2<Float>,
                                  leftBoard: SIMD2<Float>, rightBoard: SIMD2<Float>, base: Float,
                                  finish: BookFinish, roots: [SIMD3<Float>]?) {
    let rowCount = LeafBend.rows
    let bands = 4
    func crossSection(row: Int) -> [SIMD2<Float>] {
        let root = roots?[row]
        let seam = root.map { SIMD2($0.x, $0.y) }
            ?? SIMD2(blend(left.x, right.x, 0.56), min(left.y, right.y) + 0.15)
        return [leftBoard, left, seam, right, rightBoard]
    }
    let crossSections = (0...rowCount).map(crossSection)
    let subdivisions = 8
    func point(_ band: Int, _ t: Float, _ row: Int) -> SIMD3<Float> {
        let start = crossSections[row][band], end = crossSections[row][band + 1]
        let height = end.y - start.y
        let shoulder = band == 1 || band == 2 ? unit((abs(height) - 0.30) / 1.6) : 0
        // The lining stays low in the joint and curves up to the shoulder of a tall book block.
        let rounded = height > 0 ? pow(t, 2.25) : 1 - pow(1 - t, 2.25)
        return SIMD3(blend(start.x, end.x, t), blend(start.y, end.y, blend(t, rounded, shoulder)),
                     blend(-120, 120, Float(row) / Float(rowCount)))
    }
    for band in 0..<bands {
        mesh.surface(columns: subdivisions, rows: rowCount, finish: finish, component: .textBlockHinge) { col, row in
            let t = Float(col) / Float(subdivisions)
            let p = point(band, t, row)
            let step: Float = 1 / Float(subdivisions)
            let across = point(band, min(1, t + step), row) - point(band, max(0, t - step), row)
            let lengthwise = point(band, t, min(rowCount, row + 1)) - point(band, t, max(0, row - 1))
            let n = simd_cross(lengthwise, across)
            let normal = simd_length_squared(n) > 0.00001 ? simd_normalize(n) : SIMD3<Float>(0, 1, 0)
            return vertex(p, normal, SIMD4(p.x, p.z, 0, 0))
        }
    }
    for row in [0, rowCount] {
        mesh.surface(columns: subdivisions * 2, rows: 1, finish: finish, component: .textBlockHinge) { column, level in
            let band = column <= subdivisions ? 1 : 2
            let t = Float(column - (band - 1) * subdivisions) / Float(subdivisions)
            var p = point(band, t, row)
            if level != 0 { p.y = min(p.y, base - 0.12) }
            return vertex(p, SIMD3(0, 0, p.z > 0 ? 1 : -1), SIMD4(p.x, p.y, 0, 0))
        }
    }
}

private func linear(_ color: BookColor) -> SIMD3<Float> {
    func decode(_ value: Double) -> Float {
        let v = unit(Float(value))
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    return SIMD3(decode(color.red), decode(color.green), decode(color.blue))
}
