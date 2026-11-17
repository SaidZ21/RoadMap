// Проверка BookConverter (FB2, TXT, DOCX) без Xcode-проекта:
// swiftc LifeOS/Core/Services/BookConverter.swift LifeOS/Core/Services/EPUBParser.swift \
//   LifeOS/Core/Services/ZipArchive.swift tools/ConverterTests/main.swift -o converter-tests && ./converter-tests
import Foundation

var failures = 0
func expect(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition { failures += 1; print("FAIL line \(line): \(message)") }
}

func tempDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("converter-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func chapters(_ book: ConvertedBook, in content: URL) -> [String] {
    book.manifest.spine.map { (try? String(contentsOf: content.appendingPathComponent($0), encoding: .utf8)) ?? "" }
}

let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
let sentence = "Это предложение повторяется, чтобы глава была достаточно длинной для проверки разбиения. "
let long = String(repeating: sentence, count: 25)

func fb2(encoding: String = "utf-8", chapterTwo: String = "Текст второй главы.", extra: String = "") -> String {
    """
    <?xml version="1.0" encoding="\(encoding)"?>
    <FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink">
    <description><title-info><genre>prose</genre>
    <author><first-name>Лев</first-name><middle-name>Николаевич</middle-name><last-name>Толстой</last-name></author>
    <book-title>Тестовая книга</book-title>
    <annotation><p>Короткая <emphasis>аннотация</emphasis>.</p></annotation>
    <coverpage><image l:href="#cover.png"/></coverpage><lang>ru</lang></title-info>
    <document-info><author><nickname>Верстальщик</nickname></author></document-info></description>
    <body><title><p>Лев Толстой</p><p>Тестовая книга</p></title>
    <epigraph><p>Эпиграф к книге.</p><text-author>Автор эпиграфа</text-author></epigraph>
    <section><title><p>Часть первая</p></title>
    <section><title><p>Глава 1</p></title><p>\(long)</p>
    <p>Текст со сноской<a l:href="#n1" type="note">[1]</a> и <strong>важным</strong> словом.\(extra)</p><empty-line/>
    <poem><stanza><v>Строка стиха</v><v>Вторая строка</v></stanza></poem>
    <image l:href="#pic.png"/></section>
    <section><title><p>Глава 2</p></title><p>\(chapterTwo)</p></section>
    </section></body>
    <body name="notes"><title><p>Примечания</p></title>
    <section id="n1"><title><p>1</p></title><p>Текст примечания.</p></section></body>
    <binary id="cover.png" content-type="image/png">\(png)</binary>
    <binary id="pic.png" content-type="image/png">\(png)</binary>
    </FictionBook>
    """
}

// FB2: метаданные, главы, оглавление, сноски, картинки, обложка.
do {
    let content = tempDirectory()
    let book = try BookConverter.convertFB2(Data(fb2().utf8), fallbackTitle: "file", to: content)
    expect(book.title == "Тестовая книга", "title: \(book.title)")
    expect(book.author == "Лев Николаевич Толстой", "author: \(book.author)")
    expect(book.coverPath == "images/img1.png", "cover: \(book.coverPath ?? "nil")")
    if let cover = book.coverPath { expect(FileManager.default.fileExists(atPath: content.appendingPathComponent(cover).path), "cover file") }
    expect(book.manifest.spine.count == 4, "spine: \(book.manifest.spine)")
    let titles = book.manifest.toc.map(\.title)
    expect(titles == ["О книге", "Часть первая", "Глава 1", "Глава 2", "Примечания"], "toc: \(titles)")
    let toc = Dictionary(book.manifest.toc.map { ($0.title, $0) }, uniquingKeysWith: { a, _ in a })
    expect(toc["Глава 1"]?.path != toc["Глава 2"]?.path, "chapters 1 and 2 in different files")
    expect(toc["Глава 2"]?.fragment == "", "chapter 2 starts its file")
    expect(toc["Глава 1"]?.level == 1 && toc["Часть первая"]?.level == 0, "toc levels")
    expect(book.manifest.sizes.count == book.manifest.spine.count && book.manifest.sizes.allSatisfy { $0 > 0 }, "sizes")
    let html = chapters(book, in: content)
    let all = html.joined()
    expect(!all.contains("lifeos-"), "placeholders replaced")
    expect(html[0].contains("аннотация") && html[0].contains("Тестовая книга"), "title page with annotation")
    expect(html[1].contains("<strong>важным</strong>"), "inline formatting")
    expect(html[1].contains("data-note=\"Текст примечания.\""), "note text in link: \(html[1].components(separatedBy: "note").count)")
    expect(html[1].contains("href=\"ch0004.html#n1\""), "note link target")
    expect(html[1].contains("class=\"v\""), "verse lines")
    expect(html[1].contains("<img src=\"images/img2.png\""), "image")
    expect(html[1].contains("blockquote class=\"epigraph\""), "epigraph")
    expect(html[2].contains("Текст второй главы."), "chapter 2 text")
    expect(html[3].contains("id=\"n1\""), "note anchor")
    expect(html.allSatisfy { $0.contains("<link rel=\"stylesheet\" href=\"style.css\">") }, "stylesheet link")
    expect(FileManager.default.fileExists(atPath: content.appendingPathComponent("style.css").path), "style.css")
    // Разделы в главе 3 открываются заново: теги разделов сбалансированы.
    for (index, page) in html.enumerated() {
        let opens = page.components(separatedBy: "<div").count - 1
        let closes = page.components(separatedBy: "</div>").count - 1
        expect(opens == closes, "balanced divs in chapter \(index + 1): \(opens) vs \(closes)")
    }
} catch {
    expect(false, "fb2 conversion threw \(error)")
}

// FB2 в windows-1251.
do {
    let content = tempDirectory()
    guard let data = fb2(encoding: "windows-1251").data(using: .windowsCP1251) else { fatalError("cp1251") }
    let book = try BookConverter.convertFB2(data, fallbackTitle: "file", to: content)
    expect(book.title == "Тестовая книга", "cp1251 title: \(book.title)")
    expect(chapters(book, in: content)[2].contains("Текст второй главы."), "cp1251 text")
} catch {
    expect(false, "cp1251 fb2 threw \(error)")
}

// «Почти XML»: голый амперсанд и сущности HTML.
do {
    let content = tempDirectory()
    let book = try BookConverter.convertFB2(Data(fb2(chapterTwo: "Том & Джерри&nbsp;— &laquo;друзья&raquo;").utf8), fallbackTitle: "file", to: content)
    let text = chapters(book, in: content)[2]
    expect(text.contains("Том &amp; Джерри\u{00A0}— «друзья»"), "repaired entities: \(text)")
} catch {
    expect(false, "broken fb2 threw \(error)")
}

// Оборванный файл: берётся прочитанная часть.
do {
    let content = tempDirectory()
    let full = fb2()
    guard let marker = full.range(of: "Текст со сноской") else { fatalError("marker") }
    let cut = String(full[..<marker.upperBound])
    let book = try BookConverter.convertFB2(Data(cut.utf8), fallbackTitle: "Оборванная", to: content)
    expect(!book.manifest.spine.isEmpty, "truncated: something converted")
    expect(chapters(book, in: content).joined().contains(sentence.trimmingCharacters(in: .whitespaces)), "truncated: first chapter kept")
} catch {
    expect(false, "truncated fb2 threw \(error)")
}

// Длинный раздел без подразделов делится на главы по абзацам.
do {
    let content = tempDirectory()
    let paragraphs = String(repeating: "<p>\(long)</p>\n", count: 40)
    let xml = """
    <?xml version="1.0" encoding="utf-8"?><FictionBook><description><title-info><book-title>Большая</book-title></title-info></description>
    <body><section><title><p>Единственная глава</p></title>\(paragraphs)</section></body></FictionBook>
    """
    let book = try BookConverter.convertFB2(Data(xml.utf8), fallbackTitle: "file", to: content)
    expect(book.manifest.spine.count >= 2, "long section split: \(book.manifest.spine.count)")
    expect(book.manifest.toc.map(\.title) == ["Единственная глава"], "long section toc")
} catch {
    expect(false, "long fb2 threw \(error)")
}

// Не FB2 вовсе.
do {
    _ = try BookConverter.convertFB2(Data("просто текст без разметки".utf8), fallbackTitle: "x", to: tempDirectory())
    expect(false, "plain text must not convert as fb2")
} catch {}

// TXT: строки с жёстким переносом, главы по заголовкам.
do {
    func wrap(_ text: String, width: Int = 70) -> [String] {
        var lines: [String] = [], line = ""
        for word in text.split(separator: " ") {
            if line.count + word.count + 1 > width { lines.append(line); line = "" }
            line += line.isEmpty ? String(word) : " " + word
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }
    var lines: [String] = ["Глава 1", ""]
    for _ in 0..<3 { lines += wrap(long); lines.append("") }
    lines += ["Глава 2", ""]
    lines += wrap("Начало второй главы. " + long)
    let text = lines.joined(separator: "\r\n")
    let paragraphs = BookConverter.paragraphs(text)
    expect(paragraphs.count == 6, "txt paragraphs: \(paragraphs.count)")
    expect(paragraphs.first == "Глава 1" && paragraphs[1].hasPrefix(sentence.trimmingCharacters(in: .whitespaces)), "txt paragraph join")
    let content = tempDirectory()
    let book = try BookConverter.convertText(text, title: "Текст", to: content)
    expect(book.manifest.toc.map(\.title) == ["Глава 1", "Глава 2"], "txt toc: \(book.manifest.toc.map(\.title))")
    expect(book.manifest.spine.count == 2, "txt chapters: \(book.manifest.spine.count)")
    expect(chapters(book, in: content)[1].contains("<h2 id=\"h2\">Глава 2</h2>"), "txt heading")
} catch {
    expect(false, "txt threw \(error)")
}

// TXT: строка — абзац (без жёсткого переноса), разделитель сцен.
do {
    let text = "Первый абзац короткий.\nВторой абзац.\n* * *\nТретий."
    expect(BookConverter.paragraphs(text) == ["Первый абзац короткий.", "Второй абзац.", "* * *", "Третий."], "line paragraphs")
    expect(BookConverter.isSeparator("* * *") && !BookConverter.isSeparator("Текст"), "separator")
}

// Заголовки простого текста.
do {
    expect(BookConverter.isHeading("Глава 1"), "Глава 1")
    expect(BookConverter.isHeading("ЧАСТЬ ВТОРАЯ"), "ЧАСТЬ ВТОРАЯ")
    expect(BookConverter.isHeading("Chapter 12"), "Chapter 12")
    expect(BookConverter.isHeading("IV"), "IV")
    expect(BookConverter.isHeading("12."), "12.")
    expect(!BookConverter.isHeading("Главный герой вошёл в комнату."), "not heading: sentence")
    expect(!BookConverter.isHeading("глава была достаточно длинной для проверки разбиения. Это предложение"), "not heading: wrapped line")
    expect(!BookConverter.isHeading("Часть денег он отдал брату"), "not heading: часть денег")
    expect(BookConverter.isHeading("Глава 1. Утро") && BookConverter.isHeading("Часть II") && BookConverter.isHeading("Глава третья"), "numbered/ordinal headings")
    expect(BookConverter.isHeading("Пролог") && BookConverter.isHeading("ЭПИЛОГ."), "standalone headings")
    expect(!BookConverter.isHeading("Глава семьи долго молчал, а потом сказал всем, что завтра они уезжают из этого города навсегда."), "not heading: long")
}

// Кодировки простого текста.
do {
    let sample = "Привет! Как дела? Это проверка кодировки русского текста: съешь же ещё этих мягких французских булок."
    expect(BookConverter.decodeText(Data(sample.utf8)) == sample, "utf8")
    if let data = sample.data(using: .windowsCP1251) { expect(BookConverter.decodeText(data) == sample, "cp1251") }
    if let koi = BookConverter.encoding(named: "koi8-r"), let data = sample.data(using: koi) {
        expect(BookConverter.decodeText(data) == sample, "koi8-r")
    } else {
        expect(false, "koi8-r encoding unavailable")
    }
    if let dos = BookConverter.encoding(named: "cp866"), let data = sample.data(using: dos) {
        expect(BookConverter.decodeText(data) == sample, "cp866")
    }
    var utf16 = Data([0xFF, 0xFE])
    utf16.append(sample.data(using: .utf16LittleEndian)!)
    expect(BookConverter.decodeText(utf16) == sample, "utf16 bom")
}

// DOCX: заголовки по стилям, полужирный и курсив, свойства документа.
do {
    func storedZip(_ files: [(String, String)]) -> Data {
        var out = Data(), central = Data()
        func u16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF)) }
        func u32(_ v: Int, _ d: inout Data) { for i in 0..<4 { d.append(UInt8((v >> (8 * i)) & 0xFF)) } }
        for (name, text) in files {
            let data = Data(text.utf8), nameData = Data(name.utf8), offset = out.count
            u32(0x0403_4B50, &out); u16(20, &out); u16(0, &out); u16(0, &out); u16(0, &out); u16(0, &out)
            u32(0, &out); u32(data.count, &out); u32(data.count, &out); u16(nameData.count, &out); u16(0, &out)
            out.append(nameData); out.append(data)
            u32(0x0201_4B50, &central); u16(20, &central); u16(20, &central); u16(0, &central); u16(0, &central)
            u16(0, &central); u16(0, &central); u32(0, &central); u32(data.count, &central); u32(data.count, &central)
            u16(nameData.count, &central); u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central)
            u32(0, &central); u32(offset, &central); central.append(nameData)
        }
        let directoryOffset = out.count
        out.append(central)
        u32(0x0605_4B50, &out); u16(0, &out); u16(0, &out); u16(files.count, &out); u16(files.count, &out)
        u32(central.count, &out); u32(directoryOffset, &out); u16(0, &out)
        return out
    }
    let w = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\""
    let body = (0..<3).map { _ in "<w:p><w:r><w:t>\(long)</w:t></w:r></w:p>" }.joined()
    let document = """
    <?xml version="1.0" encoding="UTF-8"?><w:document \(w)><w:body>
    <w:p><w:pPr><w:pStyle w:val="1"/></w:pPr><w:r><w:t>Первая глава</w:t></w:r></w:p>
    <w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Жирный</w:t></w:r><w:r><w:t xml:space="preserve"> и </w:t></w:r><w:r><w:rPr><w:i/></w:rPr><w:t>курсив</w:t></w:r></w:p>
    \(body)
    <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Вторая глава</w:t></w:r></w:p>
    <w:p><w:r><w:t>Текст второй главы.</w:t></w:r><w:r><w:br/><w:t>После переноса.</w:t></w:r></w:p>
    <w:p><w:r><w:t xml:space="preserve">   </w:t></w:r></w:p>
    </w:body></w:document>
    """
    let styles = "<?xml version=\"1.0\"?><w:styles \(w)><w:style w:type=\"paragraph\" w:styleId=\"1\"><w:name w:val=\"heading 1\"/></w:style></w:styles>"
    let core = """
    <?xml version="1.0"?><cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
    xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Документ</dc:title><dc:creator>Иван Петров</dc:creator></cp:coreProperties>
    """
    let zipURL = tempDirectory().appendingPathComponent("doc.docx")
    try storedZip([("word/document.xml", document), ("word/styles.xml", styles), ("docProps/core.xml", core)]).write(to: zipURL)
    let content = tempDirectory()
    let book = try BookConverter.convertDOCX(try ZipArchive(url: zipURL), fallbackTitle: "doc", to: content)
    expect(book.title == "Документ" && book.author == "Иван Петров", "docx meta: \(book.title) / \(book.author)")
    expect(book.manifest.toc.map(\.title) == ["Первая глава", "Вторая глава"], "docx toc: \(book.manifest.toc.map(\.title))")
    expect(book.manifest.spine.count == 2, "docx chapters: \(book.manifest.spine.count)")
    let html = chapters(book, in: content)
    expect(html[0].contains("<strong>Жирный</strong> и <em>курсив</em>"), "docx formatting")
    expect(html[1].contains("Текст второй главы.<br>После переноса."), "docx line break")
} catch {
    expect(false, "docx threw \(error)")
}

// HTML — одна глава с названием из <title>.
do {
    let content = tempDirectory()
    let book = try BookConverter.convertHTML(Data("<html><head><title>Страница</title></head><body><p>Текст</p></body></html>".utf8),
                                             fallbackTitle: "file", to: content)
    expect(book.title == "Страница" && book.manifest.spine.count == 1, "html: \(book.title)")
} catch {
    expect(false, "html threw \(error)")
}

print(failures == 0 ? "converter tests passed" : "\(failures) converter test(s) failed")
exit(failures == 0 ? 0 : 1)
