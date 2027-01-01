import SwiftUI
import SwiftData

struct FreeBooksView: View {
    @State private var query = UserDefaults.standard.string(forKey: "demoSearch") ?? ""
    /// nil — источники выбираются по запросу: для иероглифов китайская Викитека, иначе русская; Gutenberg всегда.
    @State private var only: BookSource?
    @State private var results: [BookSource: [FreeBookHit]] = [:]
    @State private var failures: [BookSource: String] = [:]
    @State private var pending: Set<BookSource> = []
    @State private var searchedQuery = ""
    @State private var loading: String?
    @State private var openSite: BookSite?
    @State private var errorText: String?

    private var sources: [BookSource] {
        if let only { return [only] }
        let chinese = Chinese.containsHanzi(searchedQuery.isEmpty ? query : searchedQuery)
        return chinese ? [.wikisourceZh, .gutenberg] : [.wikisourceRu, .gutenberg]
    }

    var body: some View {
        List {
            Section { sourcePicker }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            if searchedQuery.isEmpty {
                intro
                places
                authors
            } else {
                ForEach(sources) { source in resultsSection(source) }
            }
        }
        .screenBackground()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Автор или название, 汉字")
        .onSubmit(of: .search) { search() }
        .onChange(of: only) { _, _ in if !searchedQuery.isEmpty { search() } }
        .navigationTitle("Найти книгу")
        .fullScreenCover(item: $openSite) { BookSiteView(site: $0) }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !query.isEmpty, searchedQuery.isEmpty { search() } }
        .alert("Не получилось скачать", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var sourcePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { only = nil } label: { Chip(title: "Все", isSelected: only == nil) }
                ForEach(BookSource.allCases) { source in
                    Button { only = only == source ? nil : source } label: {
                        Chip(title: source.title, symbol: source.symbol, isSelected: only == source)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }

    private var intro: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("Бесплатные книги").font(.headline).fontDesign(.serif)
                Text("Введите автора или название. Ищу в библиотеках текстов, перешедших в общественное достояние, — современных книг там нет.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("Иероглифы в запросе включают поиск по китайским книгам.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private var places: some View {
        Section {
            ForEach(BookSite.all) { site in
                Button { openSite = site } label: {
                    HStack(spacing: 12) {
                        IconBadge(symbol: site.symbol, color: Brand.accent, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(site.title).font(.headline).foregroundStyle(Color.primary)
                            Text(site.about).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Сайты с книгами")
        } footer: {
            Text("Сайт откроется прямо здесь. Нажмите на нём «Скачать» (EPUB, FB2 или PDF) — книга сама встанет на полку.")
        }
    }

    private var authors: some View {
        ForEach(AuthorShelf.all) { shelf in
            Section(shelf.title) {
                ForEach(shelf.authors) { author in
                    NavigationLink(author.name) { AuthorBooksView(author: author) }
                }
            }
        }
    }

    @ViewBuilder
    private func resultsSection(_ source: BookSource) -> some View {
        let hits = results[source] ?? []
        Section {
            if pending.contains(source) {
                HStack(spacing: 10) { ProgressView(); Text("Ищу…").foregroundStyle(.secondary) }
            } else if let failure = failures[source] {
                VStack(alignment: .leading, spacing: 8) {
                    Text(failure).font(.subheadline).foregroundStyle(.secondary)
                    Button("Повторить") { run(source, searchedQuery) }.font(.subheadline.weight(.semibold))
                }
            } else if hits.isEmpty {
                Text("Ничего не найдено. Попробуйте фамилию автора или точное название.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(hits) { hit in BookHitRow(hit: hit, loading: $loading, errorText: $errorText) }
        } header: {
            Label(source.title + (hits.isEmpty ? "" : " · \(hits.count)"), systemImage: source.symbol)
        }
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 1 else { return }
        searchedQuery = text
        results = [:]
        failures = [:]
        for source in sources { run(source, text) }
    }

    private func run(_ source: BookSource, _ text: String) {
        pending.insert(source)
        failures[source] = nil
        Task {
            do {
                let hits = source == .gutenberg
                    ? try await FreeLibrary.searchGutenberg(text)
                    : try await FreeLibrary.searchWikisource(source, text)
                guard text == searchedQuery else { return }
                results[source] = hits
            } catch {
                guard text == searchedQuery else { return }
                failures[source] = (error as? LocalizedError)?.errorDescription
                    ?? "Нет связи с источником. Проверьте интернет и повторите."
            }
            pending.remove(source)
        }
    }
}

/// Найденная книга с кнопкой загрузки. `loading` общий для списка: книги скачиваются по одной.
struct BookHitRow: View {
    let hit: FreeBookHit
    @Binding var loading: String?
    @Binding var errorText: String?
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.title).font(.headline).fontDesign(.serif)
                if !hit.detail.isEmpty {
                    Text(hit.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if loading == hit.id {
                ProgressView()
            } else if books.contains(where: { $0.title == hit.title }) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.sage).accessibilityLabel("В библиотеке")
            } else {
                Button("Скачать", action: download)
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .tint(Brand.accent)
                    .disabled(loading != nil)
            }
        }
        .padding(.vertical, 4)
    }

    private func download() {
        loading = hit.id
        Task {
            do {
                try await FreeLibrary.download(hit, into: context)
                Haptics.success()
            } catch {
                errorText = error.localizedDescription
            }
            loading = nil
        }
    }
}

/// Все произведения автора в русской Викитеке.
struct AuthorBooksView: View {
    let author: AuthorShelf.Author
    @State private var hits: [FreeBookHit] = []
    @State private var next: Int? = 0
    @State private var isLoading = false
    @State private var failure: String?
    @State private var search = ""
    @State private var loading: String?
    @State private var errorText: String?

    private var visible: [FreeBookHit] {
        search.isEmpty ? hits : hits.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            ForEach(visible) { hit in BookHitRow(hit: hit, loading: $loading, errorText: $errorText) }
            if let failure {
                VStack(alignment: .leading, spacing: 8) {
                    Text(failure).font(.subheadline).foregroundStyle(.secondary)
                    Button("Повторить") { load() }.font(.subheadline.weight(.semibold))
                }
            } else if isLoading {
                HStack(spacing: 10) { ProgressView(); Text("Загружаю…").foregroundStyle(.secondary) }
            } else if next != nil, !hits.isEmpty {
                Button("Показать ещё") { load() }
            } else if visible.isEmpty {
                Text("Ничего не найдено.").foregroundStyle(.secondary)
            }
        }
        .screenBackground()
        .searchable(text: $search, prompt: "Название")
        .navigationTitle(author.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if hits.isEmpty { load() } }
        .alert("Не получилось скачать", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func load() {
        guard !isLoading, let offset = next else { return }
        isLoading = true
        failure = nil
        Task {
            do {
                let page = try await FreeLibrary.works(byAuthor: author.surname, from: offset)
                let known = Set(hits.map(\.id))
                hits += page.hits.filter { !known.contains($0.id) }
                next = page.next
            } catch {
                failure = (error as? FreeBookError)?.errorDescription ?? "Нет связи с Викитекой. Проверьте интернет."
            }
            isLoading = false
        }
    }
}
