import Foundation

/// Поиск по онлайн-словарю 大БКРС (bkrs.info).
///
/// Официального API у сайта нет: сервис загружает обычную страницу словаря
/// `slovo.php?ch=<запрос>` и разбирает её HTML. Запрос может быть иероглифами,
/// пиньинем или русским словом — сайт сам определяет направление перевода.
///
/// Сайт показывает первой загрузке простую анти-бот заглушку: страница ставит
/// cookie `ca=…` и перезагружает себя. Сервис делает то же самое — извлекает
/// значение, сохраняет cookie и повторяет запрос один раз.
enum BKRSService {
    // MARK: Результат

    struct Entry: Sendable {
        /// Заголовочное слово: иероглифы (поиск по-китайски) или русское слово.
        var headword: String
        var pinyin: String
        /// Внутренний HTML блока перевода — с пометами, примерами и форматированием, как на сайте.
        var meaningHTML: String
        /// Перевод обычным текстом.
        var meaningText: String
        var sourceURL: URL
    }

    enum SearchResult: Sendable {
        case found(Entry, related: [String])
        /// Точной статьи нет; related — слова с этими иероглифами, предложенные сайтом.
        case notFound(related: [String])
    }

    enum SearchError: LocalizedError {
        case badQuery
        case network(Error)
        case botCheckFailed
        case unrecognizedPage

        var errorDescription: String? {
            switch self {
            case .badQuery: "Пустой запрос."
            case .network(let error): "Нет связи с bkrs.info: \(error.localizedDescription)"
            case .botCheckFailed: "bkrs.info требует проверку в браузере. Откройте сайт в Safari и повторите попытку."
            case .unrecognizedPage: "Не удалось разобрать ответ bkrs.info. Структура сайта могла измениться — откройте слово в браузере."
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
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        return URLSession(configuration: config)
    }()

    static func search(_ query: String) async throws -> SearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = pageURL(for: trimmed) else { throw SearchError.badQuery }

        var html = try await load(url)

        // Анти-бот заглушка: сохранить cookie и повторить, как это делает сама страница.
        if let token = challengeToken(in: html) {
            setChallengeCookie(token)
            html = try await load(url)
            if challengeToken(in: html) != nil { throw SearchError.botCheckFailed }
        }

        return try parse(html, query: trimmed, url: url)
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

    /// Значение `ca` со страницы-заглушки; nil — страница настоящая.
    private static func challengeToken(in html: String) -> String? {
        firstMatch(#"document\.cookie\s*=\s*\"ca=([0-9A-Za-z]+)"#, in: html)
            ?? firstMatch(#"name=['\"]ca['\"]\s+value=['\"]([0-9A-Za-z]+)['\"]"#, in: html)
    }

    private static func setChallengeCookie(_ token: String) {
        guard let cookie = HTTPCookie(properties: [
            .domain: "bkrs.info", .path: "/", .name: "ca", .value: token,
            .expires: Date().addingTimeInterval(86_000),
        ]) else { return }
        HTTPCookieStorage.shared.setCookie(cookie)
    }

    // MARK: Разбор страницы

    /// Кандидаты расположения частей статьи. Сайт менял разметку со временем,
    /// поэтому каждый элемент ищется по нескольким приметам.
    private static func parse(_ html: String, query: String, url: URL) throws -> SearchResult {
        let headword = divContent(in: html, where: #"id=['\"]ch['\"]"#)
            ?? divContent(in: html, where: #"id=['\"]ru_ru['\"]"#)
            ?? divContent(in: html, where: #"class=['\"]ch['\"]"#)
        let pinyin = divContent(in: html, where: #"class=['\"]py['\"]"#)
        let meaning = divContent(in: html, where: #"class=['\"]ru['\"]"#)
            ?? divContent(in: html, where: #"id=['\"]ru['\"]"#)
            ?? divContent(in: html, where: #"class=['\"]ch_ru['\"]"#)

        let related = relatedWords(in: html, excluding: query)

        if let meaning, !plainText(from: meaning).isEmpty {
            let word = headword.map { plainText(from: $0) } ?? query
            let entry = Entry(headword: word.isEmpty ? query : word,
                              pinyin: pinyin.map { plainText(from: $0) } ?? "",
                              meaningHTML: meaning,
                              meaningText: plainText(from: meaning),
                              sourceURL: url)
            return .found(entry, related: related)
        }

        // Статьи нет: сайт пишет об этом и предлагает разбор по иероглифам/похожие слова.
        if html.contains("такого слова нет") || html.contains("ничего не найдено") || !related.isEmpty {
            return .notFound(related: related)
        }
        throw SearchError.unrecognizedPage
    }

    /// Ссылки на другие статьи словаря на странице — подсказки и разбор по иероглифам.
    private static func relatedWords(in html: String, excluding query: String) -> [String] {
        var words: [String] = []
        var seen: Set<String> = [query]
        guard let regex = try? NSRegularExpression(
            pattern: #"<a[^>]+href=['\"][^'\"]*slovo\.php\?ch=[^'\"]*['\"][^>]*>(.*?)</a>"#,
            options: [.dotMatchesLineSeparators]) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        regex.enumerateMatches(in: html, range: range) { match, _, stop in
            guard let match, let r = Range(match.range(at: 1), in: html) else { return }
            let word = plainText(from: String(html[r]))
            if !word.isEmpty, word.count <= 12, !seen.contains(word) {
                seen.insert(word)
                words.append(word)
            }
            if words.count >= 20 { stop.pointee = true }
        }
        return words
    }

    // MARK: HTML-утилиты (без сторонних библиотек)

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    /// Внутренний HTML первого `<div>`, чей открывающий тег содержит `attributePattern`.
    /// Закрывающий тег ищется с учётом вложенных div.
    private static func divContent(in html: String, where attributePattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"<div[^>]*\#(attributePattern)[^>]*>"#, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let open = Range(match.range, in: html) else { return nil }

        var depth = 1
        var index = open.upperBound
        while let close = html.range(of: "</div", options: .caseInsensitive, range: index..<html.endIndex) {
            if let openTag = html.range(of: "<div", options: .caseInsensitive, range: index..<html.endIndex),
               openTag.lowerBound < close.lowerBound {
                depth += 1
                index = openTag.upperBound
            } else {
                depth -= 1
                if depth == 0 {
                    return String(html[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                index = close.upperBound
            }
        }
        return nil
    }

    /// Текст без тегов: <br> и блочные теги становятся переводами строк, сущности декодируются.
    static func plainText(from html: String) -> String {
        var text = html
        for pattern in [#"<br\s*/?>"#, #"<div[^>]*>"#, #"</div>"#, #"</p>"#, #"</li>"#] {
            text = text.replacingOccurrences(of: pattern, with: "\n", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        text = decodeEntities(text)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var result: [String] = []
        for line in lines where !(line.isEmpty && result.last?.isEmpty != false) {
            result.append(line)
        }
        while result.last?.isEmpty == true { result.removeLast() }
        while result.first?.isEmpty == true { result.removeFirst() }
        return result.joined(separator: "\n")
    }

    private static func decodeEntities(_ text: String) -> String {
        var result = text
        let named = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"]
        for (entity, value) in named { result = result.replacingOccurrences(of: entity, with: value) }
        while let match = firstMatch(#"&#(\d+);"#, in: result), let code = UInt32(match), let scalar = Unicode.Scalar(code) {
            result = result.replacingOccurrences(of: "&#\(match);", with: String(Character(scalar)))
        }
        return result
    }
}
