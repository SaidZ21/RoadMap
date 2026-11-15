import SwiftUI
import SwiftData

// MARK: Источники

/// Бесплатные библиотеки текстов в общественном достоянии.
enum BookSource: String, CaseIterable, Identifiable, Hashable {
    case wikisourceRu, wikisourceZh, gutenberg

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wikisourceRu: "Викитека"
        case .wikisourceZh: "维基文库"
        case .gutenberg: "Project Gutenberg"
        }
    }

    var about: String {
        switch self {
        case .wikisourceRu: "русская классика и старые переводы"
        case .wikisourceZh: "китайская классика на китайском"
        case .gutenberg: "мировая классика: английский, китайский и другие языки"
        }
    }

    var symbol: String {
        switch self {
        case .wikisourceRu: "books.vertical"
        case .wikisourceZh: "character.book.closed"
        case .gutenberg: "globe"
        }
    }

    /// Язык Викитеки для поиска и сервиса выгрузки EPUB.
    var wikiLanguage: String? {
        switch self {
        case .wikisourceRu: "ru"
        case .wikisourceZh: "zh"
        case .gutenberg: nil
        }
    }
}

/// Найденная книга.
struct FreeBookHit: Identifiable, Hashable {
    let source: BookSource
    /// Викитека: корневая страница произведения; Gutenberg: номер книги.
    let key: String
    let title: String
    let detail: String
    /// Gutenberg: прямая ссылка на EPUB и автор.
    var epubURL: URL?
    var author: String = ""
    /// Викитека: подстраницы первого уровня, замеченные при поиске (части книги или её редакции).
    var children: Set<String> = []

    var id: String { source.rawValue + "|" + key }
}

enum FreeBookError: LocalizedError {
    case busy, badResponse(Int), notEPUB, notBook

    var errorDescription: String? {
        switch self {
        case .busy:
            "Источник временно ограничил число запросов. Подождите минуту и повторите."
        case .badResponse(let code):
            "Источник не отдал книгу (код \(code)). Возможно, у этой страницы нет полного текста — попробуйте другой результат."
        case .notEPUB:
            "Вместо книги пришла веб-страница: источник отказал в загрузке. Попробуйте позже или другой результат."
        case .notBook:
            "Не удалось собрать книгу из этой страницы."
        }
    }
}

// MARK: Сеть

/// Поиск и загрузка книг из бесплатных источников.
@MainActor
enum FreeLibrary {
    /// Wikimedia требует понятный User-Agent со ссылкой на проект; запросы без него ограничиваются в первую очередь.
    private static let agent = "LifeOS/1.0 (https://github.com/SaidZ21/RoadMap; iOS reading app)"

    /// Запрос с одним повтором после ответа 429 (ожидание по заголовку Retry-After, не дольше 8 секунд).
    private static func data(_ url: URL, timeout: TimeInterval = 30) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        for attempt in 0..<2 {
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            if code == 429 {
                guard attempt == 0 else { throw FreeBookError.busy }
                let wait = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 3
                try await Task.sleep(for: .seconds(min(max(wait, 1), 8)))
                continue
            }
            guard code == 200 else { throw FreeBookError.badResponse(code) }
            return data
        }
        throw FreeBookError.busy
    }

    private static func json(_ url: URL, timeout: TimeInterval = 30) async throws -> [String: Any] {
        let raw = try await data(url, timeout: timeout)
        guard let object = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else { throw FreeBookError.busy }
        return object
    }

    // MARK: Викитека

    private static func wikiSearch(_ language: String, _ kind: String, _ query: String, limit: Int) async throws -> [(title: String, description: String)] {
        var components = URLComponents(string: "https://\(language).wikisource.org/w/rest.php/v1/search/\(kind)")
        components?.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: String(limit))]
        guard let url = components?.url else { return [] }
        let pages = try await json(url)["pages"] as? [[String: Any]] ?? []
        return pages.compactMap { page in
            guard let title = page["title"] as? String else { return nil }
            return (title, page["description"] as? String ?? "")
        }
    }

    /// Справочники и служебные страницы: их статьи не книги.
    private static func isReference(_ root: String) -> Bool {
        if root.contains(":") || root.hasPrefix("Список редакций") { return true }
        // Сокращения энциклопедий и словарей: ТСД2, ЭСБЕ, МЭСБЕ, ВЭ, РБС…
        return root.range(of: #"^[A-ZА-ЯЁ]{2,6}\d?$"#, options: .regularExpression) != nil
    }

    /// Поиск по началу названия и по слову в любом месте названия (`intitle:`): так находятся и книги автора —
    /// у произведений он указан в скобках, «Палата № 6 (Чехов)». Главы и редакции сводятся к книге.
    static func searchWikisource(_ source: BookSource, _ query: String) async throws -> [FreeBookHit] {
        guard let language = source.wikiLanguage else { return [] }
        let byTitle = try await wikiSearch(language, "title", query, limit: 50)
        // Второй запрос — дополнение: если источник ограничил запросы, хватит найденного по началу названия.
        let inTitle = (try? await wikiSearch(language, "page", "intitle:" + query, limit: 40)) ?? []
        var order: [String] = []
        var descriptions: [String: String] = [:]
        var children: [String: Set<String>] = [:]
        // Страница значений может прийти из второго запроса уже без описания — исключается по имени.
        let disambiguation = Set((byTitle + inTitle).filter { isDisambiguation($0.description) }.map(\.title))
        for item in byTitle + inTitle {
            let root = String(item.title.split(separator: "/", maxSplits: 1).first ?? "")
            guard !root.isEmpty, !isReference(root), !disambiguation.contains(root) else { continue }
            if descriptions[root] == nil { order.append(root) }
            if item.title.count > root.count + 1,
               let child = item.title.dropFirst(root.count + 1).split(separator: "/").first {
                children[root, default: []].insert(String(child))
            }
            if !item.description.isEmpty, item.title == root { descriptions[root] = item.description }
            else if descriptions[root] == nil { descriptions[root] = "" }
        }
        let hits = order.map { root -> (hit: FreeBookHit, byAuthor: Bool) in
            let (title, extra) = splitTitle(root)
            let detail = [extra, descriptions[root] ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            // Запрос совпал с автором в скобках — это произведение автора, а не статья о нём.
            let byAuthor = !extra.isEmpty && extra.localizedCaseInsensitiveContains(query)
            var hit = FreeBookHit(source: source, key: root, title: title, detail: detail)
            hit.children = children[root] ?? []
            return (hit, byAuthor)
        }
        let ranked = hits.filter(\.byAuthor) + hits.filter { !$0.byAuthor }
        return ranked.prefix(40).map(\.hit)
    }

    private static func isDisambiguation(_ description: String) -> Bool {
        let text = description.lowercased()
        return text.contains("страница значений") || text.contains("消歧義") || text.contains("消歧义")
    }

    /// «Государь (Макиавелли; Курочкин)» → название и «Макиавелли · перевод: Курочкин».
    private static func splitTitle(_ page: String) -> (String, String) {
        for (open, close) in [("(", ")"), ("（", "）")] {
            guard page.hasSuffix(close), let start = page.range(of: open, options: .backwards) else { continue }
            let title = page[..<start.lowerBound].trimmingCharacters(in: .whitespaces)
            let inside = page[start.upperBound...].dropLast()
            return (title.isEmpty ? page : title, inside.replacingOccurrences(of: ";", with: " · перевод:"))
        }
        return (page, "")
    }

    /// Если корневая страница — только список редакций, выгружается лучшая редакция:
    /// современная орфография с «ё», затем современная, затем остальные, дореформенная — последней.
    /// Корень со своими главами (части романа и т. п.) выгружается целиком.
    /// Подстраницы известны из поиска; если их не было, запрашиваются отдельно (с повторами — источник
    /// ограничивает частоту, а без этого списка вместо книги скачалось бы одно оглавление редакций).
    private static func exportPage(_ hit: FreeBookHit) async -> String {
        let root = hit.key
        var children = hit.children
        if children.isEmpty, let language = hit.source.wikiLanguage {
            for attempt in 0..<3 {
                if let pages = try? await wikiSearch(language, "title", root + "/", limit: 100) {
                    children = Set(pages.compactMap { item -> String? in
                        guard item.title.hasPrefix(root + "/") else { return nil }
                        return String(item.title.dropFirst(root.count + 1).split(separator: "/").first ?? "")
                    })
                    break
                }
                if attempt < 2 { try? await Task.sleep(for: .seconds(3)) }
            }
        }
        guard !children.isEmpty else { return root }
        let editions = children.filter { $0.range(of: #"(^|\s|\()(ВТ:Ё|ВТ|ДО)\)?$"#, options: .regularExpression) != nil }
        guard !editions.isEmpty, editions.count == children.count else { return root }
        func rank(_ name: String) -> Int {
            if name.contains("ВТ:Ё") { return 0 }
            if name.contains("ВТ") { return 1 }
            if name.contains("ДО") { return 3 }
            return 2
        }
        let best = editions.sorted { (rank($0), $0) < (rank($1), $1) }.first ?? ""
        return best.isEmpty ? root : root + "/" + best
    }

    // MARK: Project Gutenberg

    /// Поиск в каталоге Project Gutenberg (через открытый API Gutendex). Для иероглифов — книги на китайском.
    static func searchGutenberg(_ query: String) async throws -> [FreeBookHit] {
        var components = URLComponents(string: "https://gutendex.com/books/")
        var items = [URLQueryItem(name: "search", value: query)]
        if Chinese.containsHanzi(query) { items.append(URLQueryItem(name: "languages", value: "zh")) }
        components?.queryItems = items
        guard let url = components?.url else { return [] }
        let results = try await json(url, timeout: 40)["results"] as? [[String: Any]] ?? []
        return results.compactMap { book in
            guard let id = book["id"] as? Int,
                  let title = book["title"] as? String,
                  let formats = book["formats"] as? [String: String],
                  let link = formats["application/epub+zip"], let epub = URL(string: link) else { return nil }
            let authors = (book["authors"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.map(readableName)
            let languages = (book["languages"] as? [String] ?? []).map(languageName).joined(separator: ", ")
            let detail = [authors.joined(separator: ", "), languages].filter { !$0.isEmpty }.joined(separator: " · ")
            return FreeBookHit(source: .gutenberg, key: String(id), title: title, detail: detail,
                               epubURL: epub, author: authors.first ?? "")
        }
    }

    /// «Tolstoy, Leo, graf» → «Leo Tolstoy».
    private static func readableName(_ name: String) -> String {
        let parts = name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2 else { return name }
        return parts[1] + " " + parts[0]
    }

    private static func languageName(_ code: String) -> String {
        switch code {
        case "ru": "русский"
        case "en": "английский"
        case "zh": "китайский"
        case "fr": "французский"
        case "de": "немецкий"
        default: code
        }
    }

    // MARK: Загрузка

    /// Скачивает книгу как EPUB, импортирует и ставит на полку.
    static func download(_ hit: FreeBookHit, into context: ModelContext) async throws {
        let url: URL
        switch hit.source {
        case .wikisourceRu, .wikisourceZh:
            let page = await exportPage(hit)
            var components = URLComponents(string: "https://ws-export.wmcloud.org/")
            components?.queryItems = [URLQueryItem(name: "lang", value: hit.source.wikiLanguage),
                                      URLQueryItem(name: "format", value: "epub"),
                                      URLQueryItem(name: "page", value: page)]
            guard let built = components?.url else { throw FreeBookError.notBook }
            url = built
        case .gutenberg:
            guard let epub = hit.epubURL else { throw FreeBookError.notBook }
            url = epub
        }

        let bytes = try await data(url, timeout: 300)
        // EPUB — это ZIP: он начинается с «PK». Иначе пришла страница с ошибкой или отказом.
        guard bytes.count > 1024, bytes.prefix(2) == Data("PK".utf8) else { throw FreeBookError.notEPUB }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".epub")
        try bytes.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let imported = try await BookImporter.importBook(from: file)
        let directory = FileStore.bookDirectory(imported.uid)
        // Выгрузка Викитеки несёт около 4 МБ шрифтов; читалка использует свой шрифт, поэтому они удаляются.
        if let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) {
            for case let item as URL in files where ["ttf", "otf", "woff", "woff2"].contains(item.pathExtension.lowercased()) {
                try? FileManager.default.removeItem(at: item)
            }
        }
        var author = hit.author.isEmpty ? imported.author : hit.author
        if author.hasPrefix("автор ") { author.removeFirst(6) }
        if let open = author.firstIndex(of: "(") { author = author[..<open].trimmingCharacters(in: .whitespaces) }
        let book = Book(uid: imported.uid, title: hit.title, author: author, format: imported.format)
        book.fileName = imported.fileName
        book.coverName = imported.coverName
        book.pageCount = imported.pageCount
        context.insert(book)
        try? context.save()
    }
}

// MARK: Экран

struct FreeBooksView: View {
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]
    @State private var query = UserDefaults.standard.string(forKey: "demoSearch") ?? ""
    /// nil — источники выбираются по запросу: для иероглифов китайская Викитека, иначе русская; Gutenberg всегда.
    @State private var only: BookSource?
    @State private var results: [BookSource: [FreeBookHit]] = [:]
    @State private var failures: [BookSource: String] = [:]
    @State private var pending: Set<BookSource> = []
    @State private var searchedQuery = ""
    @State private var loading: String?
    @State private var done: Set<String> = []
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
            } else {
                ForEach(sources) { source in resultsSection(source) }
            }
        }
        .screenBackground()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Автор или название, 汉字")
        .onSubmit(of: .search) { search() }
        .onChange(of: only) { _, _ in if !searchedQuery.isEmpty { search() } }
        .navigationTitle("Найти книгу")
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
                ForEach(BookSource.allCases) { source in
                    Label {
                        Text("**\(source.title)** — \(source.about)").font(.subheadline)
                    } icon: {
                        Image(systemName: source.symbol).foregroundStyle(Brand.accent)
                    }
                }
                Text("Иероглифы в запросе включают поиск по китайским книгам.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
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
            ForEach(hits) { hit in row(hit) }
        } header: {
            Label(source.title + (hits.isEmpty ? "" : " · \(hits.count)"), systemImage: source.symbol)
        }
    }

    private func row(_ hit: FreeBookHit) -> some View {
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
            } else if done.contains(hit.id) || books.contains(where: { $0.title == hit.title }) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.sage).accessibilityLabel("В библиотеке")
            } else {
                Button("Скачать") { download(hit) }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .tint(Brand.accent)
                    .disabled(loading != nil)
            }
        }
        .padding(.vertical, 4)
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

    private func download(_ hit: FreeBookHit) {
        loading = hit.id
        Task {
            do {
                try await FreeLibrary.download(hit, into: context)
                done.insert(hit.id)
                Haptics.success()
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            loading = nil
        }
    }
}
