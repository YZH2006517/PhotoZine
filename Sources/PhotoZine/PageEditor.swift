import SwiftUI
import PhotosUI

private enum StudioTool: String, CaseIterable, Identifiable {
    case cover = "封面"
    case pages = "页面"
    case layout = "排版"
    case surface = "台面"
    case export = "导出"

    var id: Self { self }

    var icon: String {
        switch self {
        case .cover: "book.closed"
        case .pages: "rectangle.on.rectangle"
        case .layout: "rectangle.split.2x2"
        case .surface: "circle.lefthalf.filled"
        case .export: "square.and.arrow.up"
        }
    }

    var preferredHeight: CGFloat {
        switch self {
        case .surface: 224
        case .pages: 224
        case .export: 272
        case .cover, .layout: 312
        }
    }
}

struct StudioView: View {
    let store: BookStore
    @State private var book: PhotoBook
    @State private var lastSaved: PhotoBook
    @State private var namingTemplate = false
    @State private var templateName = ""
    @State private var templateSaved = false
    @State private var tool: StudioTool?
    @State private var selectedPage: UUID?
    @State private var selectedPhoto: UUID?
    @State private var adjustsCover = false
    @State private var exporting = false
    @State private var pendingDelete: UUID?
    @State private var error: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @Namespace private var toolSelection

    init(book: PhotoBook, store: BookStore) {
        _book = State(initialValue: book)
        _lastSaved = State(initialValue: book)
        self.store = store
    }

    private var pageIndex: Int {
        selectedPage.flatMap { id in book.pages.firstIndex { $0.id == id }.map { $0 + 1 } } ?? 0
    }

    var body: some View {
        GeometryReader { geometry in
            let available = geometry.size.height
            let expanded = tool.map { min($0.preferredHeight, available * 0.45) } ?? 0
            VStack(spacing: AppSpacing.small) {
                BookReader(book: book, store: store, pageIndex: Binding(
                    get: { pageIndex }, set: { readPage($0) }
                ), showsPageSelection: tool == .pages || tool == .layout)
                    .padding(.horizontal, AppSpacing.large)
                    .padding(.top, AppSpacing.small)
                    .frame(maxWidth: AppInterface.readerWidth, maxHeight: .infinity)
                    .frame(maxWidth: .infinity)

                if let tool {
                    detailPanel(tool)
                        .frame(height: expanded)
                        .transition(.opacity)
                }
                toolbar
            }
            .padding(.bottom, AppSpacing.extraSmall)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AppInterface.background.ignoresSafeArea(.container))
        .navigationTitle(book.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(exporting)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("存为模板", systemImage: "bookmark") {
                    templateName = book.displayTitle
                    namingTemplate = true
                }
                .disabled(exporting)
            }
        }
        .task(id: book) {
            do {
                try await Task.sleep(for: .milliseconds(180))
                saveBookIfNeeded()
            } catch { }
        }
        .onDisappear { saveBookIfNeeded() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveBookIfNeeded() }
        }
        .alert("存为模板", isPresented: $namingTemplate) {
            TextField("模板名称", text: $templateName)
            Button("取消", role: .cancel) {}
            Button("保存", action: saveTemplate)
                .disabled(templateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("保存配色和图文版式，可在新建照片书时选择。")
        }
        .alert("已保存到我的模板", isPresented: $templateSaved) {
            Button("好", role: .cancel) {}
        }
        .confirmationDialog("移除这页？", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible) {
            if let id = pendingDelete {
                Button("移除页面", role: .destructive) { deletePage(id) }
            }
        }
        .bookError($error)
    }

    private func saveBookIfNeeded() {
        guard book != lastSaved else { return }
        do {
            try store.save(book)
            lastSaved = book
        } catch { self.error = "无法保存修改。\n" + error.localizedDescription }
    }

    private func saveTemplate() {
        let name = templateName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            try store.saveTemplate(named: name, from: book)
            templateSaved = true
        } catch {
            self.error = store.templateLoadError ?? "无法保存模板。\n" + error.localizedDescription
        }
    }

    private var toolbar: some View {
        HStack(spacing: AppSpacing.extraSmall) {
            ForEach(StudioTool.allCases) { item in
                let active = tool == item
                Button {
                    setTool(active ? nil : item)
                } label: {
                    VStack(spacing: AppSpacing.extraSmall) {
                        Image(systemName: item.icon)
                            .font(.body.weight(active ? .semibold : .regular))
                        Text(item.rawValue)
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .padding(.vertical, AppSpacing.small)
                    .frame(maxWidth: .infinity, minHeight: AppInterface.minimumTouchSize)
                    .foregroundStyle(active ? AppInterface.accent : Color.primary)
                    .background {
                        if active {
                            Capsule()
                                .fill(AppInterface.accent.opacity(0.13))
                                .matchedGeometryEffect(id: "selectedTool", in: toolSelection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityHint(active ? "收起编辑面板" : "展开编辑面板")
                .disabled(exporting)
            }
        }
        .padding(AppSpacing.extraSmall)
        .navigationGlass(in: Capsule(), interactive: true)
        .frame(maxWidth: AppInterface.toolsWidth)
        .padding(.horizontal, AppSpacing.large)
        .frame(maxWidth: .infinity)
    }

    private func detailPanel(_ item: StudioTool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: AppSpacing.small) {
                if selectedPhoto != nil || adjustsCover {
                    Button {
                        selectedPhoto = nil
                        adjustsCover = false
                    } label: {
                        Image(systemName: "chevron.left")
                            .frame(width: AppInterface.minimumTouchSize, height: AppInterface.minimumTouchSize)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回编辑选项")
                }
                Text(panelTitle(item)).font(.headline)
                    .lineLimit(1)
                Spacer(minLength: AppSpacing.extraSmall)
                Button {
                    setTool(nil)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: AppInterface.minimumTouchSize, height: AppInterface.minimumTouchSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起编辑面板")
                .disabled(exporting)
            }
            .padding(.leading, AppSpacing.large)
            .padding(.trailing, AppSpacing.extraSmall)
            Divider()
            ScrollView {
                panelContent(item)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AppSpacing.large)
            }
            .id(PanelPosition(tool: item, photo: selectedPhoto, coverPhoto: adjustsCover))
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.top)
        }
        .background(AppInterface.panel, in: RoundedRectangle(cornerRadius: AppCorner.panel))
        .clipShape(.rect(cornerRadius: AppCorner.panel))
        .overlay {
            RoundedRectangle(cornerRadius: AppCorner.panel)
                .strokeBorder(AppInterface.separator.opacity(0.30))
                .allowsHitTesting(false)
        }
        .frame(maxWidth: AppInterface.toolsWidth)
        .padding(.horizontal, AppSpacing.large)
        .frame(maxWidth: .infinity)
    }

    private struct PanelPosition: Hashable {
        let tool: StudioTool
        let photo: UUID?
        let coverPhoto: Bool
    }

    private func panelTitle(_ item: StudioTool) -> String {
        if selectedPhoto != nil || adjustsCover { return "调整照片" }
        switch item {
        case .cover: return "编辑封面"
        case .pages: return "管理页面"
        case .layout: return pageIndex == 0 ? "内页排版" : "第 \(pageIndex) 页排版"
        case .surface: return "阅读台面"
        case .export: return "导出照片书"
        }
    }

    @ViewBuilder private func panelContent(_ item: StudioTool) -> some View {
        switch item {
        case .cover:
            if adjustsCover, let photo = book.cover {
                PhotoControls(photo: photo, store: store) { book.cover = $0 }
            } else {
                CoverControls(book: $book, store: store) { adjustsCover = true }
            }
        case .pages:
            pageBrowser
        case .layout:
            if let id = selectedPage, let page = binding(for: id) {
                if let photoID = selectedPhoto, let photo = page.wrappedValue.photos.first(where: { $0.id == photoID }) {
                    PhotoControls(photo: photo, store: store, update: { changePhoto($0, replacing: photoID, on: id) })
                } else {
                    PageControls(page: page, book: book, store: store, selectPhoto: { selectedPhoto = $0 })
                }
            } else {
                Button("新增空白页", systemImage: "plus") { addPage() }
                    .buttonStyle(.bordered)
            }
        case .surface:
            surfaceChoices
        case .export:
            ExportView(book: book, store: store, exporting: $exporting)
        }
    }

    private var pageBrowser: some View {
        VStack(alignment: .leading, spacing: AppSpacing.medium) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: AppSpacing.small) {
                        ForEach(0...book.pages.count, id: \.self) { index in
                            Button { selectPage(index) } label: {
                                VStack(spacing: AppSpacing.extraSmall) {
                                    store.artwork(book, index: index).frame(width: 44)
                                        .clipShape(.rect(cornerRadius: AppCorner.thumbnail))
                                    Text(index == 0 ? "封面" : "\(index)")
                                        .font(.caption2.monospacedDigit())
                                }
                                .padding(AppSpacing.extraSmall)
                                .background(index == pageIndex ? AppInterface.accent.opacity(0.12) : .clear,
                                            in: RoundedRectangle(cornerRadius: AppCorner.control))
                                .overlay { RoundedRectangle(cornerRadius: AppCorner.control).strokeBorder(
                                    index == pageIndex ? AppInterface.accent.opacity(0.55) : .clear
                                ) }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(index == 0 ? "封面" : "第 \(index) 页")
                            .accessibilityAddTraits(index == pageIndex ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onAppear { scroll.scrollTo(pageIndex, anchor: .center) }
                .onChange(of: pageIndex) { _, current in scroll.scrollTo(current, anchor: .center) }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppSpacing.small) { pageActions }
                VStack(alignment: .leading, spacing: AppSpacing.extraSmall) { pageActions }
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder private var pageActions: some View {
        Button("新增", systemImage: "plus") { addPage() }
        if let selectedPage {
            Button("排版", systemImage: "rectangle.split.2x2") { setTool(.layout) }
            Menu {
                Button("前移一页", systemImage: "arrow.left") { movePage(-1) }
                    .disabled(pageIndex <= 1)
                Button("后移一页", systemImage: "arrow.right") { movePage(1) }
                    .disabled(pageIndex >= book.pages.count)
                Button("移除页面", systemImage: "trash", role: .destructive) { pendingDelete = selectedPage }
            } label: {
                Label("更多", systemImage: "ellipsis")
            }
        } else {
            Button("封面", systemImage: "pencil") { setTool(.cover) }
        }
    }

    private var surfaceChoices: some View {
        VStack(spacing: AppSpacing.small) {
            HStack(spacing: AppSpacing.small) {
                ForEach(ReadingSurface.allCases) { surface in
                    let active = book.design?.deskColor == nil && (book.readingSurface ?? .limestone) == surface
                    let color = surface.colors
                    Button {
                        book.readingSurface = surface
                        book.appearance.deskColor = nil
                    } label: {
                        VStack(spacing: AppSpacing.small) {
                            RoundedRectangle(cornerRadius: AppCorner.thumbnail)
                                .fill(.linearGradient(colors: [Color(cgColor: color.light), Color(cgColor: color.dark)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(height: 32)
                                .overlay(alignment: .trailing) {
                                    if active {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.white)
                                            .padding(.trailing, AppSpacing.small)
                                    }
                                }
                            Text(surface.title).font(.caption.weight(active ? .semibold : .regular))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(AppSpacing.extraSmall)
                        .background(active ? AppInterface.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: AppCorner.control))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            ArtworkColorPicker(title: "自定义台面", value: $book.appearance.deskColor,
                               defaultColor: Color(cgColor: (book.readingSurface ?? .limestone).colors.light))
        }
    }

    private func setTool(_ next: StudioTool?) {
        guard !exporting else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            selectedPhoto = nil
            adjustsCover = false
            if next == .cover { selectPage(0) }
            if next == .layout, pageIndex == 0, !book.pages.isEmpty { selectPage(1) }
            tool = next
        }
    }

    private func readPage(_ index: Int) {
        selectPage(index)
        if tool == .cover, index > 0 { tool = .pages }
        if tool == .layout, index == 0 { tool = .cover }
    }

    private func selectPage(_ index: Int) {
        let id = index > 0 && book.pages.indices.contains(index - 1) ? book.pages[index - 1].id : nil
        if id != selectedPage {
            selectedPage = id
            selectedPhoto = nil
            adjustsCover = false
        }
    }

    private func addPage() {
        let page = BookPage(layout: book.template?.layout(at: book.pages.count) ?? .grid)
        book.pages.append(page)
        selectPage(book.pages.count)
    }

    private func movePage(_ distance: Int) {
        let index = pageIndex - 1
        guard book.pages.indices.contains(index), book.pages.indices.contains(index + distance) else { return }
        book.pages.swapAt(index, index + distance)
    }

    private func deletePage(_ id: UUID) {
        guard let index = book.pages.firstIndex(where: { $0.id == id }) else { return }
        book.pages.remove(at: index)
        if selectedPage == id { selectPage(min(index + 1, book.pages.count)) }
    }

    private func binding(for id: UUID) -> Binding<BookPage>? {
        guard let original = book.pages.first(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { book.pages.first(where: { $0.id == id }) ?? original },
            set: { value in
                if let index = book.pages.firstIndex(where: { $0.id == id }) { book.pages[index] = value }
            }
        )
    }

    private func changePhoto(_ photo: BookPhoto, replacing photoID: UUID, on pageID: UUID) {
        guard let page = book.pages.firstIndex(where: { $0.id == pageID }),
              let position = book.pages[page].photos.firstIndex(where: { $0.id == photoID }) else { return }
        book.pages[page].photos[position] = photo
        if selectedPhoto == photoID { selectedPhoto = photo.id }
    }
}

private struct CoverControls: View {
    @Binding var book: PhotoBook
    let store: BookStore
    let adjustPhoto: () -> Void
    @State private var selection: PhotosPickerItem?
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.medium) {
            TextField("照片书名称", text: $book.title)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("书名")
            TextField("副标题或作者", text: $book.subtitle)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("副标题或作者")
            ViewThatFits(in: .horizontal) {
                HStack { photoActions }
                VStack(alignment: .leading) { photoActions }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(importing)
            if importing { ProgressView("正在导入") }
            ArtworkColorPicker(title: "封面颜色", value: $book.appearance.coverColor,
                               defaultColor: book.coverPaper)
            DisclosureGroup("标题样式") {
                ArtworkTextControls(appearance: $book.appearance.title, defaultInk: book.coverInk)
                    .padding(.top, AppSpacing.small)
            }
            DisclosureGroup("副标题样式") {
                ArtworkTextControls(appearance: $book.appearance.subtitle, defaultInk: book.coverInk)
                    .padding(.top, AppSpacing.small)
            }
            DisclosureGroup("全书配色") {
                VStack(spacing: AppSpacing.small) {
                    ArtworkColorPicker(title: "内页纸色", value: $book.appearance.paperColor,
                                       defaultColor: book.style.paper)
                    ArtworkColorPicker(title: "内页文字颜色", value: $book.appearance.inkColor,
                                       defaultColor: book.design?.paperColor?.contrastInk ?? book.style.ink)
                }
                .padding(.top, AppSpacing.small)
            }
            SavedTemplateRow(templates: store.savedTemplates, selectedID: book.savedTemplateID) {
                $0.apply(to: &book)
            }
            LabeledContent("全书纸色") {
                Picker("全书纸色", selection: $book.style) {
                    ForEach(BookStyle.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            Text("全书模板").font(.subheadline.weight(.semibold))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: AppSpacing.small) {
                    ForEach(BookTemplate.allCases) { template in
                        let selected = book.savedTemplateID == nil && book.template == template
                        Button { book.applyTemplate(template) } label: {
                            TemplateCard(template: template, selected: selected)
                                .frame(width: 116)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: selection) {
            guard let selection, !importing else { return }
            importing = true
            Task {
                let result = await store.importPhotos([selection])
                if let photo = result.photos.first { book.cover = book.cover?.replacingImage(with: photo) ?? photo }
                else { error = BookError.unreadableImage.localizedDescription }
                self.selection = nil
                importing = false
            }
        }
        .bookError($error)
    }

    @ViewBuilder private var photoActions: some View {
        PhotosPicker(selection: $selection, matching: .images) {
            Label(book.cover == nil ? "选择封面照片" : "更换照片", systemImage: "photo")
        }
        if book.cover != nil {
            Button("调整图片", systemImage: "slider.horizontal.3", action: adjustPhoto)
            Button("移除", systemImage: "xmark", role: .destructive) { book.cover = nil }
        }
    }
}

private struct PageControls: View {
    @Binding var page: BookPage
    let book: PhotoBook
    let store: BookStore
    let selectPhoto: (UUID) -> Void
    @State private var selection: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.medium) {
            Picker("照片排版", selection: $page.layout) {
                ForEach(PageLayout.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            LabeledContent("纸色") {
                Picker("纸色", selection: $page.paper) {
                    Text("跟随全书").tag(BookStyle?.none)
                    ForEach(BookStyle.allCases) { Text($0.title).tag(Optional($0)) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            ArtworkColorPicker(title: "本页颜色", value: $page.appearance.paperColor,
                               defaultColor: book.paper(for: page))
            TextField("添加图注", text: $page.caption, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
            DisclosureGroup("图注样式") {
                ArtworkTextControls(appearance: $page.appearance.caption, defaultInk: book.ink(for: page))
                    .padding(.top, AppSpacing.small)
            }
            HStack {
                Text("照片 \(page.photos.count) / 9").font(.caption.weight(.medium))
                Spacer()
                if page.photos.count < 9 {
                    PhotosPicker(selection: $selection, maxSelectionCount: 9 - page.photos.count,
                                 selectionBehavior: .ordered, matching: .images) {
                        Label("添加照片", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(importing)
                }
            }
            if importing { ProgressView("正在导入") }
            if !page.photos.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: AppSpacing.small) {
                        ForEach(Array(page.photos.enumerated()), id: \.element.id) { index, photo in
                            Button { selectPhoto(photo.id) } label: {
                                Group {
                                    if let image = store.thumbnail(photo.imageID) {
                                        Image(uiImage: image).resizable().scaledToFill()
                                    } else {
                                        Color.secondary.opacity(0.14)
                                    }
                                }
                                .frame(width: 48, height: 48)
                                .clipShape(.rect(cornerRadius: AppCorner.thumbnail))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("调整第 \(index + 1) 张照片")
                            .contextMenu {
                                Button("前移", systemImage: "arrow.left") { move(photo.id, by: -1) }
                                    .disabled(index == 0)
                                Button("后移", systemImage: "arrow.right") { move(photo.id, by: 1) }
                                    .disabled(index == page.photos.count - 1)
                                Button("移除照片", systemImage: "trash", role: .destructive) {
                                    page.photos.removeAll { $0.id == photo.id }
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .onChange(of: selection) {
            guard !selection.isEmpty, !importing else { return }
            importing = true
            Task {
                let result = await store.importPhotos(selection)
                page.photos.append(contentsOf: result.photos.prefix(max(0, 9 - page.photos.count)))
                selection = []
                importing = false
                if result.failed > 0 { error = "有 \(result.failed) 张照片未能读取。" }
            }
        }
        .bookError($error)
    }

    private func move(_ id: UUID, by distance: Int) {
        guard let index = page.photos.firstIndex(where: { $0.id == id }),
              page.photos.indices.contains(index + distance) else { return }
        page.photos.swapAt(index, index + distance)
    }
}

private struct PhotoControls: View {
    let photo: BookPhoto
    let store: BookStore
    let update: (BookPhoto) -> Void
    @State private var selection: PhotosPickerItem?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            ArtworkPlacementControls(placement: value(\.appearance.placement))
            DisclosureGroup("相框与不透明度") {
                VStack(spacing: AppSpacing.small) {
                    Picker("相框", selection: value(\.appearance.finish)) {
                        ForEach(PhotoFinish.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    DesignSlider(title: "不透明度", value: value(\.appearance.opacity), range: 0.1...1)
                }
                .padding(.top, AppSpacing.small)
            }
            DisclosureGroup("框内裁切") {
                VStack(spacing: AppSpacing.small) {
                    DesignSlider(title: "缩放", value: value(\.zoom), range: 1...3)
                    DesignSlider(title: "水平位置", value: value(\.horizontal), range: -1...1)
                    DesignSlider(title: "垂直位置", value: value(\.vertical), range: -1...1)
                    DesignSlider(title: "旋转", value: value(\.rotation), range: -180...180, unit: "°")
                    Button("重置裁切", action: resetCrop).font(.footnote)
                }
                .padding(.top, AppSpacing.small)
            }
            ViewThatFits(in: .horizontal) {
                HStack { photoActions }
                VStack(alignment: .leading) { photoActions }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(working)
            if working { ProgressView("正在处理") }
        }
        .disabled(working)
        .onChange(of: selection) {
            guard let selection, !working else { return }
            working = true
            Task {
                defer { self.selection = nil; working = false }
                let result = await store.importPhotos([selection])
                if let replacement = result.photos.first { update(photo.replacingImage(with: replacement)) }
                else { error = BookError.unreadableImage.localizedDescription }
            }
        }
        .bookError($error)
    }

    @ViewBuilder private var photoActions: some View {
        PhotosPicker(selection: $selection, matching: .images) {
            Label("替换", systemImage: "photo")
        }
        if photo.cutout == nil {
            Button("提取主体", systemImage: "scissors") {
                working = true
                Task {
                    defer { working = false }
                    do {
                        var masked = photo
                        masked.cutout = try await store.makeCutout(photo.id)
                        update(masked)
                    } catch { self.error = error.localizedDescription }
                }
            }
        } else {
            Button("恢复原图") {
                var restored = photo
                restored.cutout = nil
                update(restored)
            }
        }
    }

    private func resetCrop() {
        var reset = photo
        reset.zoom = 1
        reset.horizontal = 0
        reset.vertical = 0
        reset.rotation = 0
        update(reset)
    }

    private func value<Value>(_ keyPath: WritableKeyPath<BookPhoto, Value>) -> Binding<Value> {
        Binding(
            get: { photo[keyPath: keyPath] },
            set: { position in
                var adjusted = photo
                adjusted[keyPath: keyPath] = position
                update(adjusted)
            }
        )
    }
}
