import Foundation
import SwiftData

extension SchemaV2 {
    /// Единица чтения (глава EPUB, раздел PDF) и одновременно билет на экспедицию:
    /// завершённая запись без `ticketConsumedAt` — свободный билет.
    @Model final class ReadingUnitRecord {
        var uid: UUID = UUID()
        var bookUID: UUID = UUID()
        /// Стабильный ключ единицы внутри книги; пара книга + ключ уникальна.
        var unitKey: String = ""
        var title: String = ""
        var bookTitle: String = ""
        var sourceTypeRaw: String = "epubTOC"
        /// EPUB: индексы spine; PDF: индексы страниц. Обе границы включительно.
        var startIndex: Int = 0
        var endIndex: Int = 0
        var furthestProgress: Double = 0
        var secondsSpent: Int = 0
        var completedAt: Date?
        var ticketConsumedAt: Date?
        var createdAt: Date = Date()

        init(bookUID: UUID, unitKey: String, title: String, source: ReadingUnitSource, start: Int, end: Int) {
            self.bookUID = bookUID
            self.unitKey = unitKey
            self.title = title
            self.sourceTypeRaw = source.rawValue
            self.startIndex = start
            self.endIndex = end
        }
    }

    /// Профиль игры Evolution. Создаётся при первом входе в игру.
    @Model final class EvolutionProfile {
        var uid: UUID = UUID()
        var experience: Int = 0
        var resources: Int = 0
        var evolutionStage: Int = 0
        /// JSON-словарь «постройка лагеря → уровень».
        var unlockedUpgradesData: Data = Data()
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init() {}
    }

    /// Забег: активный или завершённый. Билет, которым он оплачен, — `readingUnitUID`.
    @Model final class EvolutionRun {
        var uid: UUID = UUID()
        var readingUnitUID: UUID = UUID()
        var startedAt: Date = Date()
        var finishedAt: Date?
        var durationSeconds: Int = 0
        var resultRaw: String = "active"
        var waveReached: Int = 0
        var enemiesDefeated: Int = 0
        var experienceEarned: Int = 0
        var resourcesEarned: Int = 0
        /// Контрольная точка активного забега (JSON `RunSnapshot`).
        var saveStateData: Data?
        var createdAt: Date = Date()

        init(readingUnitUID: UUID) {
            self.readingUnitUID = readingUnitUID
        }
    }
}

enum RunResult: String, Sendable {
    case active, victory, defeat, abandoned

    var title: String {
        switch self {
        case .active: "Идёт"
        case .victory: "Победа"
        case .defeat: "Поражение"
        case .abandoned: "Отступление"
        }
    }
}

extension ReadingUnitRecord {
    var source: ReadingUnitSource { ReadingUnitSource(rawValue: sourceTypeRaw) ?? .epubTOC }
    var isCompleted: Bool { completedAt != nil }
    /// Свободный билет: глава завершена, забег по ней ещё не начинался.
    var isTicket: Bool { completedAt != nil && ticketConsumedAt == nil }
    var unit: ReadingUnit {
        ReadingUnit(key: unitKey, title: title, source: source, start: startIndex, end: endIndex,
                    weight: max(endIndex - startIndex + 1, 1))
    }
}

extension EvolutionRun {
    var result: RunResult {
        get { RunResult(rawValue: resultRaw) ?? .active }
        set { resultRaw = newValue.rawValue }
    }
    var isActive: Bool { result == .active }
}

extension EvolutionProfile {
    var campLevels: [String: Int] {
        get { (try? JSONDecoder().decode([String: Int].self, from: unlockedUpgradesData)) ?? [:] }
        set {
            unlockedUpgradesData = (try? JSONEncoder().encode(newValue)) ?? Data()
            updatedAt = Date()
        }
    }
}
