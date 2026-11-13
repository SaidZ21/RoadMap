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
        /// Для русского слова — его китайские переводы (из статьи и из полнотекстового поиска сайта).
        var chinese: [Match] = []

        var isChinese: Bool { headword.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) } }
    }

    /// Китайское слово из списка: перевод русского слова на китайский или часть пословного разбора.
    struct Match: Sendable, Hashable, Identifiable {
        var hanzi: String
        var pinyin: String
        var meaning: String
        var id: String { hanzi + "|" + meaning }
    }

    enum MatchKind: Sendable {
        /// Русского слова нет отдельной статьёй — китайские слова, в переводе которых оно встречается.
        case chineseForRussian
        /// Китайской фразы нет целиком — перевод по частям.
        case wordByWord
    }

    enum SearchResult: Sendable {
        case found(Entry, related: [String])
        /// Статьи нет, но сайт нашёл перевод другим способом.
        case matches(MatchKind, [Match], related: [String], sourceURL: URL)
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
    ///
    /// Разметка bkrs.info (проверено на живых страницах):
    /// китайское слово — `#ch` (слово), `.py` (пиньинь), `.ru` (перевод);
    /// русское слово — `#ru_ru` (слово), сразу за ним `.ch_ru` (китайские переводы);
    /// слова нет — `#no-such-word`, а ниже: для русского запроса блок «в китайских словах»
    /// (`#xinsheng_fullsearch`: китайские слова, в переводе которых встречается запрос),
    /// для китайской фразы — «пословный перевод» (`table.tbl_bywords`).
    private static func parse(_ html: String, query: String, url: URL) throws -> SearchResult {
        let related = relatedWords(in: html, excluding: query)
        let fullText = fullTextMatches(in: html)
        let noSuchWord = html.range(of: #"id=['\"]no-such-word['\"]"#, options: .regularExpression) != nil

        if !noSuchWord {
            // Китайское слово
            if let meaning = divContent(in: html, where: #"class=['\"]ru['\"]"#), !plainText(from: meaning).isEmpty {
                let word = divContent(in: html, where: #"id=['\"]ch['\"]"#).map { plainText(from: $0) } ?? query
                let pinyin = divContent(in: html, where: #"class=['\"]py['\"]"#).map { plainText(from: $0) } ?? ""
                let entry = Entry(headword: word.isEmpty ? query : word, pinyin: pinyin, meaningHTML: meaning,
                                  meaningText: plainText(from: meaning), sourceURL: url)
                return .found(entry, related: related)
            }
            // Русское слово: перевод — первый `.ch_ru` после `#ru_ru`.
            if let ruRange = html.range(of: #"id=['\"]ru_ru['\"]"#, options: .regularExpression) {
                let tail = String(html[ruRange.upperBound...])
                let word = divContent(in: html, where: #"id=['\"]ru_ru['\"]"#).map { plainText(from: $0) } ?? query
                if let meaning = divContent(in: tail, where: #"class=['\"]ch_ru['\"]"#), !plainText(from: meaning).isEmpty {
                    var entry = Entry(headword: word.isEmpty ? query : word, pinyin: "", meaningHTML: meaning,
                                      meaningText: plainText(from: meaning), sourceURL: url)
                    entry.chinese = merge(chineseTerms(in: plainText(from: meaning)), fullText)
                    return .found(entry, related: related)
                }
            }
        }

        // Статьи нет — перевод, который сайт нашёл другим способом.
        let byWords = wordByWord(in: html)
        if !byWords.isEmpty { return .matches(.wordByWord, byWords, related: related, sourceURL: url) }
        if !fullText.isEmpty { return .matches(.chineseForRussian, fullText, related: related, sourceURL: url) }

        if noSuchWord || html.localizedCaseInsensitiveContains("такого слова нет")
            || html.localizedCaseInsensitiveContains("ничего не найдено") || !related.isEmpty {
            return .notFound(related: related)
        }
        throw SearchError.unrecognizedPage
    }

    /// «В китайских словах»: китайские слова, в переводе которых встречается русский запрос.
    private static func fullTextMatches(in html: String) -> [Match] {
        guard let block = divContent(in: html, where: #"id=['\"]xinsheng_fullsearch['\"]"#),
              let regex = try? NSRegularExpression(pattern: #"<a[^>]*class=['\"]ch['\"][^>]*>(.*?)</a>"#,
                                                   options: [.dotMatchesLineSeparators, .caseInsensitive]) else { return [] }
        let ns = block as NSString
        let found = regex.matches(in: block, range: NSRange(location: 0, length: ns.length))
        var result: [Match] = []
        for (index, match) in found.enumerated() {
            let hanzi = plainText(from: ns.substring(with: match.range(at: 1)))
            let start = match.range.location + match.range.length
            let end = index + 1 < found.count ? found[index + 1].range.location : ns.length
            let meaning = plainText(from: ns.substring(with: NSRange(location: start, length: max(0, end - start))))
                .replacingOccurrences(of: "\n", with: " ")
            if !hanzi.isEmpty { result.append(Match(hanzi: hanzi, pinyin: "", meaning: meaning)) }
            if result.count >= 30 { break }
        }
        return result
    }

    /// «Пословный перевод» китайской фразы: части фразы с пиньинем и переводом.
    private static func wordByWord(in html: String) -> [Match] {
        guard let tableStart = html.range(of: #"<table[^>]*class=['\"]tbl_bywords['\"]"#, options: .regularExpression),
              let tableEnd = html.range(of: "</table>", range: tableStart.upperBound..<html.endIndex) else { return [] }
        let table = String(html[tableStart.lowerBound..<tableEnd.lowerBound])
        let rows = table.components(separatedBy: "</tr>")
        guard rows.count >= 2,
              let anchor = try? NSRegularExpression(pattern: #"<a[^>]*>(.*?)</a>"#, options: [.dotMatchesLineSeparators]),
              let cell = try? NSRegularExpression(pattern: #"<td[^>]*td_trans[^>]*>(.*?)</td>"#, options: [.dotMatchesLineSeparators]),
              let center = try? NSRegularExpression(pattern: #"<center>(.*?)</center>"#, options: [.dotMatchesLineSeparators])
        else { return [] }
        func groups(_ regex: NSRegularExpression, _ text: String) -> [String] {
            let ns = text as NSString
            return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
        }
        let words = groups(anchor, rows[0]).map { plainText(from: $0) }
        let cells = groups(cell, rows[1])
        var result: [Match] = []
        for (word, html) in zip(words, cells) where !word.isEmpty {
            let pinyin = groups(center, html).first.map { plainText(from: $0) } ?? ""
            let rest = center.stringByReplacingMatches(in: html, range: NSRange(location: 0, length: (html as NSString).length), withTemplate: "")
            let meaning = plainText(from: rest)
            result.append(Match(hanzi: word, pinyin: pinyin == "_" ? "" : pinyin, meaning: meaning))
        }
        return result
    }

    /// Китайские слова из текста перевода русского слова («敬礼 jìnglǐ, 问候 wènhòu» → 敬礼, 问候).
    private static func chineseTerms(in text: String) -> [Match] {
        guard let regex = try? NSRegularExpression(pattern: "[\\u3400-\\u9FFF]+") else { return [] }
        var seen = Set<String>()
        var result: [Match] = []
        for line in text.components(separatedBy: "\n") {
            // Строки-примеры «по-русски — по-китайски» не берём: в них целые фразы.
            if line.contains(" - ") || line.contains(" — ") { continue }
            let lineNS = line as NSString
            for match in regex.matches(in: line, range: NSRange(location: 0, length: lineNS.length)) {
                let term = lineNS.substring(with: match.range)
                if term.count <= 8, seen.insert(term).inserted { result.append(Match(hanzi: term, pinyin: "", meaning: "")) }
            }
        }
        return result
    }

    private static func merge(_ first: [Match], _ second: [Match]) -> [Match] {
        var seen = Set(first.map(\.hanzi))
        var result = first
        for item in second where seen.insert(item.hanzi).inserted { result.append(item) }
        return Array(result.prefix(30))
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
