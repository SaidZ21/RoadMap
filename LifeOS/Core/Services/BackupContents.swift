import Foundation
import SwiftData

/// Содержимое резервной копии: по одной записи на объект базы. Поля повторяют модели, чтобы ничего не потерялось;
/// связи хранятся как uid. Новое поле модели нужно добавить и сюда: за этим следит `BackupTests`.
struct BackupContents: Codable, Equatable {
    static let currentVersion = 3

    var version = BackupContents.currentVersion
    var exportedAt = Date()
    var areas: [AreaRecord] = []
    var goals: [GoalRecord] = []
    var stages: [StageRecord] = []
    var tasks: [TaskItemRecord] = []
    var events: [EventRecord] = []
    var habits: [HabitRecord] = []
    var habitLogs: [HabitLogRecord] = []
    var books: [BookRecord] = []
    var highlights: [HighlightRecord] = []
    var bookmarks: [BookmarkRecord] = []
    var sessions: [ReadingSessionRecord] = []
    var notes: [NoteRecord] = []
    var attachments: [FileAttachmentRecord] = []
    var links: [EntityLinkRecord] = []
    var words: [WordCardRecord] = []
    var texts: [StudyTextRecord] = []
    var folders: [WordFolder] = []
    /// Настройки и счётчики из UserDefaults (см. `BackupSettings`).
    var settings = Data()

    struct AreaRecord: Codable, Equatable {
        var uid: UUID
        var name: String
        var detail: String
        var colorKey: String
        var symbol: String
        var order: Int
        var isArchived: Bool
        var createdAt: Date

        init(_ m: Area) {
            uid = m.uid
            name = m.name
            detail = m.detail
            colorKey = m.colorKey
            symbol = m.symbol
            order = m.order
            isArchived = m.isArchived
            createdAt = m.createdAt
        }

        func apply(to m: Area) {
            m.uid = uid
            m.name = name
            m.detail = detail
            m.colorKey = colorKey
            m.symbol = symbol
            m.order = order
            m.isArchived = isArchived
            m.createdAt = createdAt
        }
    }

    struct GoalRecord: Codable, Equatable {
        var uid: UUID
        var title: String
        var detail: String
        var statusRaw: String
        var priorityRaw: Int
        var order: Int
        var dueDate: Date?
        var createdAt: Date
        var completedAt: Date?
        var area: UUID?

        init(_ m: Goal) {
            uid = m.uid
            title = m.title
            detail = m.detail
            statusRaw = m.statusRaw
            priorityRaw = m.priorityRaw
            order = m.order
            dueDate = m.dueDate
            createdAt = m.createdAt
            completedAt = m.completedAt
            area = m.area?.uid
        }

        func apply(to m: Goal) {
            m.uid = uid
            m.title = title
            m.detail = detail
            m.statusRaw = statusRaw
            m.priorityRaw = priorityRaw
            m.order = order
            m.dueDate = dueDate
            m.createdAt = createdAt
            m.completedAt = completedAt
        }
    }

    struct StageRecord: Codable, Equatable {
        var uid: UUID
        var title: String
        var detail: String
        var statusRaw: String
        var order: Int
        var dueDate: Date?
        var createdAt: Date
        var completedAt: Date?
        var goal: UUID?

        init(_ m: Stage) {
            uid = m.uid
            title = m.title
            detail = m.detail
            statusRaw = m.statusRaw
            order = m.order
            dueDate = m.dueDate
            createdAt = m.createdAt
            completedAt = m.completedAt
            goal = m.goal?.uid
        }

        func apply(to m: Stage) {
            m.uid = uid
            m.title = title
            m.detail = detail
            m.statusRaw = statusRaw
            m.order = order
            m.dueDate = dueDate
            m.createdAt = createdAt
            m.completedAt = completedAt
        }
    }

    struct TaskItemRecord: Codable, Equatable {
        var uid: UUID
        var title: String
        var detail: String
        var isDone: Bool
        var isPaused: Bool
        var completedAt: Date?
        var priorityRaw: Int
        var order: Int
        var dueDate: Date?
        var scheduledAt: Date?
        var hasTime: Bool
        var durationMinutes: Int
        var reminder: Bool
        var createdAt: Date
        var goal: UUID?
        var stage: UUID?
        var parent: UUID?

        init(_ m: TaskItem) {
            uid = m.uid
            title = m.title
            detail = m.detail
            isDone = m.isDone
            isPaused = m.isPaused
            completedAt = m.completedAt
            priorityRaw = m.priorityRaw
            order = m.order
            dueDate = m.dueDate
            scheduledAt = m.scheduledAt
            hasTime = m.hasTime
            durationMinutes = m.durationMinutes
            reminder = m.reminder
            createdAt = m.createdAt
            goal = m.goal?.uid
            stage = m.stage?.uid
            parent = m.parent?.uid
        }

        func apply(to m: TaskItem) {
            m.uid = uid
            m.title = title
            m.detail = detail
            m.isDone = isDone
            m.isPaused = isPaused
            m.completedAt = completedAt
            m.priorityRaw = priorityRaw
            m.order = order
            m.dueDate = dueDate
            m.scheduledAt = scheduledAt
            m.hasTime = hasTime
            m.durationMinutes = durationMinutes
            m.reminder = reminder
            m.createdAt = createdAt
        }
    }

    struct EventRecord: Codable, Equatable {
        var uid: UUID
        var title: String
        var detail: String
        var start: Date
        var end: Date
        var isAllDay: Bool
        var colorKey: String
        var recurrenceRaw: String
        var interval: Int
        var weekdays: [Int]
        var recurrenceEnd: Date?
        var skippedDays: [Date]
        var reminderMinutes: Int
        var createdAt: Date

        init(_ m: Event) {
            uid = m.uid
            title = m.title
            detail = m.detail
            start = m.start
            end = m.end
            isAllDay = m.isAllDay
            colorKey = m.colorKey
            recurrenceRaw = m.recurrenceRaw
            interval = m.interval
            weekdays = m.weekdays
            recurrenceEnd = m.recurrenceEnd
            skippedDays = m.skippedDays
            reminderMinutes = m.reminderMinutes
            createdAt = m.createdAt
        }

        func apply(to m: Event) {
            m.uid = uid
            m.title = title
            m.detail = detail
            m.start = start
            m.end = end
            m.isAllDay = isAllDay
            m.colorKey = colorKey
            m.recurrenceRaw = recurrenceRaw
            m.interval = interval
            m.weekdays = weekdays
            m.recurrenceEnd = recurrenceEnd
            m.skippedDays = skippedDays
            m.reminderMinutes = reminderMinutes
            m.createdAt = createdAt
        }
    }

    struct HabitRecord: Codable, Equatable {
        var uid: UUID
        var name: String
        var symbol: String
        var colorKey: String
        var frequencyRaw: String
        var weekdays: [Int]
        var timesPerWeek: Int
        var reminderOn: Bool
        var reminderHour: Int
        var reminderMinute: Int
        var isArchived: Bool
        var order: Int
        var createdAt: Date

        init(_ m: Habit) {
            uid = m.uid
            name = m.name
            symbol = m.symbol
            colorKey = m.colorKey
            frequencyRaw = m.frequencyRaw
            weekdays = m.weekdays
            timesPerWeek = m.timesPerWeek
            reminderOn = m.reminderOn
            reminderHour = m.reminderHour
            reminderMinute = m.reminderMinute
            isArchived = m.isArchived
            order = m.order
            createdAt = m.createdAt
        }

        func apply(to m: Habit) {
            m.uid = uid
            m.name = name
            m.symbol = symbol
            m.colorKey = colorKey
            m.frequencyRaw = frequencyRaw
            m.weekdays = weekdays
            m.timesPerWeek = timesPerWeek
            m.reminderOn = reminderOn
            m.reminderHour = reminderHour
            m.reminderMinute = reminderMinute
            m.isArchived = isArchived
            m.order = order
            m.createdAt = createdAt
        }
    }

    struct HabitLogRecord: Codable, Equatable {
        var uid: UUID
        var day: Date
        var habit: UUID

        init?(_ m: HabitLog) {
            guard let habit = m.habit else { return nil }
            uid = m.uid
            day = m.day
            self.habit = habit.uid
        }

        func apply(to m: HabitLog) {
            m.uid = uid
            m.day = day
        }
    }

    struct BookRecord: Codable, Equatable {
        var uid: UUID
        var title: String
        var author: String
        var formatRaw: String
        var fileName: String
        var coverName: String
        var statusRaw: String
        var progress: Double
        var pageCount: Int
        var pdfPage: Int
        var spineIndex: Int
        var spineScroll: Double
        var addedAt: Date
        var lastOpenedAt: Date?
        var startedAt: Date?
        var finishedAt: Date?

        init(_ m: Book) {
            uid = m.uid
            title = m.title
            author = m.author
            formatRaw = m.formatRaw
            fileName = m.fileName
            coverName = m.coverName
            statusRaw = m.statusRaw
            progress = m.progress
            pageCount = m.pageCount
            pdfPage = m.pdfPage
            spineIndex = m.spineIndex
            spineScroll = m.spineScroll
            addedAt = m.addedAt
            lastOpenedAt = m.lastOpenedAt
            startedAt = m.startedAt
            finishedAt = m.finishedAt
        }

        func apply(to m: Book) {
            m.uid = uid
            m.title = title
            m.author = author
            m.formatRaw = formatRaw
            m.fileName = fileName
            m.coverName = coverName
            m.statusRaw = statusRaw
            m.progress = progress
            m.pageCount = pageCount
            m.pdfPage = pdfPage
            m.spineIndex = spineIndex
            m.spineScroll = spineScroll
            m.addedAt = addedAt
            m.lastOpenedAt = lastOpenedAt
            m.startedAt = startedAt
            m.finishedAt = finishedAt
        }
    }

    struct HighlightRecord: Codable, Equatable {
        var uid: UUID
        var text: String
        var comment: String
        var colorKey: String
        var isFavorite: Bool
        var chapter: String
        var pageIndex: Int
        var spineIndex: Int
        var startOffset: Int
        var endOffset: Int
        var rectsData: Data?
        var createdAt: Date
        var book: UUID

        init?(_ m: Highlight) {
            guard let book = m.book else { return nil }
            uid = m.uid
            text = m.text
            comment = m.comment
            colorKey = m.colorKey
            isFavorite = m.isFavorite
            chapter = m.chapter
            pageIndex = m.pageIndex
            spineIndex = m.spineIndex
            startOffset = m.startOffset
            endOffset = m.endOffset
            rectsData = m.rectsData
            createdAt = m.createdAt
            self.book = book.uid
        }

        func apply(to m: Highlight) {
            m.uid = uid
            m.text = text
            m.comment = comment
            m.colorKey = colorKey
            m.isFavorite = isFavorite
            m.chapter = chapter
            m.pageIndex = pageIndex
            m.spineIndex = spineIndex
            m.startOffset = startOffset
            m.endOffset = endOffset
            m.rectsData = rectsData
            m.createdAt = createdAt
        }
    }

    struct BookmarkRecord: Codable, Equatable {
        var uid: UUID
        var title: String
        var pageIndex: Int
        var spineIndex: Int
        var scroll: Double
        var createdAt: Date
        var book: UUID

        init?(_ m: Bookmark) {
            guard let book = m.book else { return nil }
            uid = m.uid
            title = m.title
            pageIndex = m.pageIndex
            spineIndex = m.spineIndex
            scroll = m.scroll
            createdAt = m.createdAt
            self.book = book.uid
        }

        func apply(to m: Bookmark) {
            m.uid = uid
            m.title = title
            m.pageIndex = pageIndex
            m.spineIndex = spineIndex
            m.scroll = scroll
            m.createdAt = createdAt
        }
    }

    struct ReadingSessionRecord: Codable, Equatable {
        var uid: UUID
        var day: Date
        var seconds: Int
        var book: UUID

        init?(_ m: ReadingSession) {
            guard let book = m.book else { return nil }
            uid = m.uid
            day = m.day
            seconds = m.seconds
            self.book = book.uid
        }

        func apply(to m: ReadingSession) {
            m.uid = uid
            m.day = day
            m.seconds = seconds
        }
    }

    struct NoteRecord: Codable, Equatable {
        var uid: UUID
        var title: String
        var body: String
        var kindRaw: String
        var isFavorite: Bool
        var isPinned: Bool
        var tags: [String]
        var sourceURL: String
        var createdAt: Date
        var updatedAt: Date

        init(_ m: Note) {
            uid = m.uid
            title = m.title
            body = m.body
            kindRaw = m.kindRaw
            isFavorite = m.isFavorite
            isPinned = m.isPinned
            tags = m.tags
            sourceURL = m.sourceURL
            createdAt = m.createdAt
            updatedAt = m.updatedAt
        }

        func apply(to m: Note) {
            m.uid = uid
            m.title = title
            m.body = body
            m.kindRaw = kindRaw
            m.isFavorite = isFavorite
            m.isPinned = isPinned
            m.tags = tags
            m.sourceURL = sourceURL
            m.createdAt = createdAt
            m.updatedAt = updatedAt
        }
    }

    struct FileAttachmentRecord: Codable, Equatable {
        var uid: UUID
        var storedName: String
        var originalName: String
        var ownerKindRaw: String
        var ownerID: UUID
        var createdAt: Date

        init(_ m: FileAttachment) {
            uid = m.uid
            storedName = m.storedName
            originalName = m.originalName
            ownerKindRaw = m.ownerKindRaw
            ownerID = m.ownerID
            createdAt = m.createdAt
        }

        func apply(to m: FileAttachment) {
            m.uid = uid
            m.storedName = storedName
            m.originalName = originalName
            m.ownerKindRaw = ownerKindRaw
            m.ownerID = ownerID
            m.createdAt = createdAt
        }
    }

    struct EntityLinkRecord: Codable, Equatable {
        var uid: UUID
        var aKindRaw: String
        var aID: UUID
        var bKindRaw: String
        var bID: UUID
        var createdAt: Date

        init(_ m: EntityLink) {
            uid = m.uid
            aKindRaw = m.aKindRaw
            aID = m.aID
            bKindRaw = m.bKindRaw
            bID = m.bID
            createdAt = m.createdAt
        }

        func apply(to m: EntityLink) {
            m.uid = uid
            m.aKindRaw = aKindRaw
            m.aID = aID
            m.bKindRaw = bKindRaw
            m.bID = bID
            m.createdAt = createdAt
        }
    }

    struct WordCardRecord: Codable, Equatable {
        var uid: UUID
        var hanzi: String
        var pinyin: String
        var translation: String
        var example: String
        var note: String
        var deck: String
        var box: Int
        var dueAt: Date
        var reviews: Int
        var lapses: Int
        var createdAt: Date

        init(_ m: WordCard) {
            uid = m.uid
            hanzi = m.hanzi
            pinyin = m.pinyin
            translation = m.translation
            example = m.example
            note = m.note
            deck = m.deck
            box = m.box
            dueAt = m.dueAt
            reviews = m.reviews
            lapses = m.lapses
            createdAt = m.createdAt
        }

        func apply(to m: WordCard) {
            m.uid = uid
            m.hanzi = hanzi
            m.pinyin = pinyin
            m.translation = translation
            m.example = example
            m.note = note
            m.deck = deck
            m.box = box
            m.dueAt = dueAt
            m.reviews = reviews
            m.lapses = lapses
            m.createdAt = createdAt
        }
    }

    struct StudyTextRecord: Codable, Equatable {
        var uid: UUID
        var title: String
        var body: String
        var translation: String
        var createdAt: Date
        var updatedAt: Date

        init(_ m: StudyText) {
            uid = m.uid
            title = m.title
            body = m.body
            translation = m.translation
            createdAt = m.createdAt
            updatedAt = m.updatedAt
        }

        func apply(to m: StudyText) {
            m.uid = uid
            m.title = title
            m.body = body
            m.translation = translation
            m.createdAt = createdAt
            m.updatedAt = updatedAt
        }
    }
}
