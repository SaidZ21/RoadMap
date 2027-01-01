import Foundation

/// Узел разобранной HTML-страницы: либо элемент, либо кусок текста.
final class HTMLNode {
    let tag: String
    let attributes: [String: String]
    /// Текст с раскрытыми сущностями; только у текстовых узлов (у них `tag` пустой).
    let text: String
    fileprivate(set) var children: [HTMLNode] = []

    fileprivate init(tag: String, attributes: [String: String] = [:]) {
        self.tag = tag
        self.attributes = attributes
        self.text = ""
    }

    fileprivate init(text: String) {
        self.tag = ""
        self.attributes = [:]
        self.text = text
    }

    var isText: Bool { tag.isEmpty }
    var id: String? { attributes["id"] }

    func hasClass(_ name: String) -> Bool {
        attributes["class"]?.split(whereSeparator: \.isWhitespace).contains { $0 == name } ?? false
    }

    /// Все вложенные элементы в порядке следования на странице, без самого узла.
    var descendants: [HTMLNode] {
        children.flatMap { [$0] + $0.descendants }
    }

    func first(where match: (HTMLNode) -> Bool) -> HTMLNode? {
        for child in children {
            if match(child) { return child }
            if let found = child.first(where: match) { return found }
        }
        return nil
    }

    func all(where match: (HTMLNode) -> Bool) -> [HTMLNode] { descendants.filter(match) }

    /// Текст узла: `<br>` и блочные элементы становятся переводами строк, пустые строки подряд схлопываются.
    var plainText: String {
        var raw = ""
        appendText(to: &raw)
        return HTMLDocument.tidyLines(raw)
    }

    fileprivate func appendText(to result: inout String) {
        if isText { result += text; return }
        if tag == "br" { result += "\n"; return }
        if HTMLDocument.hiddenTags.contains(tag) { return }
        let isBlock = HTMLDocument.blockTags.contains(tag)
        if isBlock { result += "\n" }
        for child in children { child.appendText(to: &result) }
        if isBlock { result += "\n" }
    }

    /// Разметка содержимого узла — для показа статьи с форматированием сайта.
    var innerHTML: String { children.map(\.outerHTML).joined() }

    private var outerHTML: String {
        if isText { return HTMLDocument.escape(text) }
        if HTMLDocument.hiddenTags.contains(tag) { return "" }
        let attrs = attributes.sorted { $0.key < $1.key }.map { " \($0.key)=\"\(HTMLDocument.escape($0.value))\"" }.joined()
        if HTMLDocument.voidTags.contains(tag) { return "<\(tag)\(attrs)>" }
        return "<\(tag)\(attrs)>\(innerHTML)</\(tag)>"
    }
}

/// Небольшой разборщик HTML: строит дерево и терпит незакрытые и лишние теги, как это делает браузер.
/// Нужен, чтобы искать части чужой страницы по структуре, а не по совпадению строк.
enum HTMLDocument {
    static let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]
    static let blockTags: Set<String> = ["address", "article", "blockquote", "dd", "div", "dl", "dt", "h1", "h2", "h3", "h4", "h5", "h6",
                                         "li", "ol", "p", "pre", "section", "table", "tr", "ul"]
    /// Содержимое этих элементов — не текст страницы.
    static let hiddenTags: Set<String> = ["script", "style"]
    /// Открытие такого тега закрывает предыдущий из списка, если тот не закрыли явно.
    private static let impliedEnd: [String: Set<String>] = [
        "li": ["li"], "p": ["p"], "tr": ["tr", "td", "th"], "td": ["td", "th"], "th": ["td", "th"],
        "dt": ["dt", "dd"], "dd": ["dt", "dd"], "option": ["option"],
    ]
    /// Дальше этих элементов неявное закрытие не распространяется (вложенная таблица не закрывает внешнюю).
    private static let scopes: Set<String> = ["table", "ul", "ol", "dl", "div", "body", "html"]

    static func parse(_ html: String) -> HTMLNode {
        let root = HTMLNode(tag: "#document")
        var stack = [root]
        var scanner = Cursor(html)

        func append(_ node: HTMLNode) { stack[stack.count - 1].children.append(node) }

        while !scanner.isAtEnd {
            let text = scanner.take(until: "<")
            if !text.isEmpty { append(HTMLNode(text: decodeEntities(text))) }
            if scanner.isAtEnd { break }

            if scanner.skip("<!--") {
                _ = scanner.take(untilText: "-->")
                _ = scanner.skip("-->")
            } else if scanner.skip("<!") || scanner.skip("<?") {
                _ = scanner.take(until: ">")
                _ = scanner.skip(">")
            } else if scanner.skip("</") {
                let name = scanner.takeName()
                _ = scanner.take(until: ">")
                _ = scanner.skip(">")
                if let index = stack.lastIndex(where: { $0.tag == name }), index > 0 { stack.removeSubrange(index...) }
            } else {
                _ = scanner.skip("<")
                let name = scanner.takeName()
                guard !name.isEmpty else { append(HTMLNode(text: "<")); continue }
                let (attributes, selfClosing) = scanner.takeAttributes()
                closeImplied(before: name, in: &stack)
                let node = HTMLNode(tag: name, attributes: attributes)
                append(node)
                if hiddenTags.contains(name) {
                    let body = scanner.take(untilText: "</" + name)
                    if !body.isEmpty { node.children.append(HTMLNode(text: body)) }
                }
                if !voidTags.contains(name), !selfClosing { stack.append(node) }
            }
        }
        return root
    }

    private static func closeImplied(before name: String, in stack: inout [HTMLNode]) {
        guard let closes = impliedEnd[name] else { return }
        var index = stack.count - 1
        while index > 0, !scopes.contains(stack[index].tag) {
            if closes.contains(stack[index].tag) { stack.removeSubrange(index...) }
            index -= 1
        }
    }

    static func tidyLines(_ text: String) -> String {
        var lines: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let clean = line.trimmingCharacters(in: .whitespaces)
            if clean.isEmpty, lines.last?.isEmpty != false { continue }
            lines.append(clean)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    static func escape(_ text: String) -> String {
        var result = ""
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default: result.append(character)
            }
        }
        return result
    }

    private static let entities: [String: String] = [
        "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "laquo": "«", "raquo": "»",
        "mdash": "—", "ndash": "–", "hellip": "…", "middot": "·", "bull": "•", "shy": "", "ensp": " ", "emsp": " ",
        "thinsp": " ", "rarr": "→", "larr": "←", "times": "×", "deg": "°",
    ]

    /// Сущность раскрывается один раз: `&amp;lt;` превращается в `&lt;`, а не в `<`.
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = text[...]
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            rest = rest[start...]
            guard let end = rest.prefix(12).firstIndex(of: ";"),
                  let value = entity(rest[rest.index(after: start)..<end]) else {
                result.append("&")
                rest = rest.dropFirst()
                continue
            }
            result += value
            rest = rest[rest.index(after: end)...]
        }
        return result + rest
    }

    private static func entity(_ name: Substring) -> String? {
        guard name.first == "#" else { return entities[String(name)] }
        let digits = name.dropFirst()
        let isHex = digits.first == "x" || digits.first == "X"
        guard let code = UInt32(isHex ? digits.dropFirst() : digits, radix: isHex ? 16 : 10),
              let scalar = Unicode.Scalar(code) else { return nil }
        return String(Character(scalar))
    }

    /// Чтение строки слева направо.
    private struct Cursor {
        private let characters: [Character]
        private var index = 0

        init(_ text: String) { characters = Array(text) }

        var isAtEnd: Bool { index >= characters.count }

        private func matches(_ text: [Character], at position: Int) -> Bool {
            guard position + text.count <= characters.count else { return false }
            for offset in text.indices where characters[position + offset].lowercased() != text[offset].lowercased() { return false }
            return true
        }

        mutating func skip(_ text: String) -> Bool {
            let pattern = Array(text)
            guard matches(pattern, at: index) else { return false }
            index += pattern.count
            return true
        }

        mutating func take(until stop: Character) -> String {
            let start = index
            while index < characters.count, characters[index] != stop { index += 1 }
            return String(characters[start..<index])
        }

        mutating func take(untilText stop: String) -> String {
            let pattern = Array(stop)
            let start = index
            while index < characters.count, !matches(pattern, at: index) { index += 1 }
            return String(characters[start..<index])
        }

        mutating func takeName() -> String {
            let start = index
            while index < characters.count, characters[index].isLetter || characters[index].isNumber || characters[index] == "-" || characters[index] == ":" { index += 1 }
            return String(characters[start..<index]).lowercased()
        }

        private mutating func skipSpaces() {
            while index < characters.count, characters[index].isWhitespace { index += 1 }
        }

        /// Атрибуты тега до `>` включительно.
        mutating func takeAttributes() -> (values: [String: String], selfClosing: Bool) {
            var values: [String: String] = [:]
            var selfClosing = false
            while true {
                skipSpaces()
                guard index < characters.count else { break }
                if characters[index] == ">" { index += 1; break }
                if characters[index] == "/" { selfClosing = true; index += 1; continue }
                selfClosing = false
                let start = index
                while index < characters.count, !characters[index].isWhitespace, !"=>/".contains(characters[index]) { index += 1 }
                if index == start { index += 1; continue }
                let name = String(characters[start..<index]).lowercased()
                skipSpaces()
                var value = ""
                if index < characters.count, characters[index] == "=" {
                    index += 1
                    skipSpaces()
                    if index < characters.count, characters[index] == "\"" || characters[index] == "'" {
                        let quote = characters[index]
                        index += 1
                        value = take(until: quote)
                        index += 1
                    } else {
                        let valueStart = index
                        while index < characters.count, !characters[index].isWhitespace, characters[index] != ">" { index += 1 }
                        value = String(characters[valueStart..<index])
                    }
                }
                if values[name] == nil { values[name] = HTMLDocument.decodeEntities(value) }
            }
            return (values, selfClosing)
        }
    }
}
