import Foundation
import SwiftData

@MainActor
extension BackupContents {
    /// Снимок обеих баз и папок слов. Порядок записей постоянный: одинаковые данные дают одинаковую копию.
    init(_ main: ModelContext, words: ModelContext?, folders: [WordFolder], settings: Data) throws {
        self.init()
        func all<M: PersistentModel, R>(_ type: M.Type, _ context: ModelContext, _ record: (M) -> R?, _ uid: (R) -> UUID) throws -> [R] {
            try context.fetch(FetchDescriptor<M>()).compactMap(record).sorted { uid($0).uuidString < uid($1).uuidString }
        }
        areas = try all(Area.self, main, AreaRecord.init, \.uid)
        goals = try all(Goal.self, main, GoalRecord.init, \.uid)
        stages = try all(Stage.self, main, StageRecord.init, \.uid)
        tasks = try all(TaskItem.self, main, TaskItemRecord.init, \.uid)
        events = try all(Event.self, main, EventRecord.init, \.uid)
        habits = try all(Habit.self, main, HabitRecord.init, \.uid)
        habitLogs = try all(HabitLog.self, main, HabitLogRecord.init, \.uid)
        books = try all(Book.self, main, BookRecord.init, \.uid)
        highlights = try all(Highlight.self, main, HighlightRecord.init, \.uid)
        bookmarks = try all(Bookmark.self, main, BookmarkRecord.init, \.uid)
        sessions = try all(ReadingSession.self, main, ReadingSessionRecord.init, \.uid)
        notes = try all(Note.self, main, NoteRecord.init, \.uid)
        attachments = try all(FileAttachment.self, main, FileAttachmentRecord.init, \.uid)
        links = try all(EntityLink.self, main, EntityLinkRecord.init, \.uid)
        if let words {
            self.words = try all(WordCard.self, words, WordCardRecord.init, \.uid)
            texts = try all(StudyText.self, words, StudyTextRecord.init, \.uid)
        }
        self.folders = folders
        self.settings = settings
    }

    /// Добавляет в базы то, чего в них нет. Существующие записи не меняются и не удаляются,
    /// поэтому повторное восстановление ничего не портит и не создаёт дублей. Возвращает число добавленных записей.
    func insertMissing(into main: ModelContext, words: ModelContext?) throws -> Int {
        var added = 0
        func merge<M: PersistentModel, R>(_ records: [R], _ context: ModelContext, _ modelID: (M) -> UUID, _ recordID: (R) -> UUID,
                                          make: (R) -> M?) throws -> [UUID: M] {
            var known = Dictionary(try context.fetch(FetchDescriptor<M>()).map { (modelID($0), $0) }, uniquingKeysWith: { first, _ in first })
            for record in records where known[recordID(record)] == nil {
                guard let model = make(record) else { continue }
                context.insert(model)
                known[recordID(record)] = model
                added += 1
            }
            return known
        }
        let areas: [UUID: Area] = try merge(self.areas, main, \.uid, \.uid) { r in
            let m = Area(name: r.name)
            r.apply(to: m)
            return m
        }
        let goals: [UUID: Goal] = try merge(self.goals, main, \.uid, \.uid) { r in
            let m = Goal(title: r.title, area: r.area.flatMap { areas[$0] })
            r.apply(to: m)
            return m
        }
        let stages: [UUID: Stage] = try merge(self.stages, main, \.uid, \.uid) { r in
            let m = Stage(title: r.title, goal: r.goal.flatMap { goals[$0] })
            r.apply(to: m)
            return m
        }
        let tasks: [UUID: TaskItem] = try merge(self.tasks, main, \.uid, \.uid) { r in
            let m = TaskItem(title: r.title, goal: r.goal.flatMap { goals[$0] }, stage: r.stage.flatMap { stages[$0] })
            r.apply(to: m)
            return m
        }
        for record in self.tasks { if let parent = record.parent, let task = tasks[record.uid], task.parent == nil { task.parent = tasks[parent] } }
        let _: [UUID: Event] = try merge(self.events, main, \.uid, \.uid) { r in
            let m = Event(title: r.title, start: r.start, end: r.end)
            r.apply(to: m)
            return m
        }
        let habits: [UUID: Habit] = try merge(self.habits, main, \.uid, \.uid) { r in
            let m = Habit(name: r.name)
            r.apply(to: m)
            return m
        }
        let _: [UUID: HabitLog] = try merge(self.habitLogs, main, \.uid, \.uid) { r in
            guard let habit = habits[r.habit] else { return nil }
            let m = HabitLog(day: r.day, habit: habit)
            r.apply(to: m)
            return m
        }
        let books: [UUID: Book] = try merge(self.books, main, \.uid, \.uid) { r in
            let m = Book(uid: r.uid, title: r.title, author: r.author, format: .epub)
            r.apply(to: m)
            return m
        }
        let _: [UUID: Highlight] = try merge(self.highlights, main, \.uid, \.uid) { r in
            guard let book = books[r.book] else { return nil }
            let m = Highlight(text: r.text, colorKey: r.colorKey, book: book)
            r.apply(to: m)
            return m
        }
        let _: [UUID: Bookmark] = try merge(self.bookmarks, main, \.uid, \.uid) { r in
            guard let book = books[r.book] else { return nil }
            let m = Bookmark(title: r.title, book: book)
            r.apply(to: m)
            return m
        }
        let _: [UUID: ReadingSession] = try merge(self.sessions, main, \.uid, \.uid) { r in
            guard let book = books[r.book] else { return nil }
            let m = ReadingSession(day: r.day, seconds: r.seconds, book: book)
            r.apply(to: m)
            return m
        }
        let _: [UUID: Note] = try merge(self.notes, main, \.uid, \.uid) { r in
            let m = Note()
            r.apply(to: m)
            return m
        }
        let _: [UUID: FileAttachment] = try merge(self.attachments, main, \.uid, \.uid) { r in
            let m = FileAttachment(storedName: r.storedName, originalName: r.originalName, ownerKind: .note, ownerID: r.ownerID)
            r.apply(to: m)
            return m
        }
        let _: [UUID: EntityLink] = try merge(self.links, main, \.uid, \.uid) { r in
            let m = EntityLink(a: EntityRef(kind: .note, id: r.aID), b: EntityRef(kind: .note, id: r.bID))
            r.apply(to: m)
            return m
        }
        if let words {
            let _: [UUID: WordCard] = try merge(self.words, words, \.uid, \.uid) { r in
                let m = WordCard()
                r.apply(to: m)
                return m
            }
            let _: [UUID: StudyText] = try merge(self.texts, words, \.uid, \.uid) { r in
                let m = StudyText()
                r.apply(to: m)
                return m
            }
        }
        try main.save()
        try words?.save()
        return added
    }
}
