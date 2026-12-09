import SwiftUI

struct ShelfBoard: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(.linearGradient(colors: [AppInterface.field, AppInterface.panel],
                                      startPoint: .top, endPoint: .bottom))
                .frame(height: AppSpacing.extraSmall)
            Rectangle()
                .fill(AppInterface.field)
                .frame(height: AppSpacing.small)
        }
        .clipShape(.rect(cornerRadius: 1.5))
        .shadow(color: .black.opacity(0.18), radius: 7, x: 0, y: 6)
        .accessibilityHidden(true)
    }
}

struct ShelfLayout: Layout {
    let spacing: CGFloat
    let rack = AppSpacing.medium

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 340
        let sizing = metrics(width, count: subviews.count)
        return CGSize(width: width, height: CGFloat(sizing.rows) * (sizing.height + rack + spacing))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizing = metrics(bounds.width, count: subviews.count)
        for (index, view) in subviews.enumerated() {
            let row = index / sizing.columns
            let col = index % sizing.columns
            let x = bounds.minX + AppSpacing.medium + CGFloat(col) * (sizing.bookWidth + AppSpacing.small)
            let y = bounds.minY + CGFloat(row) * (sizing.height + rack + spacing)
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: sizing.bookWidth, height: sizing.height))
        }
    }

    func metrics(_ width: CGFloat, count: Int) -> (columns: Int, rows: Int, bookWidth: CGFloat, height: CGFloat) {
        let columns = min(5, max(2, Int(width / 91)))
        let bookWidth = max(1, (width - 2 * AppSpacing.medium - CGFloat(columns - 1) * AppSpacing.small) / CGFloat(columns))
        return (columns, (count + columns - 1) / columns, bookWidth, bookWidth / BookArtwork.ratio)
    }
}

struct TemplateCard: View {
    let template: BookTemplate
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            GeometryReader { geometry in
                let width = geometry.size.width
                let height = geometry.size.height
                let margin = AppSpacing.small
                let area = CGRect(x: margin, y: margin, width: width - 2 * margin, height: height - 29)
                let samplePage = template == .street ? 1 : 0
                let frames = template.layout(at: samplePage)
                    .frames(count: template.rhythm[samplePage], area: area, gap: AppSpacing.extraSmall)
                ZStack(alignment: .topLeading) {
                    template.style.paper
                    ForEach(Array(frames.enumerated()), id: \.offset) { index, rect in
                        let tint = template.coverColor
                        Rectangle()
                            .fill(index.isMultiple(of: 2) ? tint.opacity(0.74) : template.style.ink.opacity(0.43))
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "mountain.2")
                                    .font(.system(size: min(rect.height, rect.width) * 0.32, weight: .light))
                                    .foregroundStyle(.white.opacity(0.55))
                                    .padding(AppSpacing.extraSmall)
                            }
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
                    Capsule()
                        .fill(template.style.ink.opacity(0.43))
                        .frame(width: width * 0.26, height: 2)
                        .offset(x: margin, y: height - 12)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.white, AppInterface.accent)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .padding(AppSpacing.extraSmall)
                    }
                }
                .clipShape(.rect(cornerRadius: AppCorner.thumbnail))
                .overlay { RoundedRectangle(cornerRadius: AppCorner.thumbnail).strokeBorder(selected ? AppInterface.accent : .clear, lineWidth: 2) }
            }
            .frame(height: 92)
            .accessibilityHidden(true)
            Text(template.title).font(.subheadline.weight(selected ? .semibold : .medium))
            Text(template.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct SavedTemplateRow: View {
    let templates: [SavedBookTemplate]
    let selectedID: UUID?
    let select: (SavedBookTemplate) -> Void

    var body: some View {
        if !templates.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.small) {
                Text("我的模板").font(.subheadline.weight(.semibold))
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: AppSpacing.medium) {
                        ForEach(templates) { template in
                            let selected = selectedID == template.id
                            Button { select(template) } label: {
                                VStack(alignment: .leading, spacing: AppSpacing.extraSmall) {
                                    BookArtwork(book: template.preview, page: nil, number: 0, images: [:])
                                        .frame(width: 60)
                                        .clipShape(.rect(cornerRadius: AppCorner.thumbnail))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: AppCorner.thumbnail)
                                                .strokeBorder(selected ? AppInterface.accent : .clear, lineWidth: 2)
                                        }
                                    Text(template.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                    Text("\(template.pageCount) 页版式").font(.caption2).foregroundStyle(.secondary)
                                }
                                .frame(width: 116, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}
