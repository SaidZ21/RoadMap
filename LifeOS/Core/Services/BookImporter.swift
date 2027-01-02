import Foundation
import PDFKit
import UIKit
import UniformTypeIdentifiers

struct ImportedBook: Sendable {
    let uid: UUID
    let title: String
    let author: String
    let format: BookFormat
    let fileName: String
    let coverName: String
    let pageCount: Int
}

enum ImportError: LocalizedError {
    case unsupported, unreadablePDF, lockedPDF
    var errorDescription: String? {
        switch self {
        case .unsupported: "Формат не поддерживается. Подойдут книги EPUB, FB2 (и FB2 в ZIP), PDF, TXT, RTF, DOCX и HTML."
        case .unreadablePDF: "PDF повреждён или не читается."
        case .lockedPDF: "PDF защищён паролем."
        }
    }
}

extension UTType {
    /// Типы файлов, которые можно выбрать при импорте книги. FB2 и FBZ — по расширению:
    /// система знает их, только если они объявлены (у нас — в Info.plist) или другим приложением.
    static var bookTypes: [UTType] {
        var types: [UTType] = [.epub, .pdf, .plainText, .rtf, .html, .zip]
        for ext in ["fb2", "fbz", "docx", "txt", "htm"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) }
        }
        return types
    }
}

/// Импорт книги: копирование/распаковка и разбор метаданных выполняются вне главного потока.
enum BookImporter {
    static func importBook(from source: URL) async throws -> ImportedBook {
        try await Task.detached(priority: .userInitiated) {
            try importSync(from: source)
        }.value
    }

    private static func importSync(from source: URL) throws -> ImportedBook {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let uid = UUID()
        let directory = FileStore.bookDirectory(uid)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            switch try detectFormat(source) {
            case .pdf: return try importPDF(source, uid: uid, directory: directory)
            case .epub: return try importEPUB(source, uid: uid, directory: directory)
            case let format: return try importConverted(source, format: format, uid: uid, directory: directory)
            }
        } catch {
            // Неудачный импорт не оставляет мусора на диске.
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    private static func detectFormat(_ url: URL) throws -> BookFormat {
        switch url.pathExtension.lowercased() {
        case "pdf": return .pdf
        case "epub": return .epub
        case "fb2": return .fb2
        case "txt", "text": return .txt
        case "rtf": return .rtf
        case "docx": return .docx
        case "html", "htm", "xhtml": return .html
        case "fbz", "zip": return try zipFormat(url)
        default: break
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 4096) ?? Data()
        if head.starts(with: [0x25, 0x50, 0x44, 0x46]) { return .pdf }
        if head.starts(with: [0x50, 0x4b]) { return try zipFormat(url) }
        if head.starts(with: Array("{\\rtf".utf8)) { return .rtf }
        let text = String(decoding: head, as: UTF8.self).lowercased()
        if text.contains("<fictionbook") { return .fb2 }
        if text.contains("<html") || text.contains("<!doctype html") { return .html }
        // Файл без расширения, похожий на текст: нет нулевых байтов.
        if !head.isEmpty, !head.contains(0) { return .txt }
        throw ImportError.unsupported
    }

    /// ZIP: EPUB, документ Word или запакованная FB2 (.fb2.zip, .fbz).
    private static func zipFormat(_ url: URL) throws -> BookFormat {
        let archive = try ZipArchive(url: url)
        if archive.entry(named: "META-INF/container.xml") != nil || archive.entry(named: "mimetype") != nil { return .epub }
        if archive.entry(named: "word/document.xml") != nil { return .docx }
        if archive.entries.contains(where: { $0.path.lowercased().hasSuffix(".fb2") }) { return .fb2 }
        throw ImportError.unsupported
    }

    private static func fallbackTitle(_ url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    /// Обложка из содержимого книги. Возвращает имя файла; пустое — книга обойдётся нарисованной обложкой.
    private static func copyCover(_ path: String?, from content: URL, to directory: URL) -> String {
        guard let path else { return "" }
        let ext = (path as NSString).pathExtension
        let name = "cover." + (ext.isEmpty ? "jpg" : ext)
        let copied: Void? = try? FileManager.default.copyItem(at: content.appendingPathComponent(path),
                                                              to: directory.appendingPathComponent(name))
        return copied == nil ? "" : name
    }

    private static func importPDF(_ source: URL, uid: UUID, directory: URL) throws -> ImportedBook {
        let target = directory.appendingPathComponent("book.pdf")
        try FileManager.default.copyItem(at: source, to: target)
        guard let document = PDFDocument(url: target) else { throw ImportError.unreadablePDF }
        if document.isLocked { throw ImportError.lockedPDF }
        guard document.pageCount > 0 else { throw ImportError.unreadablePDF }

        let attributes = document.documentAttributes ?? [:]
        let title = (attributes[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let author = (attributes[PDFDocumentAttribute.authorAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var coverName = ""
        if let page = document.page(at: 0) {
            let bounds = page.bounds(for: .mediaBox)
            let scale = 600 / max(bounds.width, bounds.height, 1)
            let size = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
            if let jpeg = page.thumbnail(of: size, for: .mediaBox).jpegData(compressionQuality: 0.8) {
                let name = "cover.jpg"
                if (try? jpeg.write(to: directory.appendingPathComponent(name))) != nil { coverName = name }
            }
        }
        return ImportedBook(uid: uid, title: title.isEmpty ? fallbackTitle(source) : title, author: author,
                            format: .pdf, fileName: "book.pdf", coverName: coverName, pageCount: document.pageCount)
    }

    private static func importEPUB(_ source: URL, uid: UUID, directory: URL) throws -> ImportedBook {
        let content = directory.appendingPathComponent("content", isDirectory: true)
        try ZipArchive(url: source).extractAll(to: content)
        let info = try EPUBParser.parse(root: content)
        try JSONEncoder().encode(info.manifest).write(to: directory.appendingPathComponent("manifest.json"))

        return ImportedBook(uid: uid, title: info.title.isEmpty ? fallbackTitle(source) : info.title, author: info.author,
                            format: .epub, fileName: "", coverName: copyCover(info.coverPath, from: content, to: directory),
                            pageCount: info.manifest.spine.count)
    }

    /// Форматы, которые преобразуются в главы HTML для текстовой читалки (см. BookConverter).
    private static func importConverted(_ source: URL, format: BookFormat, uid: UUID, directory: URL) throws -> ImportedBook {
        let content = directory.appendingPathComponent("content", isDirectory: true)
        let title = fallbackTitle(source)
        let book: ConvertedBook
        switch format {
        case .fb2:
            book = try BookConverter.convertFB2(try fb2Data(source), fallbackTitle: title, to: content)
        case .docx:
            book = try BookConverter.convertDOCX(try ZipArchive(url: source), fallbackTitle: title, to: content)
        case .rtf:
            // RTF разбирает система; абзацы — строки полученного текста.
            let text = try NSAttributedString(url: source, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                              documentAttributes: nil).string
            book = try BookConverter.convertText(text, title: title, to: content, linesAreParagraphs: true)
        case .html:
            book = try BookConverter.convertHTML(try Data(contentsOf: source), fallbackTitle: title, to: content)
        default:
            book = try BookConverter.convertText(BookConverter.decodeText(try Data(contentsOf: source)), title: title, to: content)
        }
        try JSONEncoder().encode(book.manifest).write(to: directory.appendingPathComponent("manifest.json"))

        return ImportedBook(uid: uid, title: book.title, author: book.author, format: format, fileName: "",
                            coverName: copyCover(book.coverPath, from: content, to: directory),
                            pageCount: book.manifest.spine.count)
    }

    /// FB2 или FB2 внутри ZIP (.fb2.zip, .fbz) — берётся самый большой файл .fb2 архива.
    private static func fb2Data(_ source: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: source)
        let head = try handle.read(upToCount: 2) ?? Data()
        try? handle.close()
        guard head.starts(with: [0x50, 0x4b]) else { return try Data(contentsOf: source) }
        let archive = try ZipArchive(url: source)
        guard let entry = archive.entries.filter({ $0.path.lowercased().hasSuffix(".fb2") }).max(by: { $0.uncompressedSize < $1.uncompressedSize }) else {
            throw ImportError.unsupported
        }
        return try archive.extract(entry)
    }

    static func loadManifest(for directory: URL) -> EPUBManifest? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")) else { return nil }
        return try? JSONDecoder().decode(EPUBManifest.self, from: data)
    }
}
