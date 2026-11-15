import Foundation
import SwiftData

/// Поиск сущностей по uid, связи между ними и корректное удаление со всеми зависимостями.
@MainActor
enum DataService {
    // MARK: Поиск

    private static func first<T: PersistentModel>(_ context: ModelContext, _ predicate: Predicate<T>) -> T? {
        var descriptor = FetchDescriptor<T>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    static func all<T: PersistentModel>(_ type: T.Type, _ context: ModelContext) -> [T] {
        (try? context.fetch(FetchDescriptor<T>())) ?? []
    }

    static func area(_ id: UUID, _ c: ModelContext) -> Area? { first(c, #Predicate<Area> { $0.uid == id }) }
    static func goal(_ id: UUID, _ c: ModelContext) -> Goal? { first(c, #Predicate<Goal> { $0.uid == id }) }
    static func stage(_ id: UUID, _ c: ModelContext) -> Stage? { first(c, #Predicate<Stage> { $0.uid == id }) }
    static func task(_ id: UUID, _ c: ModelContext) -> TaskItem? { first(c, #Predicate<TaskItem> { $0.uid == id }) }
    static func event(_ id: UUID, _ c: ModelContext) -> Event? { first(c, #Predicate<Event> { $0.uid == id }) }
    static func habit(_ id: UUID, _ c: ModelContext) -> Habit? { first(c, #Predicate<Habit> { $0.uid == id }) }
    static func book(_ id: UUID, _ c: ModelContext) -> Book? { first(c, #Predicate<Book> { $0.uid == id }) }
    static func note(_ id: UUID, _ c: ModelContext) -> Note? { first(c, #Predicate<Note> { $0.uid == id }) }
    static func highlight(_ id: UUID, _ c: ModelContext) -> Highlight? { first(c, #Predicate<Highlight> { $0.uid == id }) }

    struct Info {
        let title: String
        let subtitle: String
        let symbol: String
        let colorKey: String
    }

    /// Заголовок и оформление сущности для отображения в списках связей. nil — объект уже удалён.
    static func info(_ ref: EntityRef, _ c: ModelContext) -> Info? {
        let symbol = ref.kind.symbol
        switch ref.kind {
        case .area:
            return area(ref.id, c).map { Info(title: $0.name, subtitle: "Направление", symbol: $0.symbol, colorKey: $0.colorKey) }
        case .goal:
            return goal(ref.id, c).map { Info(title: $0.title, subtitle: $0.area?.name ?? "Цель", symbol: symbol, colorKey: $0.colorKey) }
        case .stage:
            return stage(ref.id, c).map { Info(title: $0.title, subtitle: $0.goal?.title ?? "Этап", symbol: symbol, colorKey: $0.goal?.colorKey ?? "gray") }
        case .task:
            return task(ref.id, c).map { Info(title: $0.title, subtitle: $0.contextTitle.isEmpty ? "Задача" : $0.contextTitle, symbol: $0.isDone ? "checkmark.circle.fill" : symbol, colorKey: $0.colorKey) }
        case .event:
            return event(ref.id, c).map { Info(title: $0.title, subtitle: $0.start.formatted(date: .abbreviated, time: $0.isAllDay ? .omitted : .shortened), symbol: symbol, colorKey: $0.colorKey) }
        case .habit:
            return habit(ref.id, c).map { Info(title: $0.name, subtitle: "Привычка", symbol: $0.symbol, colorKey: $0.colorKey) }
        case .book:
            return book(ref.id, c).map { Info(title: $0.title, subtitle: $0.author.isEmpty ? "Книга" : $0.author, symbol: symbol, colorKey: "brown") }
        case .note:
            return note(ref.id, c).map { Info(title: $0.displayTitle, subtitle: $0.kind.title, symbol: $0.kind.symbol, colorKey: "orange") }
        case .highlight:
            return highlight(ref.id, c).map { Info(title: $0.text, subtitle: $0.sourceTitle, symbol: symbol, colorKey: $0.colorKey) }
        }
    }

    // MARK: Связи

    static func links(for id: UUID, _ c: ModelContext) -> [EntityLink] {
        (try? c.fetch(FetchDescriptor<EntityLink>(predicate: #Predicate { $0.aID == id || $0.bID == id }))) ?? []
    }

    /// Сущности, связанные с данной.
    static func linkedRefs(for id: UUID, _ c: ModelContext) -> [EntityRef] {
        links(for: id, c).compactMap { $0.other(than: id) }
    }

    static func link(_ a: EntityRef, _ b: EntityRef, _ c: ModelContext) {
        guard a.id != b.id else { return }
        let exists = links(for: a.id, c).contains { $0.other(than: a.id)?.id == b.id }
        if !exists { c.insert(EntityLink(a: a, b: b)) }
    }

    // MARK: Удаление

    /// Убирает всё, что ссылается на сущность по uid: связи и вложения вместе с файлами.
    private static func cleanup(_ id: UUID, _ c: ModelContext) {
        for link in links(for: id, c) { c.delete(link) }
        let attachments = (try? c.fetch(FetchDescriptor<FileAttachment>(predicate: #Predicate { $0.ownerID == id }))) ?? []
        for attachment in attachments { delete(attachment, c) }
    }

    static func delete(_ attachment: FileAttachment, _ c: ModelContext) {
        FileStore.remove(attachment.url)
        c.delete(attachment)
    }

    static func delete(_ task: TaskItem, _ c: ModelContext) {
        for sub in task.subtasks ?? [] { cleanup(sub.uid, c) }
        cleanup(task.uid, c)
        c.delete(task)
    }

    static func delete(_ stage: Stage, _ c: ModelContext) {
        for task in stage.tasks ?? [] {
            for sub in task.subtasks ?? [] { cleanup(sub.uid, c) }
            cleanup(task.uid, c)
        }
        cleanup(stage.uid, c)
        c.delete(stage)
    }

    static func delete(_ goal: Goal, _ c: ModelContext) {
        for task in goal.tasks ?? [] { cleanup(task.uid, c) }
        for stage in goal.stages ?? [] { cleanup(stage.uid, c) }
        cleanup(goal.uid, c)
        c.delete(goal)
    }

    static func delete(_ area: Area, _ c: ModelContext) {
        for goal in area.goals ?? [] {
            for task in goal.tasks ?? [] { cleanup(task.uid, c) }
            for stage in goal.stages ?? [] { cleanup(stage.uid, c) }
            cleanup(goal.uid, c)
        }
        cleanup(area.uid, c)
        c.delete(area)
    }

    static func delete(_ event: Event, _ c: ModelContext) {
        cleanup(event.uid, c)
        c.delete(event)
    }

    static func delete(_ habit: Habit, _ c: ModelContext) {
        cleanup(habit.uid, c)
        c.delete(habit)
    }

    static func delete(_ note: Note, _ c: ModelContext) {
        cleanup(note.uid, c)
        c.delete(note)
    }

    static func delete(_ highlight: Highlight, _ c: ModelContext) {
        cleanup(highlight.uid, c)
        c.delete(highlight)
    }

    static func delete(_ book: Book, _ c: ModelContext) {
        for highlight in book.highlights ?? [] { cleanup(highlight.uid, c) }
        cleanup(book.uid, c)
        PaceMarkStore.clear(book.uid)
        // Незавершённые единицы чтения уходят вместе с книгой; заработанные билеты остаются.
        if let game = AppStores.evolution?.mainContext {
            for record in GameTicketService.records(bookUID: book.uid, game) where !record.isCompleted { game.delete(record) }
            try? game.save()
        }
        FileStore.remove(book.directory)
        c.delete(book)
    }

    static func deleteEverything(_ c: ModelContext) {
        for book in all(Book.self, c) { delete(book, c) }
        for area in all(Area.self, c) { delete(area, c) }
        try? c.save()
        for task in all(TaskItem.self, c) { delete(task, c) }
        for event in all(Event.self, c) { delete(event, c) }
        for habit in all(Habit.self, c) { delete(habit, c) }
        for note in all(Note.self, c) { delete(note, c) }
        for link in all(EntityLink.self, c) { c.delete(link) }
        for attachment in all(FileAttachment.self, c) { delete(attachment, c) }
        try? c.save()
        if let game = AppStores.evolution?.mainContext {
            for record in all(ReadingUnitRecord.self, game) { game.delete(record) }
            for run in all(EvolutionRun.self, game) { game.delete(run) }
            for profile in all(EvolutionProfile.self, game) { game.delete(profile) }
            try? game.save()
        }
    }

    // MARK: Привычки

    static func toggle(_ habit: Habit, on day: Date, _ c: ModelContext) {
        if let log = habit.logList.first(where: { $0.day.isSameDay(as: day) }) {
            c.delete(log)
        } else {
            c.insert(HabitLog(day: day.startOfDay, habit: habit))
        }
    }

    static func nextOrder<T>(_ items: [T], _ order: (T) -> Int) -> Int {
        (items.map(order).max() ?? -1) + 1
    }
}

extension EntityLink {
    var a: EntityRef? { EntityKind(rawValue: aKindRaw).map { EntityRef(kind: $0, id: aID) } }
    var b: EntityRef? { EntityKind(rawValue: bKindRaw).map { EntityRef(kind: $0, id: bID) } }
    func other(than id: UUID) -> EntityRef? { aID == id ? b : a }
}
