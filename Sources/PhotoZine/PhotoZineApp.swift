import SwiftUI
import PhotosUI

@main
struct PhotoZineApp: App {
    @State private var store = BookStore()

    var body: some Scene {
        WindowGroup {
            LibraryView(store: store)
                .tint(AppInterface.accent)
        }
    }
}

private struct LibraryView: View {
    let store: BookStore
    @State private var route: [UUID] = []
    @State private var creating = false
    @State private var removing: PhotoBook?
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $route) {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.extraLarge) {
                    if let loadError = store.loadError {
                        ContentUnavailableView("书库暂时不可用", systemImage: "externaldrive.badge.exclamationmark",
                                               description: Text(loadError))
                    } else if store.books.isEmpty {
                        emptyLibrary
                    } else {
                        Text("\(store.books.count) 本照片书")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        books
                    }
                }
                .frame(maxWidth: AppInterface.readerWidth)
                .padding(.horizontal, AppSpacing.large)
                .padding(.top, AppSpacing.small)
                .padding(.bottom, AppSpacing.section)
                .frame(maxWidth: .infinity)
            }
            .background(AppInterface.background.ignoresSafeArea())
            .navigationTitle("我的书架")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("一键成册", systemImage: "plus") { creating = true }
                        .labelStyle(.iconOnly)
                        .disabled(store.loadError != nil)
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let book = store.books.first(where: { $0.id == id }) {
                    StudioView(book: book, store: store)
                }
            }
            .sheet(isPresented: $creating) {
                CreateBookView(store: store) { book in
                    creating = false
                    route.append(book.id)
                }
            }
            .confirmationDialog("从书库移除这本书？", isPresented: Binding(
                get: { removing != nil },
                set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible) {
                if let removing {
                    Button("移除《\(removing.displayTitle)》", role: .destructive) {
                        do { try store.remove(removing.id) }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
            .bookError($error)
        }
    }

    private var emptyLibrary: some View {
        ContentUnavailableView {
            Label("书架是空的", systemImage: "books.vertical")
        } actions: {
            Button("一键成册", systemImage: "plus") { creating = true }
                .prominentActionStyle()
                .controlSize(.large)
        }
        .frame(minHeight: 280)
    }

    private var books: some View {
        let layout = ShelfLayout(spacing: AppSpacing.extraLarge)
        return layout {
            ForEach(store.books) { book in
                NavigationLink(value: book.id) {
                    store.artwork(book, index: 0)
                        .overlay(alignment: .leading) {
                            LinearGradient(colors: [.black.opacity(0.22), .white.opacity(0.19), .clear],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: 9)
                        }
                        .clipShape(.rect(topLeadingRadius: 1, bottomLeadingRadius: 1,
                                         bottomTrailingRadius: 3, topTrailingRadius: 3))
                        .shadow(color: .black.opacity(0.22), radius: 5, x: 3, y: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(book.displayTitle)，\(book.pages.count) 页")
                .contextMenu {
                    Button("从书架移除", systemImage: "trash", role: .destructive) { removing = book }
                }
            }
        }
        .background(alignment: .topLeading) {
            GeometryReader { space in
                let sizing = layout.metrics(space.size.width, count: store.books.count)
                ForEach(0..<sizing.rows, id: \.self) { row in
                    ShelfBoard()
                        .offset(y: sizing.height + CGFloat(row) * (sizing.height + layout.rack + layout.spacing))
                }
            }
            .allowsHitTesting(false)
        }
    }

}

private struct CreateBookView: View {
    let store: BookStore
    let onCreate: (PhotoBook) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var template = BookTemplate.gallery
    @State private var savedTemplate: SavedBookTemplate?
    @State private var selection: [PhotosPickerItem] = []
    @State private var creating = false
    @State private var error: String?
    @State private var partial: PhotoBook?
    @State private var failed = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.large) {
                    TextField("照片书名称", text: $title)
                        .textFieldStyle(.roundedBorder)
                    SavedTemplateRow(templates: store.savedTemplates, selectedID: savedTemplate?.id) {
                        savedTemplate = $0
                    }
                    Text("排版模板").font(.headline)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: AppSpacing.medium) {
                            ForEach(BookTemplate.allCases) { candidate in
                                let selected = savedTemplate == nil && template == candidate
                                Button {
                                    template = candidate
                                    savedTemplate = nil
                                } label: {
                                    TemplateCard(template: candidate, selected: selected)
                                        .frame(width: 130)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, AppSpacing.extraSmall)
                    }
                    .scrollIndicators(.hidden)
                    PhotosPicker(selection: $selection, maxSelectionCount: 200,
                                 selectionBehavior: .ordered, matching: .images) {
                        Label(selection.isEmpty ? "从相册选图" : "已选 \(selection.count) 张，重新选择",
                              systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity, minHeight: AppInterface.minimumTouchSize)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    Button {
                        Task { await create() }
                    } label: {
                        Group {
                            if creating { ProgressView().tint(.white) }
                            else { Text(selection.isEmpty ? "创建空白书" : "一键成册") }
                        }
                        .frame(maxWidth: .infinity, minHeight: AppInterface.minimumTouchSize)
                    }
                    .prominentActionStyle()
                    .controlSize(.large)
                }
                .disabled(creating)
                .frame(maxWidth: 570)
                .padding(AppSpacing.extraLarge)
                .frame(maxWidth: .infinity)
            }
            .background(AppInterface.background.ignoresSafeArea())
            .navigationTitle("一键成册")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(creating)
                }
            }
            .interactiveDismissDisabled(creating)
            .bookError($error)
            .alert("有 \(failed) 张照片未能读取", isPresented: Binding(
                get: { partial != nil },
                set: { if !$0 { partial = nil } }
            )) {
                if let book = partial {
                    Button("使用已导入照片") { finish(book) }
                }
                Button("返回重选", role: .cancel) {}
            }
        }
    }

    private func create() async {
        creating = true
        defer { creating = false }
        let result = await store.importPhotos(selection)
        let book = savedTemplate?.assemble(title: title, photos: result.photos)
            ?? PhotoBook.assembled(title: title, template: template, photos: result.photos)
        if result.failed == 0 {
            finish(book)
        } else if result.photos.isEmpty {
            error = "所选照片均未能读取。"
        } else {
            failed = result.failed
            partial = book
        }
    }

    private func finish(_ book: PhotoBook) {
        do {
            try store.save(book)
            onCreate(book)
        } catch {
            self.error = "无法保存照片书。\n" + error.localizedDescription
        }
    }
}

extension View {
    func bookError(_ message: Binding<String?>) -> some View {
        alert("无法完成操作", isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button("好", role: .cancel) { message.wrappedValue = nil }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
