import Foundation
import SwiftData

/// Выдача, подсчёт и расходование билетов. Все операции идемпотентны:
/// одна завершённая единица чтения — один билет — один забег.
@MainActor
enum GameTicketService {
    /// Запись единицы чтения для книги; создаётся при первом входе в единицу.
    static func record(bookUID: UUID, bookTitle: String, unit: ReadingUnit, _ c: ModelContext) -> ReadingUnitRecord {
        let key = unit.key
        let descriptor = FetchDescriptor<ReadingUnitRecord>(
            predicate: #Predicate { $0.bookUID == bookUID && $0.unitKey == key },
            sortBy: [SortDescriptor(\.createdAt)])
        if let existing = try? c.fetch(descriptor).first { return existing }
        let record = ReadingUnitRecord(bookUID: bookUID, unitKey: key, title: unit.title, source: unit.source,
                                       start: unit.start, end: unit.end)
        record.bookTitle = bookTitle
        c.insert(record)
        return record
    }

    static func records(bookUID: UUID, _ c: ModelContext) -> [ReadingUnitRecord] {
        let descriptor = FetchDescriptor<ReadingUnitRecord>(predicate: #Predicate { $0.bookUID == bookUID },
                                                            sortBy: [SortDescriptor(\.startIndex)])
        return (try? c.fetch(descriptor)) ?? []
    }

    /// Завершает единицу и тем самым выдаёт билет. Повторный вызов ничего не меняет.
    @discardableResult
    static func complete(_ record: ReadingUnitRecord, _ c: ModelContext) -> Bool {
        guard record.completedAt == nil else { return false }
        record.completedAt = Date()
        record.furthestProgress = 1
        try? c.save()
        return true
    }

    /// Свободные билеты, от самого старого к новому.
    static func tickets(_ c: ModelContext) -> [ReadingUnitRecord] {
        DataService.all(ReadingUnitRecord.self, c)
            .filter(\.isTicket)
            .sorted { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }
    }

    /// Пробные билеты, чтобы игру можно было попробовать до первой прочитанной главы.
    /// Ключи фиксированы, поэтому повторный вызов новых билетов не создаёт.
    static let trialTickets = 5
    private static let trialBook = UUID(uuidString: "00000000-0000-0000-0000-0000000E0001") ?? UUID()

    static func grantTrialTickets(_ c: ModelContext) {
        for number in 1...trialTickets {
            let unit = ReadingUnit(key: "trial:\(number)", title: "Пробный билет \(number)", source: .epubSpine,
                                   start: 0, end: 0, weight: 1)
            complete(record(bookUID: trialBook, bookTitle: "Пробные билеты", unit: unit, c), c)
        }
    }

    static func activeRun(_ c: ModelContext) -> EvolutionRun? {
        DataService.all(EvolutionRun.self, c).filter(\.isActive).max { $0.startedAt < $1.startedAt }
    }

    /// Начинает забег. Если активный забег уже есть, возвращает его и билет не тратит.
    /// Без свободного билета возвращает nil.
    static func startRun(_ c: ModelContext) -> EvolutionRun? {
        if let active = activeRun(c) { return active }
        guard let ticket = tickets(c).first else { return nil }
        ticket.ticketConsumedAt = Date()
        let run = EvolutionRun(readingUnitUID: ticket.uid)
        c.insert(run)
        try? c.save()
        return run
    }
}
