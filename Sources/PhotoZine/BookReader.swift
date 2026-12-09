import SwiftUI
import UIKit

struct BookReader: View {
    let book: PhotoBook
    let store: BookStore
    @Binding var pageIndex: Int
    let showsPageSelection: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var target: Int?
    @State private var progress: CGFloat = 0
    @State private var animating = false
    @State private var pages: [Int: CGImage] = [:]

    private var spreads: [ReadingPages] { ReadingPages.spreads(for: Array(0...book.pages.count)) }
    private var visibleIndex: Int {
        spreads.firstIndex { $0.left == pageIndex || $0.right == pageIndex } ?? 0
    }

    var body: some View {
        GeometryReader { geometry in
            let next = target.flatMap { spreads.indices.contains($0) ? spreadImage($0) : nil }
            let bottomInset = AppInterface.minimumTouchSize + AppSpacing.medium
            let bookSize = CGSize(width: geometry.size.width, height: max(0, geometry.size.height - bottomInset))
            let frame = BookScene.pageFrame(in: bookSize)
            let spread = spreads[visibleIndex]
            let highlightsLeftPage: Bool? = showsPageSelection && next == nil && !spread.closed
                ? spread.left == pageIndex : nil
            ZStack(alignment: .bottom) {
                ReadingCanvas(from: spreadImage(visibleIndex), to: next, progress: progress,
                              direction: (target ?? visibleIndex) < visibleIndex ? -1 : 1,
                              surface: book.readingSurface ?? .limestone, deskColor: book.design?.deskColor,
                              bottomInset: bottomInset,
                              highlightsLeftPage: highlightsLeftPage)
                    .contentShape(Rectangle())
                    .gesture(drag(width: geometry.size.width))
                    .simultaneousGesture(SpatialTapGesture().onEnded { touch in
                        selectLeaf(at: touch.location, frame: frame)
                    })
                    .accessibilityLabel("照片书预览")
                    .accessibilityValue(visibleIndex == 0 ? "封面" : "第 \(visibleIndex) 跨页")
                    .accessibilityAdjustableAction { direction in
                        if direction == .increment { move(1) }
                        if direction == .decrement { move(-1) }
                    }

                pagination
                    .padding(.bottom, AppSpacing.medium)
            }
            .clipShape(.rect(cornerRadius: AppCorner.reader))
        }
        .onAppear { prepare() }
        .onChange(of: visibleIndex) { _, _ in
            target = nil
            progress = 0
            animating = false
            prepare()
        }
        .onChange(of: book) { previous, _ in prepare(previous: previous) }
    }

    private var pagination: some View {
        HStack(spacing: AppSpacing.extraSmall) {
            pageButton("上一跨页", icon: "chevron.left", delta: -1)
            Text(pageIndex == 0 ? "封面" : "第 \(pageIndex) 页 · \(visibleIndex)/\(spreads.count - 1)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, AppSpacing.extraSmall)
                .frame(minWidth: 92)
                .contentTransition(.identity)
            pageButton("下一跨页", icon: "chevron.right", delta: 1)
        }
        .padding(.horizontal, AppSpacing.extraSmall)
        .foregroundStyle(.primary)
        .navigationGlass(in: Capsule(), interactive: true)
        .environment(\.colorScheme, usesDarkPager ? .dark : .light)
    }

    private var usesDarkPager: Bool {
        book.design?.deskColor?.usesLightInk ?? ((book.readingSurface ?? .limestone) != .limestone)
    }

    private func selectLeaf(at point: CGPoint, frame: CGRect) {
        guard showsPageSelection, target == nil, visibleIndex > 0 else { return }
        let leftFrame = frame.offsetBy(dx: -frame.width, dy: 0)
        let spread = spreads[visibleIndex]
        if leftFrame.contains(point), let index = spread.left { pageIndex = index }
        if frame.contains(point), let index = spread.right { pageIndex = index }
    }

    private func pageButton(_ title: String, icon: String, delta: Int) -> some View {
        Button { move(delta) } label: {
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly)
                .frame(width: AppInterface.minimumTouchSize, height: AppInterface.minimumTouchSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!spreads.indices.contains(visibleIndex + delta) || animating)
        .opacity(spreads.indices.contains(visibleIndex + delta) ? 1 : 0.36)
    }

    private func spreadImage(_ index: Int) -> ReadingSpread {
        let spread = spreads[index]
        return ReadingSpread(left: spread.left.flatMap { pages[$0] },
                             right: spread.right.flatMap { pages[$0] }, closed: spread.closed)
    }

    private func prepare(previous: PhotoBook? = nil) {
        let range = max(0, visibleIndex - 1)...min(spreads.count - 1, visibleIndex + 1)
        let needed = Set(range.flatMap { [spreads[$0].left, spreads[$0].right].compactMap { $0 } })
        var loaded = pages.filter { needed.contains($0.key) }
        for page in needed {
            guard loaded[page] == nil || needsRedraw(page, previous: previous) else { continue }
            let width: CGFloat = 660
            let renderer = ImageRenderer(content: store.artwork(book, index: page)
                .frame(width: width, height: width / BookArtwork.ratio)
                .environment(\.colorScheme, .light))
            renderer.isOpaque = true
            loaded[page] = renderer.cgImage
        }
        pages = loaded
    }

    private func needsRedraw(_ page: Int, previous: PhotoBook?) -> Bool {
        guard let previous else { return false }
        if previous.style != book.style { return true }
        if page == 0 {
            return previous.cover != book.cover || previous.title != book.title
                || previous.subtitle != book.subtitle || previous.template != book.template
                || previous.design?.coverColor != book.design?.coverColor
                || previous.appearance.title != book.appearance.title
                || previous.appearance.subtitle != book.appearance.subtitle
        }
        let offset = page - 1
        return !previous.pages.indices.contains(offset) || previous.pages[offset] != book.pages[offset]
            || previous.design?.paperColor != book.design?.paperColor
            || previous.design?.inkColor != book.design?.inkColor
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                guard !animating, !reduceMotion,
                      abs(value.translation.width) > abs(value.translation.height) else { return }
                let delta = value.translation.width < 0 ? 1 : -1
                let next = visibleIndex + delta
                guard spreads.indices.contains(next), target == nil || target == next else { return }
                target = next
                progress = min(0.98, abs(value.translation.width) / (width * 0.67))
            }
            .onEnded { value in
                guard !animating, abs(value.translation.width) > abs(value.translation.height) else {
                    if target != nil, !animating { settle(commit: false) }
                    return
                }
                let delta = value.translation.width < 0 ? 1 : -1
                if reduceMotion {
                    if abs(value.translation.width) > 40 { move(delta) }
                    return
                }
                let projected = CGFloat(delta) * -value.predictedEndTranslation.width
                settle(commit: progress > 0.28 || projected > width * 0.44)
            }
    }

    private func move(_ delta: Int) {
        let next = visibleIndex + delta
        guard spreads.indices.contains(next), !animating, target == nil else { return }
        if reduceMotion {
            selectSpread(next)
            return
        }
        target = next
        settle(commit: true)
    }

    private func settle(commit: Bool) {
        guard let next = target else { return }
        animating = true
        let distance = commit ? 1 - progress : progress
        withAnimation(.timingCurve(0.22, 0.70, 0.24, 1, duration: 0.22 + distance * 0.36)) {
            progress = commit ? 1 : 0
        } completion: {
            guard target == next else { return }
            if commit, spreads.indices.contains(next) { selectSpread(next) }
            target = nil
            progress = 0
            animating = false
            prepare()
        }
    }

    private func selectSpread(_ index: Int) {
        let spread = spreads[index]
        if let page = spread.right ?? spread.left { pageIndex = page }
    }

}

private struct ReadingCanvas: View, Animatable {
    let from: ReadingSpread
    let to: ReadingSpread?
    var progress: CGFloat
    let direction: Int
    let surface: ReadingSurface
    let deskColor: BookColor?
    let bottomInset: CGFloat
    let highlightsLeftPage: Bool?

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas(opaque: true, colorMode: .nonLinear) { context, size in
            context.withCGContext { cgContext in
                BookScene.draw(in: cgContext, size: size, from: from, to: to,
                               progress: progress, direction: direction, surface: surface,
                               deskColor: deskColor, bottomInset: bottomInset)
            }
            if let highlightsLeftPage {
                let viewport = CGSize(width: size.width, height: max(0, size.height - bottomInset))
                let right = BookScene.pageFrame(in: viewport)
                let selected = highlightsLeftPage ? right.offsetBy(dx: -right.width, dy: 0) : right
                context.stroke(Path(selected.insetBy(dx: 0.75, dy: 0.75)),
                               with: .color(AppInterface.accent), lineWidth: 1.5)
            }
        }
    }
}
