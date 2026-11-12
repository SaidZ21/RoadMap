import Foundation
import SwiftData

/// Слова и тексты для изучения китайского лежат в отдельном хранилище (свой файл базы).
/// Основная база с книгами и цитатами при этом не меняется, поэтому обновление приложения
/// не требует миграции уже накопленных данных.
enum WordsSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [WordCard.self, StudyText.self] }

    @Model final class WordCard {
        var uid: UUID = UUID()
        var hanzi: String = ""
        var pinyin: String = ""
        var translation: String = ""
        var example: String = ""
        var note: String = ""
        var deck: String = ""
        /// Ступень интервального повторения: 0 — новая, 6 — выучена.
        var box: Int = 0
        var dueAt: Date = Date()
        var reviews: Int = 0
        var lapses: Int = 0
        var createdAt: Date = Date()

        init(hanzi: String = "", pinyin: String = "", translation: String = "", deck: String = "") {
            self.hanzi = hanzi
            self.pinyin = pinyin
            self.translation = translation
            self.deck = deck
        }
    }

    @Model final class StudyText {
        var uid: UUID = UUID()
        var title: String = ""
        var body: String = ""
        var translation: String = ""
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init(title: String = "", body: String = "") {
            self.title = title
            self.body = body
        }
    }
}

enum WordsMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [WordsSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

typealias WordCard = WordsSchemaV1.WordCard
typealias StudyText = WordsSchemaV1.StudyText

enum WordsContainer {
    static func make() throws -> ModelContainer {
        let schema = Schema(versionedSchema: WordsSchemaV1.self)
        let url = FileStore.root.appendingPathComponent("Words.store")
        let config = ModelConfiguration("Words", schema: schema, url: url)
        return try ModelContainer(for: schema, migrationPlan: WordsMigrationPlan.self, configurations: [config])
    }
}

extension WordCard {
    /// Интервалы между повторениями по ступеням, в днях.
    static let intervals = [0, 1, 2, 4, 8, 16, 32]

    var isLearned: Bool { box >= Self.intervals.count - 1 }
    var isDue: Bool { dueAt <= Date() }
    var isBlank: Bool {
        hanzi.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Правильный ответ поднимает карточку на ступень, ошибка возвращает её в начало.
    func answer(correct: Bool) {
        reviews += 1
        if correct {
            box = min(box + 1, Self.intervals.count - 1)
            dueAt = Calendar.current.date(byAdding: .day, value: Self.intervals[box], to: Date().startOfDay) ?? Date()
        } else {
            lapses += 1
            box = 1
            dueAt = Date().addingTimeInterval(600)
        }
    }
}
