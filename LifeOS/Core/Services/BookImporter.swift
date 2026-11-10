import Foundation
import PDFKit
import UIKit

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
        case .unsupported: "Формат не поддерживается. Импортируйте EPUB или PDF."
        case .unreadablePDF: "PDF повреждён или не читается."
        case .lockedPDF: "PDF защищён паролем."
        }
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
        default: break
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 4) ?? Data()
        if head.starts(with: [0x25, 0x50, 0x44, 0x46]) { return .pdf }
        if head.starts(with: [0x50, 0x4b]) { return .epub }
        throw ImportError.unsupported
    }

    private static func fallbackTitle(_ url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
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
                try? jpeg.write(to: directory.appendingPathComponent("cover.jpg"))
                coverName = "cover.jpg"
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

        var coverName = ""
        if let path = info.coverPath {
            let ext = (path as NSString).pathExtension
            let name = "cover." + (ext.isEmpty ? "jpg" : ext)
            if (try? FileManager.default.copyItem(at: content.appendingPathComponent(path), to: directory.appendingPathComponent(name))) != nil {
                coverName = name
            }
        }
        return ImportedBook(uid: uid, title: info.title.isEmpty ? fallbackTitle(source) : info.title, author: info.author,
                            format: .epub, fileName: "", coverName: coverName, pageCount: info.manifest.spine.count)
    }

    static func loadManifest(for directory: URL) -> EPUBManifest? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")) else { return nil }
        return try? JSONDecoder().decode(EPUBManifest.self, from: data)
    }
}
