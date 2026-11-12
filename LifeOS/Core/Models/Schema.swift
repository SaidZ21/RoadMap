import Foundation
import SwiftData

/// Версионированная схема: модели живут внутри SchemaV1/SchemaV2, чтобы будущие изменения
/// проходили через SchemaMigrationPlan без потери данных.
enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Area.self, Goal.self, Stage.self, TaskItem.self,
         Event.self, Habit.self, HabitLog.self,
         Book.self, Highlight.self, Bookmark.self, ReadingSession.self,
         Note.self, FileAttachment.self, EntityLink.self]
    }
}

/// Версия 2 добавляет учёт единиц чтения и данные игры Evolution. Модели версии 1 не меняются,
/// поэтому миграция лёгкая: существующие данные остаются на месте.
enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] {
        let added: [any PersistentModel.Type] = [ReadingUnitRecord.self, EvolutionProfile.self, EvolutionRun.self]
        return SchemaV1.models + added
    }
}

enum LifeOSMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)]
    }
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
typealias ReadingUnitRecord = SchemaV2.ReadingUnitRecord
typealias EvolutionProfile = SchemaV2.EvolutionProfile
typealias EvolutionRun = SchemaV2.EvolutionRun

enum AppContainer {
    static func make(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV2.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, migrationPlan: LifeOSMigrationPlan.self, configurations: [config])
    }
}
