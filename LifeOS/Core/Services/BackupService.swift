import Foundation
import SwiftData

/// Экспорт всех данных в один читаемый JSON-файл (без файлов книг и вложений).
@MainActor
enum BackupService {
    static func export(_ c: ModelContext) throws -> URL {
        let iso = ISO8601DateFormatter()
        func d(_ date: Date?) -> Any { date.map { iso.string(from: $0) } ?? NSNull() }
        func id(_ uuid: UUID?) -> Any { uuid?.uuidString ?? NSNull() }
        func text(_ data: Data?) -> Any { data.flatMap { String(data: $0, encoding: .utf8) } ?? NSNull() }

        var root: [String: Any] = ["version": 2, "exportedAt": iso.string(from: Date())]
        root["areas"] = DataService.all(Area.self, c).map {
            ["uid": $0.uid.uuidString, "name": $0.name, "detail": $0.detail, "color": $0.colorKey, "symbol": $0.symbol,
             "order": $0.order, "archived": $0.isArchived, "createdAt": d($0.createdAt)] as [String: Any]
        }
        root["goals"] = DataService.all(Goal.self, c).map {
            ["uid": $0.uid.uuidString, "title": $0.title, "detail": $0.detail, "status": $0.statusRaw, "priority": $0.priorityRaw,
             "order": $0.order, "dueDate": d($0.dueDate), "createdAt": d($0.createdAt), "completedAt": d($0.completedAt),
             "area": id($0.area?.uid)] as [String: Any]
        }
        root["stages"] = DataService.all(Stage.self, c).map {
            ["uid": $0.uid.uuidString, "title": $0.title, "detail": $0.detail, "status": $0.statusRaw, "order": $0.order,
             "dueDate": d($0.dueDate), "completedAt": d($0.completedAt), "goal": id($0.goal?.uid)] as [String: Any]
        }
        root["tasks"] = DataService.all(TaskItem.self, c).map {
            ["uid": $0.uid.uuidString, "title": $0.title, "detail": $0.detail, "done": $0.isDone, "paused": $0.isPaused,
             "completedAt": d($0.completedAt), "priority": $0.priorityRaw, "order": $0.order, "dueDate": d($0.dueDate),
             "scheduledAt": d($0.scheduledAt), "hasTime": $0.hasTime, "duration": $0.durationMinutes, "reminder": $0.reminder,
             "goal": id($0.goal?.uid), "stage": id($0.stage?.uid), "parent": id($0.parent?.uid)] as [String: Any]
        }
        root["events"] = DataService.all(Event.self, c).map {
            ["uid": $0.uid.uuidString, "title": $0.title, "detail": $0.detail, "start": d($0.start), "end": d($0.end),
             "allDay": $0.isAllDay, "color": $0.colorKey, "recurrence": $0.recurrenceRaw, "interval": $0.interval,
             "weekdays": $0.weekdays, "recurrenceEnd": d($0.recurrenceEnd), "skipped": $0.skippedDays.map { iso.string(from: $0) },
             "reminderMinutes": $0.reminderMinutes] as [String: Any]
        }
        root["habits"] = DataService.all(Habit.self, c).map {
            ["uid": $0.uid.uuidString, "name": $0.name, "symbol": $0.symbol, "color": $0.colorKey, "frequency": $0.frequencyRaw,
             "weekdays": $0.weekdays, "timesPerWeek": $0.timesPerWeek, "archived": $0.isArchived, "createdAt": d($0.createdAt),
             "log": $0.logList.map { iso.string(from: $0.day) }.sorted()] as [String: Any]
        }
        root["books"] = DataService.all(Book.self, c).map {
            ["uid": $0.uid.uuidString, "title": $0.title, "author": $0.author, "format": $0.formatRaw, "status": $0.statusRaw,
             "progress": $0.progress, "addedAt": d($0.addedAt), "startedAt": d($0.startedAt), "finishedAt": d($0.finishedAt),
             "bookmarks": $0.bookmarkList.map { ["title": $0.title, "page": $0.pageIndex, "spine": $0.spineIndex, "scroll": $0.scroll] as [String: Any] },
             "readingSeconds": ($0.sessions ?? []).map(\.seconds).reduce(0, +)] as [String: Any]
        }
        root["highlights"] = DataService.all(Highlight.self, c).map {
            ["uid": $0.uid.uuidString, "text": $0.text, "comment": $0.comment, "color": $0.colorKey, "favorite": $0.isFavorite,
             "chapter": $0.chapter, "page": $0.pageIndex, "spine": $0.spineIndex, "start": $0.startOffset, "end": $0.endOffset,
             "createdAt": d($0.createdAt), "book": id($0.book?.uid)] as [String: Any]
        }
        root["notes"] = DataService.all(Note.self, c).map {
            ["uid": $0.uid.uuidString, "title": $0.title, "body": $0.body, "kind": $0.kindRaw, "favorite": $0.isFavorite,
             "pinned": $0.isPinned, "tags": $0.tags, "url": $0.sourceURL, "createdAt": d($0.createdAt), "updatedAt": d($0.updatedAt)] as [String: Any]
        }
        root["links"] = DataService.all(EntityLink.self, c).map {
            ["aKind": $0.aKindRaw, "a": $0.aID.uuidString, "bKind": $0.bKindRaw, "b": $0.bID.uuidString] as [String: Any]
        }
        if let game = AppStores.evolution?.mainContext {
            root["readingUnits"] = DataService.all(ReadingUnitRecord.self, game).map {
                ["uid": $0.uid.uuidString, "book": $0.bookUID.uuidString, "bookTitle": $0.bookTitle, "key": $0.unitKey,
                 "title": $0.title, "source": $0.sourceTypeRaw, "start": $0.startIndex, "end": $0.endIndex,
                 "progress": $0.furthestProgress, "seconds": $0.secondsSpent, "completedAt": d($0.completedAt),
                 "ticketConsumedAt": d($0.ticketConsumedAt), "createdAt": d($0.createdAt)] as [String: Any]
            }
            root["evolutionProfile"] = DataService.all(EvolutionProfile.self, game).map {
                ["uid": $0.uid.uuidString, "experience": $0.experience, "resources": $0.resources, "stage": $0.evolutionStage,
                 "camp": $0.campLevels, "createdAt": d($0.createdAt), "updatedAt": d($0.updatedAt)] as [String: Any]
            }
            root["evolutionRuns"] = DataService.all(EvolutionRun.self, game).map {
                ["uid": $0.uid.uuidString, "readingUnit": $0.readingUnitUID.uuidString, "startedAt": d($0.startedAt),
                 "finishedAt": d($0.finishedAt), "duration": $0.durationSeconds, "result": $0.resultRaw, "wave": $0.waveReached,
                 "enemies": $0.enemiesDefeated, "experience": $0.experienceEarned, "resources": $0.resourcesEarned,
                 "checkpoint": text($0.saveStateData)] as [String: Any]
            }
        }

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        let stamp = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LifeOS-backup-\(stamp).json")
        try data.write(to: url, options: .atomic)
        return url
    }
}
