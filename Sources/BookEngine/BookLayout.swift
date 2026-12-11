import CoreGraphics
import Foundation

public enum PageLayout: String, CaseIterable, Codable, Identifiable {
    case grid, feature, band, matted
    public var id: Self { self }
    public var title: String {
        switch self {
        case .grid: "网格"
        case .feature: "主图"
        case .band: "横排"
        case .matted: "留白"
        }
    }

    public func frames(count: Int, area: CGRect, gap: CGFloat, aspects: [Double?] = []) -> [CGRect] {
        guard count > 0, area.width > 0, area.height > 0, area.width.isFinite, area.height.isFinite else { return [] }
        let gap = min(max(0, gap.isFinite ? gap : 0), min(area.width, area.height) / (CGFloat(count) + 1))
        switch self {
        case .matted:
            return Self.grid.frames(count: count, area: area, gap: gap).enumerated().map { index, frame in
                guard aspects.indices.contains(index), let aspect = aspects[index], aspect.isFinite, aspect > 0 else {
                    return frame
                }
                let width = min(frame.width, frame.height * aspect)
                let height = min(frame.height, frame.width / aspect)
                return CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
            }
        case .grid:
            let columns = count == 1 ? 1 : (count <= 4 ? 2 : 3)
            let rows = (count + columns - 1) / columns
            let height = (area.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
            return (0..<rows).flatMap { row in
                let items = min(columns, count - row * columns)
                let width = (area.width - CGFloat(items - 1) * gap) / CGFloat(items)
                return (0..<items).map { column in
                    CGRect(x: area.minX + CGFloat(column) * (width + gap),
                           y: area.minY + CGFloat(row) * (height + gap), width: width, height: height)
                }
            }
        case .feature:
            guard count > 1 else { return [area] }
            let main = CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height * 0.61)
            let rest = CGRect(x: area.minX, y: main.maxY + gap, width: area.width,
                              height: area.maxY - main.maxY - gap)
            return [main] + Self.grid.frames(count: count - 1, area: rest, gap: gap)
        case .band:
            let rows = min(3, count)
            let height = (area.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
            return (0..<rows).flatMap { row in
                let items = count / rows + (row < count % rows ? 1 : 0)
                let width = (area.width - CGFloat(items - 1) * gap) / CGFloat(items)
                return (0..<items).map { column in
                    CGRect(x: area.minX + CGFloat(column) * (width + gap),
                           y: area.minY + CGFloat(row) * (height + gap), width: width, height: height)
                }
            }
        }
    }
}

public enum BookLayoutGuide {
    public static func photoArea(in size: CGSize) -> CGRect {
        let margin = size.width * 0.074
        return CGRect(x: margin, y: margin, width: size.width - 2 * margin,
                      height: size.height - 2 * margin - size.height * 0.17)
    }

    public static func gap(in size: CGSize) -> CGFloat { size.width * 0.019 }

    public static func suggested(for aspects: [Double?], preferred: PageLayout) -> PageLayout {
        guard aspects.contains(where: { $0.map { $0.isFinite && $0 > 0 } ?? false }) else { return preferred }
        let size = BookPageFormat.millimeters
        let area = photoArea(in: size)
        let gap = gap(in: size)
        let candidates = aspects.count > 4 ? PageLayout.allCases.filter { $0 != .matted } : PageLayout.allCases
        return candidates.max { score($0) < score($1) } ?? preferred

        func score(_ layout: PageLayout) -> Double {
            let frames = layout.frames(count: aspects.count, area: area, gap: gap, aspects: aspects)
            let retentions = zip(aspects, frames).compactMap { aspect, frame -> Double? in
                guard let aspect, aspect.isFinite, aspect > 0 else { return nil }
                let ratio = Double(frame.width / frame.height)
                return min(ratio / aspect, aspect / ratio)
            }
            let average = retentions.reduce(0, +) / Double(max(1, retentions.count))
            let lowest = retentions.min() ?? 0
            let mattedPenalty: Double = aspects.count == 1 ? 0.075 : 0.22
            return 0.69 * average + 0.31 * lowest + (layout == preferred ? 0.055 : 0)
                - (layout == .matted ? mattedPenalty : 0)
        }
    }
}
