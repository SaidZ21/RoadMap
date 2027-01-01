import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Book.addedAt, order: .reverse) private var books: [Book]
    @Query private var highlights: [Highlight]
    @Query private var sessions: [ReadingSession]
    @State private var search = ""
    @State private var status: BookStatus?
    @State private var showImporter = false
    @State private var isImporting = false
    @State private var importErrors: [String] = []
    @State private var reading: ReaderRequest?
    @State private var showFreeSearch = false
    @State private var showTopBooks = false
    @State private var showAuthor = false
    @State private var quoteDetail: Highlight?
    @State private var deleting: Book?

    private var recentQuotes: [Highlight] {
        Array(highlights.filter(\.isFavorite).sorted { $0.createdAt > $1.createdAt }.prefix(8))
    }

    private var filtered: [Book] {
        books.filter { book in
            if let status, book.status != status { return false }
            if search.isEmpty { return true }
            return book.title.localizedCaseInsensitiveContains(search) || book.author.localizedCaseInsensitiveContains(search)
        }
    }

    private var matchingHighlights: [Highlight] {
        guard search.count >= 2 else { return [] }
        return highlights.filter {
            $0.text.localizedCaseInsensitiveContains(search) || $0.comment.localizedCaseInsensitiveContains(search)
        }
    }

    private var current: Book? {
        books.filter { $0.status == .reading && $0.lastOpenedAt != nil }
            .max { ($0.lastOpenedAt ?? .distantPast) < ($1.lastOpenedAt ?? .distantPast) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if books.isEmpty {
                    VStack(spacing: 0) {
                        EmptyStateView(symbol: "books.vertical", title: "Библиотека пуста",
                                       message: "Импортируйте книги EPUB, FB2, PDF, TXT, DOCX или RTF из приложения «Файлы» или выберите из подборки лучших книг мира.",
                                       actionTitle: "Импортировать книгу") { showImporter = true }
                        NavigationLink {
                            TopBooksView()
                        } label: {
                            Label("Топ книг мира", systemImage: "star.square.on.square")
                                .font(.headline)
                        }
                        .padding(.bottom, 40)
                    }
                } else {
                    content
                }
            }
            .background { AppBackground() }
            .navigationTitle("Библиотека")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showImporter = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Импортировать книгу")
                        .disabled(isImporting)
                }
                ToolbarItem(placement: .topBarLeading) {
                    // NavigationLink внутри Menu не открывает экран — переход через состояние.
                    Menu {
                        Button("Топ книг мира", systemImage: "star.square.on.square") { showTopBooks = true }
                        Button("Поиск бесплатных книг", systemImage: "text.magnifyingglass") { showFreeSearch = true }
                    } label: {
                        Label("Найти книгу", systemImage: "text.magnifyingglass")
                    }
                }
            }
            .overlay {
                if isImporting {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Импорт…").font(.subheadline)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: UTType.bookTypes, allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): importBooks(urls)
                case .failure(let error): importErrors = [error.localizedDescription]
                }
            }
            .alert("Не всё удалось импортировать", isPresented: Binding(get: { !importErrors.isEmpty }, set: { if !$0 { importErrors = [] } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importErrors.joined(separator: "\n"))
            }
            .confirmationDialog("Удалить «\(deleting?.title ?? "")» вместе с цитатами и закладками?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Удалить", role: .destructive) { if let deleting { DataService.delete(deleting, context) } }
            }
            .fullScreenCover(item: $reading) { ReaderView(request: $0) }
            .sheet(item: $quoteDetail) { quote in
                QuoteDetailView(highlight: quote) {
                    guard let book = quote.book else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        reading = ReaderRequest(book: book, target: .highlight(quote))
                    }
                }
            }
            .navigationDestination(isPresented: $showFreeSearch) { FreeBooksView() }
            .navigationDestination(isPresented: $showAuthor) { AuthorBooksView(author: AuthorShelf.all[0].authors[6]) }
            .navigationDestination(isPresented: $showTopBooks) { TopBooksView() }
            #if DEBUG
            .task {
                // Для автоматических скриншотов: `-startScreen topBooks` сразу открывает подборку.
                if UserDefaults.standard.string(forKey: "startScreen") == "topBooks" { showTopBooks = true }
                if UserDefaults.standard.string(forKey: "startScreen") == "author" { showAuthor = true }
            }
            .task {
                // Для автоматической проверки: `-demoSearch Чехов` сразу открывает поиск с запросом.
                if UserDefaults.standard.string(forKey: "demoSearch") != nil { showFreeSearch = true }
            }
            .task {
                // Для автоматических скриншотов: `-startBook pdf|epub` сразу открывает книгу.
                guard let format = UserDefaults.standard.string(forKey: "startBook"),
                      let book = books.first(where: { $0.formatRaw == format }) else { return }
                try? await Task.sleep(for: .milliseconds(600))
                reading = ReaderRequest(book: book)
            }
            #endif
        }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if search.isEmpty, status == nil {
                    if let book = current {
                        ContinueReadingCard(book: book) { reading = ReaderRequest(book: book) }
                    }
                    ReadingGoalCard(sessions: sessions)
                    TopBooksBanner()
                    if !recentQuotes.isEmpty { quotesCarousel }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button { status = nil } label: { Chip(title: "Все", isSelected: status == nil) }
                        ForEach(BookStatus.allCases, id: \.self) { value in
                            Button { status = status == value ? nil : value } label: {
                                Chip(title: value.title, isSelected: status == value)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 16, alignment: .top)], spacing: 22) {
                    ForEach(filtered) { book in
                        NavigationLink {
                            BookDetailView(book: book)
                        } label: {
                            BookCell(book: book)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Читать", systemImage: "book") { reading = ReaderRequest(book: book) }
                            Button("Удалить", systemImage: "trash", role: .destructive) { deleting = book }
                        }
                    }
                }
                if filtered.isEmpty {
                    Text("Книг не найдено").foregroundStyle(.secondary)
                }

                if !matchingHighlights.isEmpty {
                    SectionTitle("Найдено в выделениях")
                    VStack(spacing: 12) {
                        ForEach(matchingHighlights.prefix(30)) { highlight in
                            Button {
                                if let book = highlight.book { reading = ReaderRequest(book: book, target: .highlight(highlight)) }
                            } label: {
                                HighlightRow(highlight: highlight)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .card()
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .searchable(text: $search, prompt: "Книги, авторы, выделения")
    }

    /// Последние сохранённые цитаты — главный результат чтения — прямо в библиотеке.
    private var quotesCarousel: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Мои цитаты") {
                NavigationLink {
                    FavoritesView()
                } label: {
                    Text("Все").font(.subheadline.weight(.semibold))
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(recentQuotes) { quote in
                        Button { quoteDetail = quote } label: {
                            QuoteCard(highlight: quote, lineLimit: 5).frame(width: 290)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
        }
    }

    private func importBooks(_ urls: [URL]) {
        isImporting = true
        Task {
            var errors: [String] = []
            for url in urls {
                do {
                    try await Bookshelf.add(file: url, to: context)
                } catch {
                    errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            isImporting = false
            importErrors = errors
            if errors.isEmpty { Haptics.success() }
        }
    }
}

struct BookCell: View {
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverView(book: book)
            if book.progress > 0, book.status != .finished {
                ProgressBar(progress: book.progress, height: 3)
            }
            Text(book.title).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
            HStack(spacing: 4) {
                if book.status == .finished {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Text(book.author.isEmpty ? book.format.title : book.author).lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ContinueReadingCard: View {
    let book: Book
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                CoverView(book: book).frame(width: 72)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Продолжить чтение").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.8)).textCase(.uppercase)
                    Text(book.title).font(.title3.weight(.bold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                    if !book.author.isEmpty {
                        Text(book.author).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        ProgressBar(progress: book.progress, color: .white, height: 5)
                        Text("\(Int((book.progress * 100).rounded()))%").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
                    }
                    .padding(.top, 2)
                }
                Image(systemName: "play.fill")
                    .font(.headline)
                    .foregroundStyle(Brand.purple)
                    .frame(width: 44, height: 44)
                    .background(.white, in: Circle())
            }
            .heroCard(padding: 18)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Продолжить чтение: \(book.title)")
    }
}

struct BookDetailView: View {
    @Bindable var book: Book
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var reading: ReaderRequest?
    @State private var newNote: Note?
    @State private var confirmDelete = false

    private var readingSeconds: Int { (book.sessions ?? []).map(\.seconds).reduce(0, +) }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 16) {
                    CoverView(book: book).frame(width: 96)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(book.title).font(.title3.weight(.bold))
                        if !book.author.isEmpty { Text(book.author).foregroundStyle(.secondary) }
                        Text("\(book.format.title) · \(book.format == .pdf ? "\(book.pageCount) стр." : "\(book.pageCount) разд.")")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            ProgressBar(progress: book.progress, height: 5)
                            Text("\(Int((book.progress * 100).rounded()))%").font(.caption.monospacedDigit())
                        }
                        .padding(.top, 4)
                        if readingSeconds > 0 {
                            Label(durationText(seconds: readingSeconds), systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
                Button {
                    reading = ReaderRequest(book: book)
                } label: {
                    Label(book.progress > 0 && book.status != .finished ? "Продолжить чтение" : "Читать", systemImage: "book")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .listRowSeparator(.hidden)
            }

            Section("О книге") {
                TextField("Название", text: $book.title)
                TextField("Автор", text: $book.author)
                Picker("Статус", selection: $book.status) {
                    ForEach(BookStatus.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if let started = book.startedAt {
                    LabeledContent("Начата", value: started.formatted(date: .abbreviated, time: .omitted))
                }
                if let finished = book.finishedAt {
                    LabeledContent("Прочитана", value: finished.formatted(date: .abbreviated, time: .omitted))
                }
            }

            if let manifest = BookImporter.loadManifest(for: book.directory), manifest.spine.count > 1 {
                let log = ReadingLog.load(book.directory)
                Section {
                    ForEach(Array(manifest.spine.indices), id: \.self) { index in
                        let fraction = log.chapter(index).fraction
                        let title = manifest.title(forSpine: index)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(title.isEmpty ? "Раздел \(index + 1)" : title).font(.subheadline).lineLimit(1)
                                Spacer()
                                if fraction >= 0.9 {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.sage)
                                } else if index < book.spineIndex {
                                    Text("пролистано").font(.caption2).foregroundStyle(.orange)
                                } else {
                                    Text("\(Int((fraction * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                            ProgressBar(progress: fraction, color: fraction >= 0.9 ? Brand.sage : Brand.accent, height: 4)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("Главы")
                } footer: {
                    Text("Раздел засчитывается, когда его текст действительно был на экране достаточно долго. Пролистанные разделы отмечены отдельно.")
                }
            }

            if !book.bookmarkList.isEmpty {
                Section("Закладки") {
                    ForEach(book.bookmarkList) { bookmark in
                        Button {
                            reading = ReaderRequest(book: book, target: .bookmark(bookmark))
                        } label: {
                            Label(bookmark.title, systemImage: "bookmark.fill")
                        }
                        .tint(.primary)
                        .swipeActions {
                            Button("Удалить", role: .destructive) { context.delete(bookmark) }
                        }
                    }
                }
            }

            Section("Выделения и цитаты") {
                if book.highlightList.isEmpty {
                    Text("Выделите текст во время чтения, чтобы сохранить его здесь.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(book.highlightList) { highlight in
                    Button {
                        reading = ReaderRequest(book: book, target: .highlight(highlight))
                    } label: {
                        HighlightRow(highlight: highlight, showBook: false)
                    }
                    .tint(.primary)
                    .swipeActions(edge: .trailing) {
                        Button("Удалить", role: .destructive) { DataService.delete(highlight, context) }
                    }
                    .swipeActions(edge: .leading) {
                        Button(highlight.isFavorite ? "Убрать" : "В избранное", systemImage: "star") { highlight.isFavorite.toggle() }.tint(.yellow)
                    }
                }
            }

            Section {
                Button {
                    let note = Note(kind: .note, title: "Заметки: \(book.title)")
                    context.insert(note)
                    DataService.link(EntityRef(kind: .note, id: note.uid), EntityRef(kind: .book, id: book.uid), context)
                    newNote = note
                } label: {
                    Label("Новая заметка к книге", systemImage: "square.and.pencil")
                }
            }

            LinksSection(owner: EntityRef(kind: .book, id: book.uid))

            Section {
                Button("Удалить книгу", role: .destructive) { confirmDelete = true }
            }
        }
        .screenBackground()
        .navigationTitle("Книга")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $reading) { ReaderView(request: $0) }
        .sheet(item: $newNote) { note in
            NavigationStack { NoteEditorView(note: note, isModal: true) }
        }
        .confirmationDialog("Удалить книгу вместе с файлом, закладками и выделениями?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                DataService.delete(book, context)
                dismiss()
            }
        }
    }
}
