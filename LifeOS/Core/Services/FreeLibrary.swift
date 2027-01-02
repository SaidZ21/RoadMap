import Foundation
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

    private static func decode<T: Decodable>(_ type: T.Type, from url: URL, timeout: TimeInterval = 30) async throws -> T {
        try JSONDecoder().decode(type, from: await data(url, timeout: timeout))
    }

    // MARK: Викитека

    private struct WikiPages: Decodable {
        struct Page: Decodable { let title: String; let description: String? }
        let pages: [Page]
    }

    private static func wikiSearch(_ language: String, _ kind: String, _ query: String, limit: Int) async throws -> [WikisourceTitles.Page] {
        var components = URLComponents(string: "https://\(language).wikisource.org/w/rest.php/v1/search/\(kind)")
        components?.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: String(limit))]
        guard let url = components?.url else { return [] }
        return try await decode(WikiPages.self, from: url).pages.map { .init(title: $0.title, description: $0.description ?? "") }
    }

    private struct AuthorSearch: Decodable {
        struct Item: Decodable { let title: String }
        struct Query: Decodable { let search: [Item] }
        struct Next: Decodable { let sroffset: Int? }
        let query: Query?
        let next: Next?
        enum CodingKeys: String, CodingKey { case query, next = "continue" }
    }

    /// Произведения автора: у них фамилия указана в названии страницы — «Чайка (Чехов)». Сначала те,
    /// на которые чаще ссылаются. `next` — откуда продолжить; nil — больше нет.
    static func works(byAuthor surname: String, from offset: Int = 0) async throws -> (hits: [FreeBookHit], next: Int?) {
        var components = URLComponents(string: "https://ru.wikisource.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "list", value: "search"),
            URLQueryItem(name: "srsearch", value: "intitle:\"\(surname)\""), URLQueryItem(name: "srnamespace", value: "0"),
            URLQueryItem(name: "srsort", value: "incoming_links_desc"), URLQueryItem(name: "srlimit", value: "100"),
            URLQueryItem(name: "sroffset", value: String(offset)), URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = components?.url else { return ([], nil) }
        let result = try await decode(AuthorSearch.self, from: url)
        let pages = (result.query?.search ?? []).map { WikisourceTitles.Page(title: $0.title, description: "") }
        let hits = WikisourceTitles.works(pages, query: surname).filter(\.isByAuthor).map { $0.hit(.wikisourceRu) }
        return (hits, result.next?.sroffset)
    }

    /// Поиск по началу названия и по слову в любом месте названия (`intitle:`): так находятся и книги автора —
    /// у произведений он указан в скобках, «Палата № 6 (Чехов)». Главы и редакции сводятся к книге.
    static func searchWikisource(_ source: BookSource, _ query: String) async throws -> [FreeBookHit] {
        guard let language = source.wikiLanguage else { return [] }
        let byTitle = try await wikiSearch(language, "title", query, limit: 50)
        // Второй запрос — дополнение: если источник ограничил запросы, хватит найденного по началу названия.
        let inTitle = (try? await wikiSearch(language, "page", "intitle:" + query, limit: 40)) ?? []
        let works = WikisourceTitles.works(byTitle + inTitle, query: query)
        // Запрос совпал с автором в скобках — это произведение автора, а не статья о нём.
        return (works.filter(\.isByAuthor) + works.filter { !$0.isByAuthor }).prefix(40).map { $0.hit(source) }
    }

    /// Если корневая страница — только список редакций, выгружается лучшая редакция:
    /// современная орфография с «ё», затем современная, затем остальные, дореформенная — последней.
    /// Корень со своими главами (части романа и т. п.) выгружается целиком.
    /// Подстраницы известны из поиска; если их не было, запрашиваются отдельно (с повторами — источник
    /// ограничивает частоту, а без этого списка вместо книги скачалось бы одно оглавление редакций).
    private static func exportPage(_ hit: FreeBookHit) async throws -> String {
        let children = hit.children.isEmpty ? try await subpages(hit) : hit.children
        guard let edition = WikisourceTitles.bestEdition(children) else { return hit.key }
        return hit.key + "/" + edition
    }

    /// Подстраницы первого уровня. Если список так и не пришёл, это ошибка: у книги с несколькими редакциями
    /// вместо текста скачалось бы одно оглавление.
    private static func subpages(_ hit: FreeBookHit) async throws -> Set<String> {
        guard let language = hit.source.wikiLanguage else { return [] }
        let prefix = hit.key + "/"
        var attempt = 1
        while true {
            do {
                let pages = try await wikiSearch(language, "title", prefix, limit: 100)
                return Set(pages.filter { $0.title.hasPrefix(prefix) }
                    .compactMap { $0.title.dropFirst(prefix.count).split(separator: "/").first.map(String.init) })
            } catch where attempt < 3 {
                attempt += 1
                try await Task.sleep(for: .seconds(3))
            }
        }
    }

    // MARK: Project Gutenberg

    /// Поиск в каталоге Project Gutenberg (через открытый API Gutendex). Для иероглифов — книги на китайском.
    static func searchGutenberg(_ query: String) async throws -> [FreeBookHit] {
        var components = URLComponents(string: "https://gutendex.com/books/")
        var items = [URLQueryItem(name: "search", value: query)]
        if Chinese.containsHanzi(query) { items.append(URLQueryItem(name: "languages", value: "zh")) }
        components?.queryItems = items
        guard let url = components?.url else { return [] }
        return try await decode(Gutendex.self, from: url, timeout: 40).results.compactMap { book in
            guard let link = book.formats["application/epub+zip"], let epub = URL(string: link) else { return nil }
            let authors = book.authors.map { readableName($0.name) }
            let detail = [authors.joined(separator: ", "), book.languages.map(languageName).joined(separator: ", ")]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            return FreeBookHit(source: .gutenberg, key: String(book.id), title: book.title, detail: detail,
                               epubURL: epub, author: authors.first ?? "")
        }
    }

    private struct Gutendex: Decodable {
        struct Author: Decodable { let name: String }
        struct Book: Decodable {
            let id: Int
            let title: String
            let authors: [Author]
            let languages: [String]
            let formats: [String: String]
        }
        let results: [Book]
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
            let page = try await exportPage(hit)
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

        let book = try await Bookshelf.add(file: file, title: hit.title, author: hit.author.isEmpty ? nil : hit.author, to: context)
        // Выгрузка Викитеки несёт около 4 МБ шрифтов; читалка использует свой шрифт, поэтому они удаляются.
        let files = FileManager.default.enumerator(at: book.directory, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        for file in files where ["ttf", "otf", "woff", "woff2"].contains(file.pathExtension.lowercased()) { FileStore.remove(file) }
        book.author = WikisourceTitles.cleanAuthor(book.author)
        context.saveOrReport()
    }
}

// MARK: Названия страниц Викитеки

/// Разбор названий страниц Викитеки. Чистые функции без сети.
enum WikisourceTitles {
    struct Page {
        let title: String
        let description: String
    }

    /// Произведение: корневая страница и замеченные подстраницы первого уровня (главы или редакции).
    struct Work {
        let root: String
        let title: String
        let detail: String
        let isByAuthor: Bool
        let children: Set<String>

        func hit(_ source: BookSource) -> FreeBookHit {
            FreeBookHit(source: source, key: root, title: title, detail: detail, children: children)
        }
    }

    /// Сводит найденные страницы к произведениям: главы и редакции — к корневой странице, служебные пропускаются.
    static func works(_ pages: [Page], query: String) -> [Work] {
        // Страница значений может прийти из второго запроса уже без описания — исключается по имени.
        let disambiguation = Set(pages.filter { isDisambiguation($0.description) }.map(\.title))
        var order: [String] = []
        var descriptions: [String: String] = [:]
        var children: [String: Set<String>] = [:]
        for page in pages {
            let parts = page.title.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard let root = parts.first, !isReference(root), !disambiguation.contains(root) else { continue }
            if !order.contains(root) { order.append(root) }
            if parts.count > 1 { children[root, default: []].insert(parts[1]) }
            if parts.count == 1, !page.description.isEmpty { descriptions[root] = page.description }
        }
        return order.map { root in
            let (title, extra) = split(root)
            return Work(root: root, title: title,
                        detail: [extra, descriptions[root] ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                        isByAuthor: mentions(extra, query),
                        children: children[root] ?? [])
        }
    }

    /// Есть ли автор в скобках. Короткая фамилия («По») сверяется целым словом, иначе она нашлась бы в «Попове».
    static func mentions(_ detail: String, _ author: String) -> Bool {
        guard author.count <= 3 else { return detail.localizedCaseInsensitiveContains(author) }
        return detail.split { !$0.isLetter }.contains { $0.lowercased() == author.lowercased() }
    }

    /// Справочники и служебные страницы: их статьи не книги. Сокращения энциклопедий — заглавные буквы
    /// и, возможно, номер издания: ТСД2, ЭСБЕ, МЭСБЕ, ВЭ.
    static func isReference(_ root: String) -> Bool {
        if root.contains(":") || root.hasPrefix("Список редакций") { return true }
        let letters = root.last?.isNumber == true ? root.dropLast() : root[...]
        return (2...6).contains(letters.count) && letters.allSatisfy { $0.isLetter && $0.isUppercase }
    }

    private static func isDisambiguation(_ description: String) -> Bool {
        ["страница значений", "消歧義", "消歧义"].contains { description.localizedCaseInsensitiveContains($0) }
    }

    /// «Государь (Макиавелли; Курочкин)» → название и «Макиавелли · перевод: Курочкин».
    static func split(_ page: String) -> (title: String, detail: String) {
        for (open, close) in [("(", ")"), ("（", "）")] {
            guard page.hasSuffix(close), let start = page.range(of: open, options: .backwards) else { continue }
            let title = page[..<start.lowerBound].trimmingCharacters(in: .whitespaces)
            let inside = page[start.upperBound...].dropLast()
            return (title.isEmpty ? page : title, inside.replacingOccurrences(of: ";", with: " · перевод:"))
        }
        return (page, "")
    }

    /// Если все подстраницы — редакции одного текста, выбирается лучшая: современная орфография с «ё» (ВТ:Ё),
    /// затем современная (ВТ), дореформенная (ДО) — последней. nil — у книги главы, её нужно выгружать целиком.
    static func bestEdition(_ children: Set<String>) -> String? {
        func rank(_ name: String) -> Int? {
            let mark = name.split { $0 == " " || $0 == "(" || $0 == ")" }.last
            return ["ВТ:Ё", "ВТ", "ДО"].firstIndex { $0 == mark.map(String.init) }
        }
        let ranked = children.compactMap { name in rank(name).map { (rank: $0, name: name) } }
        guard !ranked.isEmpty, ranked.count == children.count else { return nil }
        return ranked.min { ($0.rank, $0.name) < ($1.rank, $1.name) }?.name
    }

    /// «автор Антон Павлович Чехов (1860—1904)» → «Антон Павлович Чехов».
    static func cleanAuthor(_ author: String) -> String {
        let name = author.hasPrefix("автор ") ? String(author.dropFirst(6)) : author
        return name.prefix { $0 != "(" }.trimmingCharacters(in: .whitespaces)
    }
}
