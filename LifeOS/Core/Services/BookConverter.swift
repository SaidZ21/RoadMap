import Foundation

/// Книга, преобразованная при импорте в набор HTML-глав для текстовой читалки (как распакованный EPUB).
struct ConvertedBook {
    var title: String
    var author: String
    /// Обложка — путь от папки content.
    var coverPath: String?
    var manifest: EPUBManifest
}

enum ConversionError: LocalizedError {
    case unreadable(String), empty

    var errorDescription: String? {
        switch self {
        case .unreadable(let what): "Не удалось прочитать файл \(what): он повреждён или имеет неверный формат."
        case .empty: "В файле не найден текст книги."
        }
    }
}

// MARK: Запись глав

/// Пишет главы книги в папку content: HTML-файлы с общим стилем, оглавление и размеры глав для manifest.json.
/// Читалка показывает их так же, как главы EPUB: страницами или лентой.
final class ChapterWriter {
    let content: URL
    private let language: String
    private(set) var spine: [String] = []
    private(set) var sizes: [Int] = []
    private(set) var toc: [TOCEntry] = []
    private var body = ""
    private var fileTitle = ""
    /// Символов текста (без пробелов) в текущем файле и во всей книге.
    private(set) var textLength = 0
    private(set) var totalText = 0

    init(content: URL, language: String = "ru") throws {
        self.content = content
        self.language = language
        let fm = FileManager.default
        try? fm.removeItem(at: content)
        try fm.createDirectory(at: content, withIntermediateDirectories: true)
        try Data(Self.stylesheet.utf8).write(to: content.appendingPathComponent("style.css"))
    }

    /// Файл, который пишется сейчас.
    var currentPath: String { String(format: "ch%04d.html", spine.count + 1) }

    var manifest: EPUBManifest { EPUBManifest(spine: spine, sizes: sizes, toc: toc) }

    func append(_ html: String) { body += html }

    /// Текст (экранируется) — учитывается в размере главы.
    func appendText(_ text: String) {
        body += Self.escape(text)
        countText(text)
    }

    /// Учесть в размере главы текст, уже записанный в виде HTML.
    func countText(_ text: String) {
        let visible = text.unicodeScalars.reduce(0) { $0 + (CharacterSet.whitespacesAndNewlines.contains($1) ? 0 : 1) }
        textLength += visible
        totalText += visible
    }

    func setTitleIfEmpty(_ title: String) {
        if fileTitle.isEmpty { fileTitle = Self.collapse(title) }
    }

    func addTOC(_ title: String, fragment: String, level: Int) {
        let clean = Self.collapse(title)
        guard !clean.isEmpty else { return }
        toc.append(TOCEntry(title: clean, path: currentPath, fragment: fragment, level: max(0, level)))
    }

    /// Закрывает текущий файл. Файл без текста и картинок не сохраняется.
    func finishFile() throws {
        let hasContent = textLength > 0 || body.contains("<img")
        let path = currentPath
        defer {
            body = ""
            fileTitle = ""
            textLength = 0
        }
        guard hasContent else {
            toc.removeAll { $0.path == path }
            return
        }
        let html = "<!DOCTYPE html>\n<html lang=\"\(language)\"><head><meta charset=\"utf-8\"><title>\(Self.escape(fileTitle))</title>"
            + "<link rel=\"stylesheet\" href=\"style.css\"></head>\n<body>\n" + body + "\n</body></html>\n"
        let data = Data(html.utf8)
        try data.write(to: content.appendingPathComponent(path), options: .atomic)
        spine.append(path)
        sizes.append(max(data.count, 1))
    }

    /// Правка готовых глав (подстановка ссылок и картинок после разбора всей книги).
    func rewriteFiles(_ transform: (String) -> String) throws {
        for (index, path) in spine.enumerated() {
            let url = content.appendingPathComponent(path)
            guard let html = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let updated = transform(html)
            guard updated != html else { continue }
            let data = Data(updated.utf8)
            try data.write(to: url, options: .atomic)
            sizes[index] = max(data.count, 1)
        }
    }

    // MARK: Текст

    static func escape(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out.append(contentsOf: "&amp;".unicodeScalars)
            case "<": out.append(contentsOf: "&lt;".unicodeScalars)
            case ">": out.append(contentsOf: "&gt;".unicodeScalars)
            case "\"": out.append(contentsOf: "&quot;".unicodeScalars)
            default:
                // Управляющие символы (кроме табуляции и переводов строк) в HTML не нужны.
                if scalar.value < 0x20, scalar != "\t", scalar != "\n", scalar != "\r" { continue }
                out.append(scalar)
            }
        }
        return String(out)
    }

    /// Пробелы и переводы строк — одним пробелом.
    static func collapse(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Оформление глав. Правила читалки (отступы абзацев, шрифт, цвета) задаются поверх, с !important,
    /// поэтому здесь — только то, чего в них нет: заголовки, стихи, эпиграфы, сноски.
    static let stylesheet = """
    h1,h2,h3,h4{text-align:center;line-height:1.3;margin:1.3em 0 0.9em;font-weight:600;}
    h1{font-size:1.45em;} h2{font-size:1.25em;} h3{font-size:1.12em;} h4{font-size:1.04em;}
    .subtitle{text-align:center !important;font-weight:600;text-indent:0 !important;margin:1em 0 !important;}
    .empty-line{height:1em;}
    .epigraph{margin:0.8em 0 1.4em 28%;font-style:italic;font-size:0.95em;}
    .cite{margin:1em 0 1em 1.2em;}
    .epigraph p,.cite p,.annotation p{text-indent:0 !important;}
    .text-author{text-align:right !important;font-style:italic;text-indent:0 !important;margin-top:0.3em !important;}
    .poem{margin:1em 0 1em 1.2em;}
    .stanza{margin:0 0 0.9em 0;-webkit-column-break-inside:avoid;break-inside:avoid;}
    .epigraph,.title-page{-webkit-column-break-inside:avoid;break-inside:avoid;}
    .v{text-indent:0 !important;margin:0 !important;text-align:left !important;}
    .poem-title{text-indent:0 !important;font-weight:600;}
    .date{text-align:right !important;font-style:italic;text-indent:0 !important;}
    .image{text-align:center;margin:1em 0;}
    .image img{max-width:100%;}
    a.note{text-decoration:none;font-size:0.75em;vertical-align:super;line-height:0;}
    .title-page{text-align:center;padding-top:2em;}
    .title-page p{text-indent:0 !important;text-align:center !important;}
    .title-page .author{font-size:1.1em;margin-bottom:1em !important;}
    .title-page .book-title{font-size:1.5em;font-weight:600;margin-bottom:2em !important;}
    .annotation{margin:1em 0;}
    .separator{text-align:center !important;text-indent:0 !important;margin:1em 0 !important;}
    table{border-collapse:collapse;margin:1em 0;}
    td,th{border:1px solid rgba(128,128,128,0.4);padding:4px 6px;}
    """
}

// MARK: Преобразование

/// Импорт книг, которые читалка не умеет открыть напрямую: FB2, TXT, DOCX, HTML.
/// Книга превращается в главы HTML (папка content) и manifest.json — дальше она читается как EPUB.
enum BookConverter {
    /// Порог, после которого новая глава начинается с ближайшего раздела, и предельный размер главы.
    static let sectionSplit = 1_500
    static let maxChapterText = 60_000

    // MARK: FB2

    static func convertFB2(_ data: Data, fallbackTitle: String, to content: URL) throws -> ConvertedBook {
        let xml = utf8XML(data)
        if let book = try? parseFB2(xml, fallbackTitle: fallbackTitle, content: content, lenient: false) {
            return book
        }
        // Нередкий случай — «почти XML»: голые &, сущности HTML (&nbsp;), мусорные символы.
        // Текст исправляется и разбирается ещё раз; если книга оборвана, берётся прочитанная часть.
        let repairedXML = Data(repaired(String(decoding: xml, as: UTF8.self)).utf8)
        return try parseFB2(repairedXML, fallbackTitle: fallbackTitle, content: content, lenient: true)
    }

    private static func parseFB2(_ data: Data, fallbackTitle: String, content: URL, lenient: Bool) throws -> ConvertedBook {
        let writer = try ChapterWriter(content: content, language: "ru")
        let handler = FB2Parser(writer: writer)
        let parser = XMLParser(data: data)
        parser.delegate = handler
        parser.shouldResolveExternalEntities = false
        let parsed = parser.parse()
        if let error = handler.writeError { throw error }
        if !parsed, !lenient || writer.totalText < 2_000 { throw ConversionError.unreadable("FB2") }
        try handler.finish()
        guard !writer.spine.isEmpty else { throw ConversionError.empty }
        let title = ChapterWriter.collapse(handler.title)
        return ConvertedBook(title: title.isEmpty ? fallbackTitle : title,
                             author: handler.authors.joined(separator: ", "),
                             coverPath: handler.coverID.flatMap { handler.images[$0] },
                             manifest: writer.manifest)
    }

    /// XML в UTF-8: книги в windows-1251 и других кодировках перекодируются, объявление кодировки правится.
    static func utf8XML(_ data: Data) -> Data {
        var data = data
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        var text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else {
            let head = String(decoding: data.prefix(256), as: UTF8.self)
            let declared = declaredEncoding(head)?.lowercased() ?? "utf-8"
            if declared == "utf-8" || declared == "utf8" {
                // Объявлен UTF-8, но байты не из него — частая ошибка: пробуется кириллица windows-1251.
                if String(data: data, encoding: .utf8) != nil { return Data(data) }
                text = String(data: data, encoding: .windowsCP1251)
            } else if let encoding = encoding(named: declared) {
                text = String(data: data, encoding: encoding)
            } else {
                return Data(data)
            }
        }
        guard var string = text else { return Data(data) }
        let prolog = string.startIndex..<(string.index(string.startIndex, offsetBy: 256, limitedBy: string.endIndex) ?? string.endIndex)
        if let range = string.range(of: #"encoding\s*=\s*["'][^"']*["']"#, options: .regularExpression, range: prolog) {
            string.replaceSubrange(range, with: "encoding=\"utf-8\"")
        }
        return Data(string.utf8)
    }

    private static func declaredEncoding(_ head: String) -> String? {
        guard let range = head.range(of: #"encoding\s*=\s*["']([^"']+)["']"#, options: .regularExpression) else { return nil }
        let match = String(head[range])
        guard let open = match.firstIndex(where: { $0 == "\"" || $0 == "'" }) else { return nil }
        return String(match[match.index(after: open)...].dropLast())
    }

    /// Кодировка по имени IANA («windows-1251», «koi8-r», «cp866»…).
    static func encoding(named name: String) -> String.Encoding? {
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    /// Исправление «почти XML»: сущности HTML — числовыми ссылками, одиночные & — экранированием,
    /// недопустимые управляющие символы — удалением.
    static func repaired(_ text: String) -> String {
        let named: [String: Int] = [
            "nbsp": 160, "laquo": 171, "raquo": 187, "mdash": 8212, "ndash": 8211, "hellip": 8230, "copy": 169,
            "reg": 174, "trade": 8482, "bull": 8226, "middot": 183, "ldquo": 8220, "rdquo": 8221, "bdquo": 8222,
            "lsquo": 8216, "rsquo": 8217, "sbquo": 8218, "shy": 173, "deg": 176, "plusmn": 177, "times": 215,
            "euro": 8364, "sect": 167, "para": 182, "frac12": 189, "frac14": 188, "frac34": 190, "iexcl": 161,
            "iquest": 191, "prime": 8242, "Prime": 8243, "minus": 8722, "thinsp": 8201, "ensp": 8194, "emsp": 8195,
            "acute": 180, "uml": 168, "cent": 162, "pound": 163, "yen": 165, "dagger": 8224, "Dagger": 8225, "larr": 8592,
            "rarr": 8594, "uarr": 8593, "darr": 8595, "harr": 8596, "le": 8804, "ge": 8805, "ne": 8800, "asymp": 8776,
        ]
        let xmlEntities: Set<String> = ["amp", "lt", "gt", "quot", "apos"]
        var out = String.UnicodeScalarView()
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if c.value < 0x20, c != "\t", c != "\n", c != "\r" { i += 1; continue }
            guard c == "&" else { out.append(c); i += 1; continue }
            // Сущность: &имя; или &#число;
            var j = i + 1
            var name = ""
            while j < scalars.count, j - i <= 12, scalars[j] != ";", scalars[j] != "&", scalars[j] != "<",
                  !CharacterSet.whitespacesAndNewlines.contains(scalars[j]) {
                name.unicodeScalars.append(scalars[j])
                j += 1
            }
            if j < scalars.count, scalars[j] == ";", !name.isEmpty {
                if xmlEntities.contains(name) || name.hasPrefix("#") {
                    out.append(contentsOf: "&\(name);".unicodeScalars)
                    i = j + 1
                    continue
                }
                if let code = named[name] {
                    out.append(contentsOf: "&#\(code);".unicodeScalars)
                    i = j + 1
                    continue
                }
            }
            out.append(contentsOf: "&amp;".unicodeScalars)
            i += 1
        }
        return String(out)
    }

    // MARK: Текст

    /// Простой текст: абзацы, главы по заголовкам вида «Глава 5», «Часть вторая», «IV».
    /// `linesAreParagraphs` — каждая строка уже абзац (текст из RTF и подобных форматов).
    static func convertText(_ text: String, title: String, to content: URL, linesAreParagraphs: Bool = false) throws -> ConvertedBook {
        let writer = try ChapterWriter(content: content, language: language(of: text))
        var headingNumber = 0
        for paragraph in paragraphs(text, linesAreParagraphs: linesAreParagraphs) {
            if isSeparator(paragraph) {
                writer.append("<p class=\"separator\">")
                writer.appendText(paragraph)
                writer.append("</p>\n")
            } else if isHeading(paragraph) {
                if writer.textLength >= sectionSplit { try writer.finishFile() }
                headingNumber += 1
                let anchor = "h\(headingNumber)"
                writer.addTOC(paragraph, fragment: writer.textLength == 0 ? "" : anchor, level: 0)
                writer.setTitleIfEmpty(paragraph)
                writer.append("<h2 id=\"\(anchor)\">")
                writer.appendText(paragraph)
                writer.append("</h2>\n")
            } else {
                if writer.textLength >= maxChapterText { try writer.finishFile() }
                writer.append("<p>")
                writer.appendText(paragraph)
                writer.append("</p>\n")
            }
        }
        try writer.finishFile()
        guard !writer.spine.isEmpty else { throw ConversionError.empty }
        return ConvertedBook(title: title, author: "", coverPath: nil, manifest: writer.manifest)
    }

    /// Текст из байтов: UTF-8/UTF-16 по метке или проверке, иначе однобайтовая кириллица —
    /// windows-1251, KOI8-R или CP866: выбирается та, где больше всего частых строчных русских букв.
    static func decodeText(_ data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16) ?? ""
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        let sample = data.prefix(60_000)
        let frequent = "оеаинтсрвлкм".unicodeScalars
        var best: (encoding: String.Encoding, score: Int)?
        let candidates: [String.Encoding] = [.windowsCP1251, encoding(named: "koi8-r"), encoding(named: "cp866")].compactMap { $0 }
        for candidate in candidates {
            guard let text = String(data: sample, encoding: candidate) else { continue }
            let score = text.unicodeScalars.reduce(0) { $0 + (frequent.contains($1) ? 1 : 0) }
            if score > (best?.score ?? -1) { best = (candidate, score) }
        }
        if let best, let full = String(data: data, encoding: best.encoding) { return full }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    static func language(of text: String) -> String {
        text.prefix(4_000).unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } ? "ru" : "en"
    }

    /// Абзацы простого текста. Если строки «жёстко» перенесены (одинаковой длины, абзацы разделены
    /// пустой строкой или отступом), строки абзаца склеиваются; иначе каждая строка — абзац.
    static func paragraphs(_ text: String, linesAreParagraphs: Bool = false) -> [String] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{0C}", with: "\n")
            .components(separatedBy: "\n")
        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmpty.isEmpty else { return [] }
        if linesAreParagraphs { return nonEmpty.map { ChapterWriter.collapse($0) } }

        let lengths = nonEmpty.map { $0.trimmingCharacters(in: .whitespaces).count }.sorted()
        let typical = lengths[lengths.count * 3 / 4]
        let nearTypical = nonEmpty.filter {
            let n = $0.trimmingCharacters(in: .whitespaces).count
            return n >= typical * 7 / 10 && n <= typical + 2
        }.count
        let openEnded = nonEmpty.filter { line in
            guard let last = line.trimmingCharacters(in: .whitespaces).last else { return false }
            return last.isLetter || last == "," || last == "-"
        }.count
        let wrapped = typical >= 45 && typical <= 110 && nearTypical * 10 >= nonEmpty.count * 5 && openEnded * 10 >= nonEmpty.count * 3
        guard wrapped else { return nonEmpty.map { ChapterWriter.collapse($0) } }

        var result: [String] = []
        var current = ""
        func flush() {
            let clean = ChapterWriter.collapse(current)
            if !clean.isEmpty { result.append(clean) }
            current = ""
        }
        var previousShort = false
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); previousShort = false; continue }
            let indented = raw.hasPrefix("  ") || raw.hasPrefix("\t")
            if indented || previousShort || isHeading(line) { flush() }
            if current.hasSuffix("-"), let first = line.first, first.isLowercase {
                current.removeLast()          // перенос слова: «соеди-» + «нение»
                current += line
            } else {
                current += current.isEmpty ? line : " " + line
            }
            let ends = line.last.map { ".!?…:»\"”".contains($0) } ?? false
            previousShort = line.count < typical * 7 / 10 && ends
            if isHeading(line) { flush(); previousShort = false }
        }
        flush()
        return result
    }

    /// «Глава 5», «ЧАСТЬ II», «Chapter 12: …» — слово с номером.
    private static let numberedHeading = try? NSRegularExpression(
        pattern: #"^(глава|часть|книга|том|раздел|chapter|part|book)\s+(\d{1,3}|(?-i:[IVXLCDM]{1,7}))(?=$|[\s.:,)—–-])"#,
        options: [.caseInsensitive])
    /// «Часть вторая», «Глава третья», «Том первый» — слово с порядковым числительным, и больше ничего.
    private static let ordinalHeading = try? NSRegularExpression(
        pattern: #"^(глава|часть|книга|том|раздел)\s+[а-яё]+(ая|ья|ой|ый|ий|ье|ое)\.?$"#, options: [.caseInsensitive])
    /// «Пролог», «Эпилог», «Предисловие» — одни на строке.
    private static let standaloneHeading = try? NSRegularExpression(
        pattern: #"^(пролог|эпилог|предисловие|послесловие|вступление|заключение|prologue|epilogue|introduction|preface|afterword)\.?$"#,
        options: [.caseInsensitive])

    /// Заголовок главы в простом тексте: «Глава 1», «ЧАСТЬ ВТОРАЯ», «Пролог», «IV», «12.».
    /// Строка, которая просто начинается со слова «глава» («глава семьи сказал…»), заголовком не считается.
    static func isHeading(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.count <= 80 else { return false }
        if text.range(of: #"^[IVXLC]{1,7}\.?$"#, options: .regularExpression) != nil { return true }
        if text.range(of: #"^\d{1,3}\.?$"#, options: .regularExpression) != nil { return true }
        let range = NSRange(text.startIndex..., in: text)
        for pattern in [numberedHeading, ordinalHeading, standaloneHeading] {
            if let pattern, pattern.firstMatch(in: text, range: range) != nil { return true }
        }
        return false
    }

    /// Разделитель сцен: «* * *», «***», «———».
    static func isSeparator(_ line: String) -> Bool {
        let text = line.replacingOccurrences(of: " ", with: "")
        return !text.isEmpty && text.count <= 12 && text.allSatisfy { "*-—–_~#=".contains($0) }
    }

    // MARK: DOCX

    /// Документ Word: абзацы, заголовки (по стилям «Заголовок 1…», «Heading 1…»), полужирный и курсив.
    static func convertDOCX(_ archive: ZipArchive, fallbackTitle: String, to content: URL) throws -> ConvertedBook {
        guard let entry = archive.entry(named: "word/document.xml"), let document = try? archive.extract(entry) else {
            throw ConversionError.unreadable("DOCX")
        }
        var levels: [String: Int] = [:]
        if let stylesEntry = archive.entry(named: "word/styles.xml"), let data = try? archive.extract(stylesEntry),
           let tree = XMLTreeNode.parse(data) {
            for style in tree.all("style") {
                guard let id = attribute(style.attributes, "styleId") else { continue }
                if let outline = style.first("outlineLvl").flatMap({ attribute($0.attributes, "val") }).flatMap(Int.init), outline < 6 {
                    levels[id] = outline + 1
                } else if let name = style.first("name").flatMap({ attribute($0.attributes, "val") }), let level = headingLevel(name) {
                    levels[id] = level
                }
            }
        }
        var title = "", author = ""
        if let coreEntry = archive.entry(named: "docProps/core.xml"), let data = try? archive.extract(coreEntry),
           let tree = XMLTreeNode.parse(data) {
            title = tree.first("title")?.deepText ?? ""
            author = tree.first("creator")?.deepText ?? ""
        }

        let handler = DOCXParser(levels: levels)
        let parser = XMLParser(data: document)
        parser.delegate = handler
        parser.shouldResolveExternalEntities = false
        guard parser.parse() || !handler.paragraphs.isEmpty else { throw ConversionError.unreadable("DOCX") }

        let text = handler.paragraphs.map(\.text).joined(separator: " ")
        let writer = try ChapterWriter(content: content, language: language(of: text))
        var headingNumber = 0
        for paragraph in handler.paragraphs {
            if paragraph.level > 0 {
                if paragraph.level <= 2, writer.textLength >= sectionSplit { try writer.finishFile() }
                headingNumber += 1
                let anchor = "h\(headingNumber)"
                if paragraph.level <= 2 {
                    writer.addTOC(paragraph.text, fragment: writer.textLength == 0 ? "" : anchor, level: paragraph.level - 1)
                }
                writer.setTitleIfEmpty(paragraph.text)
                let tag = "h\(min(paragraph.level + 1, 4))"
                writer.append("<\(tag) id=\"\(anchor)\">")
                writer.appendText(paragraph.text)
                writer.append("</\(tag)>\n")
            } else {
                if writer.textLength >= maxChapterText { try writer.finishFile() }
                writer.append("<p>" + paragraph.html + "</p>\n")
                writer.countText(paragraph.text)
            }
        }
        try writer.finishFile()
        guard !writer.spine.isEmpty else { throw ConversionError.empty }
        let cleanTitle = ChapterWriter.collapse(title)
        return ConvertedBook(title: cleanTitle.isEmpty ? fallbackTitle : cleanTitle, author: ChapterWriter.collapse(author),
                             coverPath: nil, manifest: writer.manifest)
    }

    /// «heading 2», «Заголовок 2», «Title» → уровень заголовка.
    static func headingLevel(_ styleName: String) -> Int? {
        let name = styleName.lowercased()
        if name == "title" || name == "название" || name == "заголовок" { return 1 }
        for prefix in ["heading", "заголовок"] where name.hasPrefix(prefix) {
            let digits = name.dropFirst(prefix.count).filter(\.isNumber)
            if let level = Int(digits), (1...6).contains(level) { return level }
        }
        return nil
    }

    static func attribute(_ attributes: [String: String], _ local: String) -> String? {
        for (key, value) in attributes where key == local || key.hasSuffix(":" + local) { return value }
        return nil
    }

    // MARK: HTML

    /// Веб-страница с книгой: открывается как одна глава, кодировка — из самой страницы.
    static func convertHTML(_ data: Data, fallbackTitle: String, to content: URL) throws -> ConvertedBook {
        let writer = try ChapterWriter(content: content)
        let path = writer.currentPath
        try data.write(to: content.appendingPathComponent(path), options: .atomic)
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251) ?? ""
        var title = ""
        if let open = text.range(of: "<title>", options: .caseInsensitive),
           let close = text.range(of: "</title>", options: .caseInsensitive, range: open.upperBound..<text.endIndex) {
            title = ChapterWriter.collapse(String(text[open.upperBound..<close.lowerBound]))
        }
        guard text.range(of: "<", options: .literal) != nil else { throw ConversionError.empty }
        let manifest = EPUBManifest(spine: [path], sizes: [max(data.count, 1)], toc: [])
        return ConvertedBook(title: title.isEmpty ? fallbackTitle : title, author: "", coverPath: nil, manifest: manifest)
    }
}

// MARK: Разбор FB2

/// Потоковый разбор FictionBook: описание (название, авторы, обложка, аннотация), тела книги
/// (основное и примечания), картинки в base64. Каждый раздел верхнего уровня — с новой главы,
/// вложенные — тоже, если текущая глава уже не пустая; слишком длинные разделы делятся по абзацам.
private final class FB2Parser: NSObject, XMLParserDelegate {
    let writer: ChapterWriter
    var title = ""
    var authors: [String] = []
    var coverID: String?
    /// id картинки → путь от папки content.
    var images: [String: String] = [:]
    var writeError: Error?

    private var annotation = ""
    private var ids: [String: String] = [:]
    private var notes: [String: String] = [:]

    private var stack: [String] = []
    private var closers: [String] = []
    private enum Output { case none, chapter, annotation }
    private var output = Output.none

    private var capture: String?
    private var authorParts: [String: String] = [:]

    private var bodyIndex = -1
    private var notesBody = false
    private var sectionDepth = 0
    private var openSections = 0
    private var sectionCounter = 0
    private var titleDepth = 0
    private var titleLines = 0
    private var titleText = ""
    private var pendingTOC: (fragment: String, level: Int)?

    private var noteID: String?
    private var noteDepth = 0
    private var noteText = ""

    private var binaryID: String?
    private var binaryType = ""
    private var binaryData = ""

    init(writer: ChapterWriter) {
        self.writer = writer
    }

    private static func local(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    private static func target(_ href: String?) -> String? {
        guard let href, href.hasPrefix("#"), href.count > 1 else { return nil }
        return String(href.dropFirst())
    }

    private func attr(_ attributes: [String: String], _ name: String) -> String? {
        BookConverter.attribute(attributes, name)
    }

    // MARK: Начало элемента

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = Self.local(elementName)
        let parent = stack.last ?? ""
        stack.append(name)
        var closer = ""
        defer { closers.append(closer) }

        if name == "binary" {
            binaryID = attr(attributes, "id")
            binaryType = attr(attributes, "content-type") ?? ""
            binaryData = ""
            return
        }
        if stack.contains("description") {
            guard stack.contains("title-info") else { return }
            if output == .annotation {
                let tags = tagsFor(name, parent: parent, attributes: attributes)
                annotation += tags.open
                closer = tags.close
                return
            }
            switch name {
            case "book-title", "first-name", "middle-name", "last-name", "nickname": capture = ""
            case "author": authorParts = [:]
            case "image" where parent == "coverpage": coverID = Self.target(attr(attributes, "href"))
            case "annotation": output = .annotation
            default: break
            }
            return
        }
        if name == "body" {
            bodyIndex += 1
            let bodyName = attr(attributes, "name") ?? ""
            notesBody = bodyIndex > 0 && !bodyName.isEmpty
            breakFile(reopen: false)
            if bodyIndex == 0 { writeTitlePage() }
            output = .chapter
            sectionDepth = 0
            openSections = 0
            return
        }
        guard output == .chapter else { return }

        switch name {
        case "section":
            let threshold = notesBody ? 80_000 : BookConverter.sectionSplit
            if writer.textLength >= threshold { breakFile(reopen: true) }
            sectionDepth += 1
            sectionCounter += 1
            let id = attr(attributes, "id")
            let anchor = id ?? "s\(sectionCounter)"
            if let id { ids[id] = writer.currentPath }
            let atStart = writer.textLength == 0
            writer.append("<div class=\"section\" id=\"\(ChapterWriter.escape(anchor))\">")
            openSections += 1
            closer = "</div>"
            pendingTOC = notesBody ? nil : (atStart ? "" : anchor, sectionDepth - 1)
            if notesBody, let id, noteID == nil {
                noteID = id
                noteDepth = sectionDepth
                noteText = ""
            }
        case "title":
            titleDepth += 1
            titleLines = 0
            titleText = ""
            let open: String
            if parent == "body" {
                open = "<h1 class=\"title\">"
                closer = "</h1>"
            } else if parent == "section" {
                let level = min(sectionDepth + 1, 4)
                open = "<h\(level) class=\"title\">"
                closer = "</h\(level)>"
            } else {
                open = "<p class=\"poem-title\">"
                closer = "</p>"
            }
            writer.append(open)
        case "p" where titleDepth > 0:
            if titleLines > 0 { writer.append("<br>") }
            titleLines += 1
            if !titleText.isEmpty { titleText += " " }
        case "empty-line" where titleDepth > 0:
            writer.append("<br>")
        default:
            if let id = attr(attributes, "id") { ids[id] = writer.currentPath }
            let tags = tagsFor(name, parent: parent, attributes: attributes)
            writer.append(tags.open)
            closer = tags.close
        }
    }

    /// HTML для элементов FB2, общих для глав и аннотации.
    private func tagsFor(_ name: String, parent: String, attributes: [String: String]) -> (open: String, close: String) {
        let id = attr(attributes, "id").map { " id=\"\(ChapterWriter.escape($0))\"" } ?? ""
        switch name {
        case "p": return ("<p\(id)>", "</p>\n")
        case "v": return ("<p class=\"v\"\(id)>", "</p>\n")
        case "stanza": return ("<div class=\"stanza\">", "</div>\n")
        case "poem": return ("<div class=\"poem\"\(id)>", "</div>\n")
        case "epigraph": return ("<blockquote class=\"epigraph\"\(id)>", "</blockquote>\n")
        case "cite": return ("<blockquote class=\"cite\"\(id)>", "</blockquote>\n")
        case "annotation": return ("<div class=\"annotation\">", "</div>\n")
        case "text-author": return ("<p class=\"text-author\">", "</p>\n")
        case "date": return ("<p class=\"date\">", "</p>\n")
        case "subtitle": return ("<p class=\"subtitle\"\(id)>", "</p>\n")
        case "empty-line": return ("<div class=\"empty-line\"></div>\n", "")
        case "emphasis": return ("<em>", "</em>")
        case "strong": return ("<strong>", "</strong>")
        case "strikethrough": return ("<s>", "</s>")
        case "sub": return ("<sub>", "</sub>")
        case "sup": return ("<sup>", "</sup>")
        case "code": return ("<code>", "</code>")
        case "style": return ("<span>", "</span>")
        case "table": return ("<table>", "</table>\n")
        case "tr": return ("<tr>", "</tr>\n")
        case "th", "td":
            var extra = ""
            for key in ["colspan", "rowspan"] {
                if let value = attr(attributes, key), Int(value) != nil { extra += " \(key)=\"\(value)\"" }
            }
            return ("<\(name)\(extra)>", "</\(name)>")
        case "a":
            let href = attr(attributes, "href") ?? ""
            let isNote = attr(attributes, "type") == "note"
            if let target = Self.target(href) {
                return ("<a href=\"lifeos-ref:\(ChapterWriter.escape(target))\"\(isNote ? " class=\"note\"" : "")>", "</a>")
            }
            if href.hasPrefix("http") {
                return ("<a href=\"\(ChapterWriter.escape(href))\">", "</a>")
            }
            return ("", "")
        case "image":
            guard let target = Self.target(attr(attributes, "href")) else { return ("", "") }
            let img = "<img src=\"lifeos-img:\(ChapterWriter.escape(target))\" alt=\"\">"
            let block = ["section", "body", "epigraph", "cite", "poem", "stanza", "annotation"].contains(parent)
            return (block ? "<div class=\"image\">\(img)</div>\n" : img, "")
        default:
            return ("", "")
        }
    }

    // MARK: Текст

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if binaryID != nil {
            binaryData += string
            return
        }
        if capture != nil {
            capture! += string
            return
        }
        switch output {
        case .annotation:
            annotation += ChapterWriter.escape(string)
        case .chapter:
            writer.appendText(string)
            if titleDepth > 0 { titleText += string }
            if noteID != nil, titleDepth == 0 { noteText += string }
        case .none:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
    }

    // MARK: Конец элемента

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = Self.local(elementName)
        guard !stack.isEmpty else { return }
        stack.removeLast()
        let closer = closers.popLast() ?? ""
        let parent = stack.last ?? ""

        if name == "binary" {
            saveBinary()
            return
        }
        if name == "description" || stack.contains("description") {
            endDescriptionElement(name, closer: closer)
            return
        }
        guard output == .chapter else { return }
        writer.append(closer)

        switch name {
        case "title":
            titleDepth = max(0, titleDepth - 1)
            if parent == "section", let pending = pendingTOC {
                writer.addTOC(titleText, fragment: pending.fragment, level: pending.level)
                pendingTOC = nil
            } else if parent == "body", notesBody {
                writer.addTOC(titleText, fragment: "", level: 0)
            }
            if parent == "section" || parent == "body" { writer.setTitleIfEmpty(titleText) }
        case "section":
            openSections = max(0, openSections - 1)
            if let id = noteID, sectionDepth == noteDepth {
                notes[id] = ChapterWriter.collapse(noteText)
                noteID = nil
            }
            sectionDepth = max(0, sectionDepth - 1)
            pendingTOC = nil
        case "body":
            breakFile(reopen: false)
            output = .none
        case "p" where noteID != nil, "v" where noteID != nil:
            noteText += " "
        case "p", "poem", "cite", "table", "subtitle", "empty-line", "image", "epigraph":
            // Очень длинный раздел без подразделов делится по абзацам.
            if parent == "section" || parent == "body", writer.textLength >= BookConverter.maxChapterText {
                breakFile(reopen: true)
            }
        default:
            break
        }
    }

    private func endDescriptionElement(_ name: String, closer: String) {
        if output == .annotation {
            if name == "annotation" { output = .none } else { annotation += closer }
            return
        }
        switch name {
        case "book-title":
            if let value = capture { title = value }
            capture = nil
        case "first-name", "middle-name", "last-name", "nickname":
            if let value = capture { authorParts[name] = ChapterWriter.collapse(value) }
            capture = nil
        case "author":
            guard stack.contains("title-info") else { return }
            let full = ["first-name", "middle-name", "last-name"].compactMap { authorParts[$0] }.filter { !$0.isEmpty }.joined(separator: " ")
            let author = full.isEmpty ? (authorParts["nickname"] ?? "") : full
            if !author.isEmpty, !authors.contains(author) { authors.append(author) }
        default:
            break
        }
    }

    // MARK: Главы

    /// Закрыть текущую главу и начать новую; открытые разделы продолжаются в новой главе.
    private func breakFile(reopen: Bool) {
        let open = reopen ? openSections : 0
        for _ in 0..<openSections { writer.append("</div>") }
        do {
            try writer.finishFile()
        } catch {
            writeError = writeError ?? error
        }
        for _ in 0..<open { writer.append("<div class=\"section\">") }
        if !reopen { openSections = 0 }
    }

    /// Первая глава — название, автор и аннотация, если она есть.
    private func writeTitlePage() {
        let cleanAnnotation = annotation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAnnotation.isEmpty else { return }
        writer.append("<div class=\"title-page\">")
        if !authors.isEmpty {
            writer.append("<p class=\"author\">")
            writer.appendText(authors.joined(separator: ", "))
            writer.append("</p>")
        }
        if !title.isEmpty {
            writer.append("<p class=\"book-title\">")
            writer.appendText(ChapterWriter.collapse(title))
            writer.append("</p>")
        }
        writer.append("</div>\n<div class=\"annotation\">" + cleanAnnotation + "</div>\n")
        writer.countText(cleanAnnotation)
        writer.addTOC("О книге", fragment: "", level: 0)
        writer.setTitleIfEmpty("О книге")
        do { try writer.finishFile() } catch { writeError = writeError ?? error }
    }

    private func saveBinary() {
        defer {
            binaryID = nil
            binaryData = ""
        }
        guard let id = binaryID,
              let data = Data(base64Encoded: binaryData, options: .ignoreUnknownCharacters), !data.isEmpty else { return }
        let name = "images/img\(images.count + 1).\(Self.imageExtension(binaryType, data))"
        let url = writer.content.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? data.write(to: url)) != nil { images[id] = name }
    }

    private static func imageExtension(_ type: String, _ data: Data) -> String {
        let lower = type.lowercased()
        if lower.contains("png") || data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if lower.contains("gif") || data.starts(with: [0x47, 0x49, 0x46]) { return "gif" }
        if lower.contains("svg") { return "svg" }
        if lower.contains("webp") { return "webp" }
        return "jpg"
    }

    /// После разбора: закрыть незавершённую главу (книга могла оборваться), подставить картинки и ссылки.
    func finish() throws {
        if output == .chapter { breakFile(reopen: false) }
        if let writeError { throw writeError }
        let images = self.images, ids = self.ids, notes = self.notes
        try writer.rewriteFiles { html in
            guard html.contains("lifeos-") else { return html }
            var result = Self.replace(html, pattern: #"<img src="lifeos-img:([^"]*)" alt="">"#) { id in
                images[Self.unescape(id)].map { "<img src=\"\($0)\" alt=\"\">" } ?? ""
            }
            result = Self.replace(result, pattern: #"href="lifeos-ref:([^"]*)""#) { escapedID in
                let id = Self.unescape(escapedID)
                var link = "href=\"" + (ids[id].map { "\($0)#\(escapedID)" } ?? "#\(escapedID)") + "\""
                if let note = notes[id], !note.isEmpty { link += " data-note=\"\(ChapterWriter.escape(note))\"" }
                return link
            }
            return result
        }
    }

    private static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func replace(_ text: String, pattern: String, with transform: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            result += transform(ns.substring(with: match.range(at: 1)))
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}

// MARK: Разбор DOCX

/// Абзацы document.xml: текст прогонов с полужирным и курсивом, уровень заголовка по стилю.
private final class DOCXParser: NSObject, XMLParserDelegate {
    struct Paragraph {
        var level: Int
        var html: String
        var text: String
    }

    let levels: [String: Int]
    var paragraphs: [Paragraph] = []

    private var inParagraph = false
    private var inParagraphProps = false
    private var inRunProps = false
    private var inText = false
    private var level = 0
    private var html = ""
    private var text = ""
    private var runText = ""
    private var bold = false
    private var italic = false

    init(levels: [String: Int]) {
        self.levels = levels
    }

    private static func local(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    private static func isOn(_ attributes: [String: String]) -> Bool {
        let value = BookConverter.attribute(attributes, "val") ?? "true"
        return value != "0" && value != "false" && value != "none"
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        switch Self.local(elementName) {
        case "p":
            inParagraph = true
            level = 0
            html = ""
            text = ""
        case "pPr": inParagraphProps = true
        case "pStyle" where inParagraphProps:
            if let id = BookConverter.attribute(attributes, "val") {
                level = levels[id] ?? BookConverter.headingLevel(id) ?? level
            }
        case "outlineLvl" where inParagraphProps:
            if let value = BookConverter.attribute(attributes, "val").flatMap(Int.init), value < 6 { level = value + 1 }
        case "r":
            bold = false
            italic = false
            runText = ""
        case "rPr": inRunProps = true
        case "b" where inRunProps: bold = Self.isOn(attributes)
        case "i" where inRunProps: italic = Self.isOn(attributes)
        case "t": inText = true
        case "tab" where inParagraph && !inParagraphProps: runText += " "
        case "br", "cr":
            guard inParagraph, BookConverter.attribute(attributes, "type") != "page" else { break }
            flushRun()
            html += "<br>"
            text += " "
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { runText += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch Self.local(elementName) {
        case "pPr": inParagraphProps = false
        case "rPr": inRunProps = false
        case "t": inText = false
        case "r": flushRun()
        case "p":
            flushRun()
            inParagraph = false
            let clean = ChapterWriter.collapse(text)
            if !clean.isEmpty { paragraphs.append(Paragraph(level: level, html: html, text: clean)) }
        default: break
        }
    }

    private func flushRun() {
        guard !runText.isEmpty else { return }
        var piece = ChapterWriter.escape(runText)
        if italic { piece = "<em>" + piece + "</em>" }
        if bold { piece = "<strong>" + piece + "</strong>" }
        html += piece
        text += runText
        runText = ""
    }
}
