import SwiftUI
import SwiftData

enum ReaderTarget {
    case highlight(Highlight)
    case bookmark(Bookmark)
}

/// Книгу открыли на цитате или закладке, чтобы посмотреть место: сохранённое место чтения не сбивается,
/// пока читатель не провёл здесь минуту активного чтения.
@MainActor
enum ReaderPosition {
    static func shouldSave(_ target: ReaderTarget?) -> Bool {
        target == nil || ReadingTracker.total >= 60
    }
}

struct ReaderRequest: Identifiable {
    let book: Book
    var target: ReaderTarget?
    var id: UUID { book.uid }
}

/// Точка входа в чтение: выбирает ридер по формату и ведёт учёт времени чтения.
struct ReaderView: View {
    let request: ReaderRequest
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// Для PDF: показывать адаптированный под экран текст (true) или исходные страницы (false).
    @State private var textMode: Bool
    @State private var reflow: EPUBManifest?
    @State private var noTextLayer = false

    private var book: Book { request.book }
    private var modeKey: String { "pdfTextMode-" + book.uid.uuidString }

    init(request: ReaderRequest) {
        self.request = request
        var preferText = UserDefaults.standard.object(forKey: "pdfTextMode-" + request.book.uid.uuidString) as? Bool ?? true
        // Цитата или закладка открываются в том режиме, в котором были созданы.
        switch request.target {
        case .highlight(let highlight): preferText = highlight.pageIndex < 0
        case .bookmark(let bookmark): preferText = bookmark.pageIndex < 0
        case nil: break
        }
        _textMode = State(initialValue: preferText)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch book.format {
                case .pdf:
                    if !FileManager.default.fileExists(atPath: book.fileURL.path) {
                        missing
                    } else if !textMode {
                        PDFReaderView(book: book, target: request.target)
                    } else if let reflow {
                        EPUBReaderView(book: book, manifest: reflow, target: request.target)
                    } else {
                        VStack(spacing: 14) {
                            ProgressView()
                            Text("Адаптирую книгу под экран…").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.screen.ignoresSafeArea())
                    }
                default:
                    // EPUB и форматы, преобразованные при импорте (FB2, TXT, DOCX…): главы в папке content.
                    if let manifest = BookImporter.loadManifest(for: book.directory), !manifest.spine.isEmpty {
                        EPUBReaderView(book: book, manifest: manifest, target: request.target)
                    } else {
                        missing
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Закрыть книгу")
                    if book.format == .pdf {
                        Button {
                            textMode.toggle()
                            UserDefaults.standard.set(textMode, forKey: modeKey)
                        } label: {
                            Image(systemName: textMode ? "doc.richtext" : "text.alignleft")
                        }
                        .accessibilityLabel(textMode ? "Показать исходные страницы PDF" : "Показать текст, адаптированный под экран")
                    }
                }
            }
        }
        .task(id: textMode) {
            guard book.format == .pdf, textMode, reflow == nil else { return }
            if let manifest = await PDFReflow.ensure(directory: book.directory, pdf: book.fileURL) {
                reflow = manifest
            } else {
                noTextLayer = true
                textMode = false
            }
        }
        .alert("Текст не найден", isPresented: $noTextLayer) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("В этом PDF нет текстового слоя — скорее всего, это скан. Книга открыта в исходном виде.")
        }
        .onAppear {
            ReadingTracker.start()
            book.lastOpenedAt = Date()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { saveReading() }
        }
        .onDisappear(perform: saveReading)
    }

    private func saveReading() {
        ReadingTracker.flush(book, context)
        context.saveOrReport()
    }

    private var missing: some View {
        EmptyStateView(symbol: "exclamationmark.triangle", title: "Файл книги не найден",
                       message: "Содержимое книги отсутствует на устройстве. Удалите книгу и импортируйте её заново.")
    }
}

/// Редактирование выделения: цвет, комментарий, избранное, удаление.
struct HighlightSheet: View {
    @Bindable var highlight: Highlight
    let onColorChange: () -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(highlight.text).font(.callout).fontDesign(.serif).lineLimit(8)
                    if !highlight.locationTitle.isEmpty {
                        Text(highlight.locationTitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Комментарий") {
                    TextField("Ваша мысль об этом фрагменте", text: $highlight.comment, axis: .vertical).lineLimit(2...8)
                }
                Section {
                    HStack(spacing: 14) {
                        ForEach(Palette.highlightKeys, id: \.self) { key in
                            Circle()
                                .fill(Color(uiColor: Palette.highlightUIColor(key)))
                                .frame(width: 30, height: 30)
                                .overlay {
                                    if highlight.colorKey == key { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
                                }
                                .onTapGesture {
                                    highlight.colorKey = key
                                    onColorChange()
                                }
                                .accessibilityLabel("Цвет \(key)")
                        }
                    }
                    Toggle("Цитата в избранном", isOn: $highlight.isFavorite)
                }
                LinksSection(owner: EntityRef(kind: .highlight, id: highlight.uid))
                Section {
                    Button("Удалить выделение", role: .destructive) {
                        dismiss()
                        onDelete()
                    }
                }
            }
            .navigationTitle("Выделение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ReaderTOCItem: Identifiable {
    let id: Int
    let title: String
    let level: Int
}

/// Оглавление, закладки и выделения книги.
struct ReaderPanel: View {
    let book: Book
    let toc: [ReaderTOCItem]
    let onTOC: (ReaderTOCItem) -> Void
    let onBookmark: (Bookmark) -> Void
    let onHighlight: (Highlight) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0

    var body: some View {
        NavigationStack {
            List {
                switch tab {
                case 0:
                    if toc.isEmpty { Text("В книге нет оглавления").foregroundStyle(.secondary) }
                    ForEach(toc) { item in
                        Button {
                            dismiss()
                            onTOC(item)
                        } label: {
                            Text(item.title.isEmpty ? "Раздел \(item.id + 1)" : item.title)
                                .font(item.level == 0 ? .body : .subheadline)
                                .padding(.leading, CGFloat(min(item.level, 4)) * 14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .tint(.primary)
                    }
                case 1:
                    if book.bookmarkList.isEmpty { Text("Закладок пока нет").foregroundStyle(.secondary) }
                    ForEach(book.bookmarkList) { bookmark in
                        Button {
                            dismiss()
                            onBookmark(bookmark)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bookmark.title)
                                Text(bookmark.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .tint(.primary)
                        .swipeActions {
                            Button("Удалить", role: .destructive) {
                                context.delete(bookmark)
                                context.saveOrReport()
                            }
                        }
                    }
                default:
                    if book.highlightList.isEmpty { Text("Выделений пока нет").foregroundStyle(.secondary) }
                    ForEach(book.highlightList) { highlight in
                        Button {
                            dismiss()
                            onHighlight(highlight)
                        } label: {
                            HighlightRow(highlight: highlight, showBook: false)
                        }
                        .tint(.primary)
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                Picker("Раздел", selection: $tab) {
                    Text("Оглавление").tag(0)
                    Text("Закладки").tag(1)
                    Text("Выделения").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle(book.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
    }
}

struct HighlightRow: View {
    let highlight: Highlight
    var showBook = true

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(uiColor: Palette.highlightUIColor(highlight.colorKey)))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(highlight.text).font(.callout).lineLimit(5).multilineTextAlignment(.leading)
                if !highlight.comment.isEmpty {
                    Label(highlight.comment, systemImage: "text.bubble").font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                }
                let source = showBook ? highlight.sourceTitle : highlight.locationTitle
                if !source.isEmpty {
                    Text(source).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if highlight.isFavorite {
                Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Обложка книги: уменьшенная картинка из файла или сгенерированная заглушка.
struct CoverView: View {
    let book: Book
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        LinearGradient(colors: [Color.accentColor.opacity(0.75), Color.accentColor.opacity(0.35)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        VStack(spacing: 6) {
                            Text(book.title).font(.caption.weight(.bold)).multilineTextAlignment(.center).lineLimit(4)
                            Text(book.author).font(.caption2).lineLimit(2).opacity(0.85)
                        }
                        .foregroundStyle(.white)
                        .padding(8)
                    }
                }
            }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: book.uid) {
            guard let url = book.coverURL else { return }
            image = ImageLoader.cached(url)
            if image == nil { image = await ImageLoader.thumbnail(at: url) }
        }
        .accessibilityLabel("Обложка: \(book.title)")
    }
}
