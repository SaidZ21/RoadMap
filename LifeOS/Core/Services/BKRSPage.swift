import Foundation

/// Разбор страницы словаря bkrs.info. Чистые функции: на входе HTML, сети здесь нет.
///
/// Разметка сайта:
/// - китайское слово — `#ch` (слово), `.py` (пиньинь), `.ru` (перевод);
/// - русское слово — `#ru_ru` (слово), сразу за ним `.ch_ru` (китайские переводы);
/// - слова нет — `#no-such-word`, а ниже для русского запроса блок «в китайских словах» `#xinsheng_fullsearch`,
///   для китайской фразы — «пословный перевод» `table.tbl_bywords`.
enum BKRSPage {
    private static let limit = 30

    static func parse(_ html: String, query: String, url: URL) throws -> BKRSService.SearchResult {
        let page = HTMLDocument.parse(html)
        let related = relatedWords(in: page, excluding: query)
        let fullText = fullTextMatches(in: page)
        let noSuchWord = page.first { $0.id == "no-such-word" } != nil

        if !noSuchWord, let entry = entry(in: page, query: query, url: url, fullText: fullText) {
            return .found(entry, related: related)
        }
        let byWords = wordByWord(in: page)
        if !byWords.isEmpty { return .matches(.wordByWord, byWords, related: related, sourceURL: url) }
        if !fullText.isEmpty { return .matches(.chineseForRussian, fullText, related: related, sourceURL: url) }

        if noSuchWord || !related.isEmpty || page.plainText.localizedCaseInsensitiveContains("такого слова нет") {
            return .notFound(related: related)
        }
        throw challengeToken(in: html).map(BKRSService.SearchError.challenge) ?? .unrecognizedPage
    }

    /// Значение cookie `ca`, которое просит поставить страница-заглушка; nil — страница настоящая.
    static func challengeToken(in html: String) -> String? {
        let page = HTMLDocument.parse(html)
        if let field = page.first(where: { $0.tag == "input" && $0.attributes["name"] == "ca" }),
           let value = field.attributes["value"], !value.isEmpty {
            return value
        }
        for script in page.all(where: { $0.tag == "script" }) {
            let code = script.children.map(\.text).joined()
            guard let cookie = code.range(of: "document.cookie") else { continue }
            // Именно присваивание `document.cookie = "ca=…"`: буквы «ca=» встречаются и в обычных скриптах страницы.
            let assigned = code[cookie.upperBound...].drop { $0.isWhitespace || $0 == "=" || $0 == "\"" || $0 == "'" }
            guard assigned.hasPrefix("ca=") else { continue }
            let value = assigned.dropFirst(3).prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }
            if !value.isEmpty { return String(value) }
        }
        return nil
    }

    // MARK: Части страницы

    private static func entry(in page: HTMLNode, query: String, url: URL, fullText: [BKRSService.Match]) -> BKRSService.Entry? {
        func text(_ node: HTMLNode?) -> String { node?.plainText ?? "" }

        if let meaning = page.first(where: { $0.tag == "div" && $0.hasClass("ru") }), !meaning.plainText.isEmpty {
            let word = text(page.first { $0.id == "ch" })
            return BKRSService.Entry(headword: word.isEmpty ? query : word,
                                     pinyin: text(page.first { $0.tag == "div" && $0.hasClass("py") }),
                                     meaningHTML: meaning.innerHTML, meaningText: meaning.plainText, sourceURL: url)
        }
        let nodes = page.descendants
        if let index = nodes.firstIndex(where: { $0.id == "ru_ru" }),
           let meaning = nodes[index...].first(where: { $0.hasClass("ch_ru") }), !meaning.plainText.isEmpty {
            let word = nodes[index].plainText
            var entry = BKRSService.Entry(headword: word.isEmpty ? query : word, pinyin: "",
                                          meaningHTML: meaning.innerHTML, meaningText: meaning.plainText, sourceURL: url)
            entry.chinese = merge(chineseTerms(in: meaning.plainText), fullText)
            return entry
        }
        return nil
    }

    /// «В китайских словах»: за каждой ссылкой `a.ch` до следующей такой же идёт её перевод.
    private static func fullTextMatches(in page: HTMLNode) -> [BKRSService.Match] {
        guard let block = page.first(where: { $0.id == "xinsheng_fullsearch" }) else { return [] }
        var found: [(hanzi: String, meaning: String)] = []
        func walk(_ node: HTMLNode) {
            if node.tag == "a", node.hasClass("ch") {
                found.append((node.plainText, ""))
            } else if node.isText {
                if !found.isEmpty { found[found.count - 1].meaning += node.text }
            } else {
                if !found.isEmpty { found[found.count - 1].meaning += " " }
                node.children.forEach(walk)
            }
        }
        walk(block)
        return found.filter { !$0.hanzi.isEmpty }.prefix(limit).map {
            BKRSService.Match(hanzi: $0.hanzi, pinyin: "", meaning: singleLine($0.meaning))
        }
    }

    /// «Пословный перевод»: в первой строке таблицы — слова, во второй под каждым пиньинь и перевод.
    private static func wordByWord(in page: HTMLNode) -> [BKRSService.Match] {
        guard let table = page.first(where: { $0.tag == "table" && $0.hasClass("tbl_bywords") }) else { return [] }
        let rows = table.all { $0.tag == "tr" }
        guard rows.count >= 2 else { return [] }
        let words = rows[0].all { $0.tag == "a" }.map(\.plainText)
        let cells = rows[1].all { $0.tag == "td" && $0.hasClass("td_trans") }
        return zip(words, cells).compactMap { word, cell in
            guard !word.isEmpty else { return nil }
            let pinyin = cell.first { $0.tag == "center" }?.plainText ?? ""
            var meaning = cell.plainText
            if !pinyin.isEmpty, meaning.hasPrefix(pinyin) {
                meaning = meaning.dropFirst(pinyin.count).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return BKRSService.Match(hanzi: word, pinyin: pinyin == "_" ? "" : pinyin, meaning: meaning)
        }
    }

    private static func relatedWords(in page: HTMLNode, excluding query: String) -> [String] {
        var seen: Set<String> = [query]
        let words = page.all { $0.tag == "a" && $0.attributes["href"]?.contains("slovo.php?ch=") == true }.map(\.plainText)
        return Array(words.filter { !$0.isEmpty && $0.count <= 12 && seen.insert($0).inserted }.prefix(20))
    }

    /// Китайские слова из перевода русского слова: «敬礼 jìnglǐ, 问候 wènhòu» → 敬礼, 问候.
    /// Строки-примеры «по-русски — по-китайски» пропускаются: в них целые фразы.
    private static func chineseTerms(in text: String) -> [BKRSService.Match] {
        var seen = Set<String>()
        return text.split(separator: "\n")
            .filter { !$0.contains(" - ") && !$0.contains(" — ") }
            .flatMap { $0.split { !Chinese.isHanzi($0) } }
            .map(String.init)
            .filter { $0.count <= 8 && seen.insert($0).inserted }
            .map { BKRSService.Match(hanzi: $0, pinyin: "", meaning: "") }
    }

    private static func merge(_ first: [BKRSService.Match], _ second: [BKRSService.Match]) -> [BKRSService.Match] {
        var seen = Set<String>()
        return Array((first + second).filter { seen.insert($0.hanzi).inserted }.prefix(limit))
    }

    private static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Части статьи, из которых собирается карточка.
enum DictionaryText {
    /// Отдельные значения слова: строки статьи без нумерации и примеров с иероглифами.
    static func senses(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(separator: "\n")
            .map { withoutNumbering(String($0)).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { line in line.contains(where: \.isLetter) && !Chinese.containsHanzi(line) && seen.insert(line).inserted }
    }

    /// Примеры: строки, где есть и китайский текст, и перевод на русский.
    static func examples(_ text: String) -> [String] {
        text.split(separator: "\n").map { withoutNumbering(String($0)) }
            .filter { line in Chinese.containsHanzi(line) && line.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } }
    }

    /// Короткий перевод для карточки: первые значения, примерно до 80 символов.
    static func short(_ text: String) -> String {
        var result = ""
        for sense in senses(text) {
            let next = result.isEmpty ? sense : result + "; " + sense
            if !result.isEmpty, next.count > 80 { break }
            result = next
            if result.count >= 40 { break }
        }
        return result.count > 80 ? String(result.prefix(80)) + "…" : result
    }

    /// Убирает «1)», «2.», «а)», «IV», «IV.» в начале строки.
    static func withoutNumbering(_ line: String) -> String {
        let text = line.trimmingCharacters(in: .whitespaces)
        let marker = text.prefix { !$0.isWhitespace }
        let body = marker.last == ")" || marker.last == "." ? marker.dropLast() : marker
        let closed = body.count < marker.count
        let isNumber = closed && !body.isEmpty && body.count <= 3 && body.allSatisfy { $0.isASCII && $0.isNumber }
        let isLetter = marker.last == ")" && body.count == 1 && body.allSatisfy(\.isLetter)
        let isRoman = !body.isEmpty && body.count <= 5 && body.allSatisfy { "IVX".contains($0) }
        if isNumber || isLetter || isRoman { return text.dropFirst(marker.count).trimmingCharacters(in: .whitespaces) }
        // Номер вплотную к тексту: «1)учиться».
        if let end = text.firstIndex(of: ")"), text[..<end].count <= 2, !text[..<end].isEmpty, text[..<end].allSatisfy(\.isNumber) {
            return text[text.index(after: end)...].trimmingCharacters(in: .whitespaces)
        }
        return text
    }
}
