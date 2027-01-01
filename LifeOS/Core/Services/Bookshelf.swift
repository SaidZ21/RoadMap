import Foundation
import SwiftData

/// Единственный путь, которым книга попадает на полку: импорт файла и запись в базу.
@MainActor
enum Bookshelf {
    /// `title` и `author` заменяют то, что записано в самом файле (когда они известны из каталога).
    @discardableResult
    static func add(file: URL, title: String? = nil, author: String? = nil, to context: ModelContext) async throws -> Book {
        let imported = try await BookImporter.importBook(from: file)
        let book = Book(uid: imported.uid, title: title ?? imported.title, author: author ?? imported.author, format: imported.format)
        book.fileName = imported.fileName
        book.coverName = imported.coverName
        book.pageCount = imported.pageCount
        context.insert(book)
        do {
            try context.save()
        } catch {
            // Книга без записи в базе осталась бы на диске невидимой.
            context.delete(book)
            FileStore.remove(FileStore.bookDirectory(imported.uid))
            throw error
        }
        return book
    }
}
