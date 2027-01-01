import Foundation

/// Поиск по онлайн-словарю 大БКРС (bkrs.info).
///
/// Официального API у сайта нет: сервис загружает обычную страницу словаря
/// `slovo.php?ch=<запрос>` и разбирает её HTML. Запрос может быть иероглифами,
/// пиньинем или русским словом — сайт сам определяет направление перевода.
///
/// Иногда сайт вместо статьи присылает проверку, которая рассчитана на браузер. Тогда страницу
/// открывает настоящий браузер (`BKRSBrowser`), а если нужна рука человека — экран предлагает открыть сайт.
enum BKRSService {
    // MARK: Результат

    struct Entry: Codable, Equatable, Sendable {
        /// Заголовочное слово: иероглифы (поиск по-китайски) или русское слово.
        var headword: String
        var pinyin: String
        /// Внутренний HTML блока перевода — с пометами, примерами и форматированием, как на сайте.
        var meaningHTML: String
        /// Перевод обычным текстом.
        var meaningText: String
        var sourceURL: URL
        /// Для русского слова — его китайские переводы (из статьи и из полнотекстового поиска сайта).
        var chinese: [Match] = []

        var isChinese: Bool { Chinese.containsHanzi(headword) }
    }

    /// Китайское слово из списка: перевод русского слова на китайский или часть пословного разбора.
    struct Match: Codable, Sendable, Hashable, Identifiable {
        var hanzi: String
        var pinyin: String
        var meaning: String
        var id: String { hanzi + "|" + meaning }
    }

    enum MatchKind: Codable, Sendable {
        /// Русского слова нет отдельной статьёй — китайские слова, в переводе которых оно встречается.
        case chineseForRussian
        /// Китайской фразы нет целиком — перевод по частям.
        case wordByWord
    }

    enum SearchResult: Codable, Equatable, Sendable {
        case found(Entry, related: [String])
        /// Статьи нет, но сайт нашёл перевод другим способом.
        case matches(MatchKind, [Match], related: [String], sourceURL: URL)
        /// Точной статьи нет; related — слова с этими иероглифами, предложенные сайтом.
        case notFound(related: [String])
    }

    enum SearchError: LocalizedError {
        case badQuery
        case network(Error)
        /// Вместо статьи пришло что-то другое: проверка браузера, ошибка сайта или новая вёрстка. Внутри — начало страницы.
        case unrecognizedPage(String)

        var errorDescription: String? {
            switch self {
            case .badQuery: "Пустой запрос."
            case .network(let error): "Нет связи с bkrs.info: \(error.localizedDescription)"
            case .unrecognizedPage(let seen):
                "Сайт прислал не статью" + (seen.isEmpty ? "." : ": «\(seen)».") + " Откройте его кнопкой ниже: если он просит проверку, пройдите её и закройте окно."
            }
        }
    }

    // MARK: Запрос

    static func pageURL(for word: String) -> URL? {
        var components = URLComponents(string: "https://bkrs.info/slovo.php")
        components?.queryItems = [URLQueryItem(name: "ch", value: word)]
        return components?.url
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    static func search(_ query: String) async throws -> SearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = pageURL(for: trimmed) else { throw SearchError.badQuery }

        if let cached = BKRSCache.load(trimmed, maxAge: BKRSCache.freshAge) { return cached }
        do {
            return try await request(trimmed, url: url)
        } catch {
            // Без сети показывается последняя сохранённая статья, даже старая.
            if let cached = BKRSCache.load(trimmed, maxAge: .infinity) { return cached }
            throw error
        }
    }

    private static func request(_ trimmed: String, url: URL) async throws -> SearchResult {
        let result: SearchResult
        do {
            result = try BKRSPage.parse(try await load(url), query: trimmed, url: url)
        } catch SearchError.unrecognizedPage {
            result = try await BKRSBrowser().result(for: trimmed, url: url)
        }
        BKRSCache.store(result, for: trimmed)
        return result
    }

    private static func load(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        do {
            let (data, _) = try await session.data(for: request)
            return String(decoding: data, as: UTF8.self)
        } catch {
            throw SearchError.network(error)
        }
    }
}

/// Открытые статьи словаря на диске: повторный поиск мгновенный и работает без сети. Систему не смущает
/// их удаление — папка Caches очищается, когда на телефоне мало места.
enum BKRSCache {
    static let freshAge: TimeInterval = 30 * 86_400

    private static var directory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("BKRS", isDirectory: true)
    }

    /// Имя файла — сам запрос в base64, чтобы в нём не было недопустимых символов.
    private static func url(_ query: String) -> URL? {
        let name = Data(query.lowercased().utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return name.count <= 200 ? directory?.appendingPathComponent(name + ".json") : nil
    }

    static func load(_ query: String, maxAge: TimeInterval) -> BKRSService.SearchResult? {
        guard let url = url(query),
              let changed = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              Date().timeIntervalSince(changed) < maxAge,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(BKRSService.SearchResult.self, from: data)
    }

    /// Сохраняются только найденные статьи: «не найдено» завтра может стать неправдой.
    static func store(_ result: BKRSService.SearchResult, for query: String) {
        guard case .found = result, let url = url(query), let directory, let data = try? JSONEncoder().encode(result) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// Недавние запросы к словарям.
enum SearchHistory {
    private static let key = "dictionaryHistory"
    private static let limit = 20

    static var items: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func add(_ query: String) {
        UserDefaults.standard.set(Array(([query] + items.filter { $0 != query }).prefix(limit)), forKey: key)
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}
