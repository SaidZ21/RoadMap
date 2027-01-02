import SwiftData
import XCTest
@testable import LifeOS

@MainActor
final class BackupTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func wordsContainer() throws -> ModelContainer {
        let schema = Schema(versionedSchema: WordsSchemaV1.self)
        return try ModelContainer(for: schema, configurations: [ModelConfiguration("WordsTest", schema: schema, isStoredInMemoryOnly: true)])
    }

    private func fill(_ c: ModelContext, _ words: ModelContext) throws -> Book {
        let area = Area(name: "Знания")
        let goal = Goal(title: "Цель", area: area)
        let stage = Stage(title: "Этап", goal: goal)
        let task = TaskItem(title: "Задача", goal: goal, stage: stage)
        let sub = TaskItem(title: "Подзадача")
        sub.parent = task
        let habit = Habit(name: "Привычка")
        let book = Book(uid: UUID(), title: "Книга", author: "Автор", format: .fb2)
        book.spineIndex = 3
        book.spineScroll = 0.37
        let highlight = Highlight(text: "цитата", colorKey: "green", book: book)
        highlight.rectsData = Data([1, 2, 3])
        let models: [any PersistentModel] = [
            area, goal, stage, task, sub, habit, HabitLog(day: Date(), habit: habit),
            Event(title: "Событие", start: Date(), end: Date()), book, highlight, Bookmark(title: "Закладка", book: book),
            ReadingSession(day: Date(), seconds: 90, book: book), Note(title: "Заметка", body: "текст"),
            FileAttachment(storedName: "a.txt", originalName: "файл.txt", ownerKind: .book, ownerID: book.uid),
            EntityLink(a: EntityRef(kind: .book, id: book.uid), b: EntityRef(kind: .goal, id: goal.uid)),
        ]
        for model in models { c.insert(model) }
        let card = WordCard(hanzi: "学习", pinyin: "xuéxí", translation: "учиться", deck: "Урок 1")
        card.box = 4
        words.insert(card)
        words.insert(StudyText(title: "Текст", body: "我学习"))
        try c.save()
        try words.save()
        return book
    }

    func testRoundTripThroughFile() throws {
        let source = try AppContainer.make(inMemory: true), sourceWords = try wordsContainer()
        let book = try fill(source.mainContext, sourceWords.mainContext)
        let books = folder.appendingPathComponent("Books"), attachments = folder.appendingPathComponent("Attachments")
        let bookFolder = books.appendingPathComponent(book.uid.uuidString)
        try FileManager.default.createDirectory(at: bookFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
        try Data("глава".utf8).write(to: bookFolder.appendingPathComponent("глава 1.html"))
        try Data("файл".utf8).write(to: attachments.appendingPathComponent("a.txt"))
        let folders = [WordFolder(name: "HSK", decks: ["Урок 1"], language: .chinese, texts: [UUID()])]

        let contents = try BackupContents(source.mainContext, words: sourceWords.mainContext, folders: folders, settings: Data("x".utf8))
        let zip = try BackupService.pack(contents, name: "test-backup", books: books, attachments: attachments)
        defer { try? FileManager.default.removeItem(at: zip) }

        let newBooks = folder.appendingPathComponent("NewBooks"), newAttachments = folder.appendingPathComponent("NewAttachments")
        let read = try BackupService.unpack(zip, books: newBooks, attachments: newAttachments)
        XCTAssertEqual(read, contents)
        XCTAssertEqual(try String(contentsOf: newBooks.appendingPathComponent(book.uid.uuidString + "/глава 1.html"), encoding: .utf8), "глава")
        XCTAssertEqual(try String(contentsOf: newAttachments.appendingPathComponent("a.txt"), encoding: .utf8), "файл")

        // Повтор восстановления не трогает книгу, которая уже на месте, и не оставляет временных папок.
        try Data("правка".utf8).write(to: newBooks.appendingPathComponent(book.uid.uuidString + "/глава 1.html"))
        _ = try BackupService.unpack(zip, books: newBooks, attachments: newAttachments)
        XCTAssertEqual(try String(contentsOf: newBooks.appendingPathComponent(book.uid.uuidString + "/глава 1.html"), encoding: .utf8), "правка")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: newBooks.path), [book.uid.uuidString])

        let target = try AppContainer.make(inMemory: true), targetWords = try wordsContainer()
        XCTAssertEqual(try read.insertMissing(into: target.mainContext, words: targetWords.mainContext), 17)
        var again = try BackupContents(target.mainContext, words: targetWords.mainContext, folders: folders, settings: Data("x".utf8))
        again.exportedAt = contents.exportedAt
        XCTAssertEqual(again, contents)
        XCTAssertEqual(try read.insertMissing(into: target.mainContext, words: targetWords.mainContext), 0, "повторное восстановление создало дубли")
    }

    /// Новое поле или модель, забытые в копии, — потерянные данные.
    func testEveryStoredFieldIsInBackup() throws {
        let c = try AppContainer.make(inMemory: true), words = try wordsContainer()
        _ = try fill(c.mainContext, words.mainContext)
        let contents = try BackupContents(c.mainContext, words: words.mainContext, folders: [], settings: Data())
        var fields: [String: Set<String>] = [:]
        for child in Mirror(reflecting: contents).children {
            guard let record = Mirror(reflecting: child.value).children.first?.value, !(child.value is Data) else { continue }
            let name = String(describing: type(of: record)).replacingOccurrences(of: "Record", with: "")
            fields[name] = Set(Mirror(reflecting: record).children.compactMap(\.label))
        }
        for entity in Schema(versionedSchema: SchemaV1.self).entities + Schema(versionedSchema: WordsSchemaV1.self).entities {
            let stored = Set(entity.attributes.map(\.name) + entity.relationships.filter(\.isToOneRelationship).map(\.name))
            let saved = try XCTUnwrap(fields[entity.name], "в копии нет \(entity.name)")
            XCTAssertEqual(stored.subtracting(saved), [], "в копии нет полей \(entity.name)")
        }
    }

    func testForeignAndOldFilesAreRejected() throws {
        let old = folder.appendingPathComponent("LifeOS-backup.json")
        try Data(#"{"version": 2}"#.utf8).write(to: old)
        XCTAssertThrowsError(try BackupService.unpack(old, books: folder, attachments: folder)) { XCTAssertEqual($0 as? BackupError, .oldVersion) }
    }

    func testSettingsDoNotOverwriteExisting() throws {
        let first = try XCTUnwrap(UserDefaults(suiteName: "backup-a")), second = try XCTUnwrap(UserDefaults(suiteName: "backup-b"))
        defer { first.removePersistentDomain(forName: "backup-a"); second.removePersistentDomain(forName: "backup-b") }
        first.set(40, forKey: "readingGoalMinutes")
        first.set(7, forKey: "gameReviews-2027-01-01")
        second.set(15, forKey: "readingGoalMinutes")
        try BackupSettings.restore(BackupSettings.export(first), second)
        XCTAssertEqual(second.integer(forKey: "readingGoalMinutes"), 15)
        XCTAssertEqual(second.integer(forKey: "gameReviews-2027-01-01"), 7)
    }
}
