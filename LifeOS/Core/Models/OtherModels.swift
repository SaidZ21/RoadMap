import Foundation
import SwiftData

extension SchemaV1 {
    @Model final class Event {
        var uid: UUID = UUID()
        var title: String = ""
        var detail: String = ""
        var start: Date = Date()
        var end: Date = Date()
        var isAllDay: Bool = false
        var colorKey: String = "blue"
        var recurrenceRaw: String = "none"
        var interval: Int = 1
        var weekdays: [Int] = []
        var recurrenceEnd: Date?
        var skippedDays: [Date] = []
        /// Минут до начала; -1 — без напоминания.
        var reminderMinutes: Int = -1
        var createdAt: Date = Date()

        init(title: String, start: Date, end: Date) {
            self.title = title
            self.start = start
            self.end = end
        }
    }

    @Model final class Habit {
        var uid: UUID = UUID()
        var name: String = ""
        var symbol: String = "checkmark"
        var colorKey: String = "green"
        var frequencyRaw: String = "daily"
        var weekdays: [Int] = []
        var timesPerWeek: Int = 3
        var reminderOn: Bool = false
        var reminderHour: Int = 9
        var reminderMinute: Int = 0
        var isArchived: Bool = false
        var order: Int = 0
        var createdAt: Date = Date()
        @Relationship(deleteRule: .cascade, inverse: \HabitLog.habit) var logs: [HabitLog]? = []

        init(name: String, order: Int = 0) {
            self.name = name
            self.order = order
        }
    }

    @Model final class HabitLog {
        var uid: UUID = UUID()
        var day: Date = Date()
        var habit: Habit?

        init(day: Date, habit: Habit) {
            self.day = day
            self.habit = habit
        }
    }

    @Model final class Book {
        var uid: UUID = UUID()
        var title: String = ""
        var author: String = ""
        var formatRaw: String = "pdf"
        /// Имя файла внутри папки книги (для PDF). Для EPUB содержимое лежит в подпапке content.
        var fileName: String = ""
        var coverName: String = ""
        var statusRaw: String = "new"
        var progress: Double = 0
        var pageCount: Int = 0
        var pdfPage: Int = 0
        var spineIndex: Int = 0
        var spineScroll: Double = 0
        var addedAt: Date = Date()
        var lastOpenedAt: Date?
        var startedAt: Date?
        var finishedAt: Date?
        @Relationship(deleteRule: .cascade, inverse: \Highlight.book) var highlights: [Highlight]? = []
        @Relationship(deleteRule: .cascade, inverse: \Bookmark.book) var bookmarks: [Bookmark]? = []
        @Relationship(deleteRule: .cascade, inverse: \ReadingSession.book) var sessions: [ReadingSession]? = []

        init(uid: UUID, title: String, author: String, format: BookFormat) {
            self.uid = uid
            self.title = title
            self.author = author
            self.formatRaw = format.rawValue
        }
    }

    /// Выделение в книге. Избранное выделение = цитата в «Избранном» (без копирования текста).
    @Model final class Highlight {
        var uid: UUID = UUID()
        var text: String = ""
        var comment: String = ""
        var colorKey: String = "yellow"
        var isFavorite: Bool = false
        var chapter: String = ""
        /// PDF: индекс страницы; EPUB: -1.
        var pageIndex: Int = -1
        var spineIndex: Int = 0
        var startOffset: Int = 0
        var endOffset: Int = 0
        /// PDF: JSON-массив прямоугольников выделения по страницам.
        var rectsData: Data?
        var createdAt: Date = Date()
        var book: Book?

        init(text: String, colorKey: String, book: Book) {
            self.text = text
            self.colorKey = colorKey
            self.book = book
        }
    }

    @Model final class Bookmark {
        var uid: UUID = UUID()
        var title: String = ""
        var pageIndex: Int = -1
        var spineIndex: Int = 0
        var scroll: Double = 0
        var createdAt: Date = Date()
        var book: Book?

        init(title: String, book: Book) {
            self.title = title
            self.book = book
        }
    }

    @Model final class ReadingSession {
        var uid: UUID = UUID()
        var day: Date = Date()
        var seconds: Int = 0
        var book: Book?

        init(day: Date, seconds: Int, book: Book) {
            self.day = day
            self.seconds = seconds
            self.book = book
        }
    }

    /// Заметка, мысль, идея или сохранённый материал — один тип с полем `kind`.
    @Model final class Note {
        var uid: UUID = UUID()
        var title: String = ""
        var body: String = ""
        var kindRaw: String = "note"
        var isFavorite: Bool = false
        var isPinned: Bool = false
        var tags: [String] = []
        var sourceURL: String = ""
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init(kind: NoteKind = .note, title: String = "", body: String = "") {
            self.kindRaw = kind.rawValue
            self.title = title
            self.body = body
        }
    }

    /// Вложение к любой сущности. Файл лежит в папке Attachments.
    @Model final class FileAttachment {
        var uid: UUID = UUID()
        var storedName: String = ""
        var originalName: String = ""
        var ownerKindRaw: String = ""
        var ownerID: UUID = UUID()
        var createdAt: Date = Date()

        init(storedName: String, originalName: String, ownerKind: EntityKind, ownerID: UUID) {
            self.storedName = storedName
            self.originalName = originalName
            self.ownerKindRaw = ownerKind.rawValue
            self.ownerID = ownerID
        }
    }

    /// Универсальная ненаправленная связь между двумя любыми сущностями.
    @Model final class EntityLink {
        var uid: UUID = UUID()
        var aKindRaw: String = ""
        var aID: UUID = UUID()
        var bKindRaw: String = ""
        var bID: UUID = UUID()
        var createdAt: Date = Date()

        init(a: EntityRef, b: EntityRef) {
            self.aKindRaw = a.kind.rawValue
            self.aID = a.id
            self.bKindRaw = b.kind.rawValue
            self.bID = b.id
        }
    }
}

struct EntityRef: Hashable, Sendable {
    let kind: EntityKind
    let id: UUID
}

extension Event {
    var recurrence: Recurrence {
        get { Recurrence(rawValue: recurrenceRaw) ?? .none }
        set { recurrenceRaw = newValue.rawValue }
    }
    var rule: RecurrenceRule {
        RecurrenceRule(frequency: recurrence, interval: interval, weekdays: weekdays,
                       start: start, until: recurrenceEnd, skipped: skippedDays)
    }
}

extension Habit {
    var frequency: HabitFrequency {
        get { HabitFrequency(rawValue: frequencyRaw) ?? .daily }
        set { frequencyRaw = newValue.rawValue }
    }
    var logList: [HabitLog] { (logs ?? []).filter { !$0.isDeleted } }
}

extension Book {
    var format: BookFormat { BookFormat(rawValue: formatRaw) ?? .pdf }
    var status: BookStatus {
        get { BookStatus(rawValue: statusRaw) ?? .new }
        set {
            statusRaw = newValue.rawValue
            if newValue == .reading, startedAt == nil { startedAt = Date() }
            finishedAt = newValue == .finished ? (finishedAt ?? Date()) : nil
        }
    }
    var highlightList: [Highlight] { (highlights ?? []).filter { !$0.isDeleted }.sorted { $0.createdAt > $1.createdAt } }
    var bookmarkList: [Bookmark] { (bookmarks ?? []).filter { !$0.isDeleted }.sorted { $0.createdAt > $1.createdAt } }
    var directory: URL { FileStore.bookDirectory(uid) }
    var fileURL: URL { directory.appendingPathComponent(fileName) }
    var contentURL: URL { directory.appendingPathComponent("content", isDirectory: true) }
    var coverURL: URL? { coverName.isEmpty ? nil : directory.appendingPathComponent(coverName) }

    /// Обновляет прогресс и статус; книга считается прочитанной при достижении конца.
    func updateProgress(_ value: Double) {
        progress = min(max(value, 0), 1)
        if status == .new, progress > 0 { status = .reading }
        // Честный учёт редко даёт ровно 100% (обложки, пустые страницы), поэтому порог чуть ниже.
        if progress >= 0.97, status != .finished { status = .finished }
    }
}

extension Highlight {
    var locationTitle: String {
        var parts: [String] = []
        if !chapter.isEmpty { parts.append(chapter) }
        if pageIndex >= 0 { parts.append("стр. \(pageIndex + 1)") }
        return parts.joined(separator: " · ")
    }
    var sourceTitle: String {
        var parts: [String] = []
        if let book {
            parts.append(book.title)
            if !book.author.isEmpty { parts.append(book.author) }
        }
        let location = locationTitle
        if !location.isEmpty { parts.append(location) }
        return parts.joined(separator: " — ")
    }
}

extension Note {
    var kind: NoteKind {
        get { NoteKind(rawValue: kindRaw) ?? .note }
        set { kindRaw = newValue.rawValue }
    }
    var displayTitle: String {
        if !title.isEmpty { return title }
        let line = body.split(separator: "\n").first.map(String.init) ?? ""
        return line.isEmpty ? "Без названия" : line
    }
    var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && sourceURL.isEmpty
    }
}

extension FileAttachment {
    var url: URL { FileStore.attachments.appendingPathComponent(storedName) }
}
