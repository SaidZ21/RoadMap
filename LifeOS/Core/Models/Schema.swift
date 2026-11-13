import Foundation
import SwiftData

/// Версионированная схема: все модели живут внутри SchemaV1, чтобы будущие изменения
/// проходили через SchemaMigrationPlan без потери данных.
enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Area.self, Goal.self, Stage.self, TaskItem.self,
         Event.self, Habit.self, HabitLog.self,
         Book.self, Highlight.self, Bookmark.self, ReadingSession.self,
         Note.self, FileAttachment.self, EntityLink.self, VocabularyWord.self,
         StudyFolder.self, StudySet.self, Flashcard.self, StudyLog.self]
    }
}

enum LifeOSMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

typealias Area = SchemaV1.Area
typealias Goal = SchemaV1.Goal
typealias Stage = SchemaV1.Stage
typealias TaskItem = SchemaV1.TaskItem
typealias Event = SchemaV1.Event
typealias Habit = SchemaV1.Habit
typealias HabitLog = SchemaV1.HabitLog
typealias Book = SchemaV1.Book
typealias Highlight = SchemaV1.Highlight
typealias Bookmark = SchemaV1.Bookmark
typealias ReadingSession = SchemaV1.ReadingSession
typealias Note = SchemaV1.Note
typealias FileAttachment = SchemaV1.FileAttachment
typealias EntityLink = SchemaV1.EntityLink
typealias VocabularyWord = SchemaV1.VocabularyWord

enum AppContainer {
    static func make(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, migrationPlan: LifeOSMigrationPlan.self, configurations: [config])
    }
}
