import Foundation
import PDFKit

/// Режим «Текст» для PDF: текстовый слой страниц извлекается и пересобирается в абзацы,
/// которые читалка показывает как обычную книгу — с переносом строк под ширину экрана.
/// Результат лежит рядом с книгой (папка content + manifest.json) и строится один раз.
enum PDFReflow {
    private static let pagesPerChunk = 8
    private static let marker = "reflow.v2"

    /// Возвращает готовую структуру или строит её. nil — в PDF нет текстового слоя (скан).
    static func ensure(directory: URL, pdf: URL) async -> EPUBManifest? {
        // Маркер версии: при изменении правил разбора текст пересобирается.
        let markerURL = directory.appendingPathComponent(marker)
        if FileManager.default.fileExists(atPath: markerURL.path),
           let manifest = BookImporter.loadManifest(for: directory), !manifest.spine.isEmpty { return manifest }
        return await Task.detached(priority: .userInitiated) { () -> EPUBManifest? in
            try? build(directory: directory, pdf: pdf)
        }.value
    }

    private static func build(directory: URL, pdf: URL) throws -> EPUBManifest? {
        guard let document = PDFDocument(url: pdf), document.pageCount > 0 else { return nil }
        let count = document.pageCount
        var pages: [[String]] = []
        pages.reserveCapacity(count)
        var characters = 0
        for index in 0..<count {
            let text = document.page(at: index)?.string ?? ""
            characters += text.count
            pages.append(lines(of: text))
        }
        // Скан без текстового слоя: адаптировать нечего.
        guard characters >= max(200, count * 40) else { return nil }

        let noise = repeatedEdges(pages)
        let outline = outlineEntries(document)
        let content = directory.appendingPathComponent("content", isDirectory: true)
        try? FileManager.default.removeItem(at: content)
        try FileManager.default.createDirectory(at: content, withIntermediateDirectories: true)

        var spine: [String] = []
        var sizes: [Int] = []
        var toc: [TOCEntry] = []
        var chunkStart = 0
        while chunkStart < count {
            let chunkEnd = min(chunkStart + pagesPerChunk, count)
            let name = String(format: "part%04d.html", spine.count + 1)
            var body = ""
            var open: [String] = []   // строки текущего абзаца
            func flush() {
                guard !open.isEmpty else { return }
                body += "<p>" + escape(join(open)) + "</p>\n"
                open = []
            }
            for pageIndex in chunkStart..<chunkEnd {
                var pageLines = pages[pageIndex].filter { !noise.contains(normalized($0)) && !isPageNumber($0) }
                let widths = pageLines.map(\.count).sorted()
                let typical = widths.isEmpty ? 0 : widths[widths.count * 3 / 4]
                // Абзац, разорванный границей страницы, продолжается; иначе начинается новый.
                if let last = open.last, endsSentence(last) { flush() }
                body += "<span id=\"p\(pageIndex + 1)\"></span>"
                if pageLines.isEmpty { continue }
                // Короткая первая строка без точки в конце — вероятный заголовок.
                if open.isEmpty, let first = pageLines.first, first.count <= 70, !endsSentence(first),
                   pageLines.count > 1, first.count < typical * 3 / 4 {
                    body += "<h2>" + escape(first) + "</h2>\n"
                    pageLines.removeFirst()
                }
                for line in pageLines {
                    if line.isEmpty { flush(); continue }
                    // Короткая строка без знака в конце — заголовок или строка титульного листа: не склеивается с соседями.
                    if open.isEmpty, typical > 0, line.count < typical * 6 / 10, !endsSentence(line) {
                        body += "<h3>" + escape(line) + "</h3>\n"
                        continue
                    }
                    open.append(line)
                    // Конец абзаца: строка заметно короче обычной и заканчивается знаком конца предложения.
                    if endsSentence(line), typical > 0, line.count < typical * 4 / 5 { flush() }
                }
            }
            flush()

            let html = """
            <!DOCTYPE html>
            <html lang="ru"><head><meta charset="utf-8"><title>\(chunkStart + 1)</title></head>
            <body>
            \(body)
            </body></html>
            """
            let data = Data(html.utf8)
            try data.write(to: content.appendingPathComponent(name), options: .atomic)
            spine.append(name)
            sizes.append(max(data.count, 1))
            if outline.isEmpty {
                let title = chunkEnd - chunkStart > 1 ? "Страницы \(chunkStart + 1)–\(chunkEnd)" : "Страница \(chunkStart + 1)"
                toc.append(TOCEntry(title: title, path: name, fragment: "", level: 0))
            }
            for entry in outline where entry.page >= chunkStart && entry.page < chunkEnd {
                toc.append(TOCEntry(title: entry.title, path: name, fragment: "p\(entry.page + 1)", level: entry.level))
            }
            chunkStart = chunkEnd
        }

        let manifest = EPUBManifest(spine: spine, sizes: sizes, toc: toc)
        try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
        try Data().write(to: directory.appendingPathComponent(marker))
        return manifest
    }

    // MARK: Разбор текста

    private static func lines(of text: String) -> [String] {
        text.components(separatedBy: .newlines).map { line in
            String(line.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0xFFFE && $0.value != 0xFFFF })
                .trimmingCharacters(in: .whitespaces)
        }
    }

    private static func normalized(_ line: String) -> String {
        line.filter { !$0.isNumber && !$0.isWhitespace }.lowercased()
    }

    private static func isPageNumber(_ line: String) -> Bool {
        let stripped = line.trimmingCharacters(in: CharacterSet(charactersIn: "-–— ."))
        return !stripped.isEmpty && stripped.count <= 4 && stripped.allSatisfy(\.isNumber)
    }

    /// Колонтитулы: первая или последняя строка, повторяющаяся на большой доле страниц.
    private static func repeatedEdges(_ pages: [[String]]) -> Set<String> {
        guard pages.count >= 6 else { return [] }
        var counts: [String: Int] = [:]
        for page in pages {
            let content = page.filter { !$0.isEmpty }
            var edges = Set<String>()
            if let first = content.first { edges.insert(normalized(first)) }
            if let last = content.last { edges.insert(normalized(last)) }
            for edge in edges where edge.count >= 3 && edge.count <= 80 { counts[edge, default: 0] += 1 }
        }
        let threshold = max(4, pages.count * 3 / 10)
        return Set(counts.filter { $0.value >= threshold }.keys)
    }

    private static func endsSentence(_ line: String) -> Bool {
        guard let last = line.last else { return true }
        return ".!?…:;»”\")".contains(last)
    }

    /// Склеивает строки абзаца, убирая переносы слов.
    private static func join(_ lines: [String]) -> String {
        var result = ""
        for line in lines {
            if result.isEmpty {
                result = line
            } else if result.hasSuffix("-") || result.hasSuffix("\u{00AD}"), let first = line.first, first.isLowercase {
                result.removeLast()
                result += line
            } else {
                result += " " + line
            }
        }
        return result
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func outlineEntries(_ document: PDFDocument) -> [(title: String, level: Int, page: Int)] {
        var result: [(title: String, level: Int, page: Int)] = []
        func walk(_ node: PDFOutline, level: Int) {
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                if let page = child.destination?.page, let label = child.label, !label.isEmpty {
                    result.append((title: label, level: level, page: document.index(for: page)))
                }
                if level < 3 { walk(child, level: level + 1) }
            }
        }
        if let root = document.outlineRoot { walk(root, level: 0) }
        return result.sorted { $0.page < $1.page }
    }
}
