import Foundation
import SwiftData

extension SchemaV1 {
    @Model final class Area {
        var uid: UUID = UUID()
        var name: String = ""
        var detail: String = ""
        var colorKey: String = "blue"
        var symbol: String = "square.stack.3d.up"
        var order: Int = 0
        var isArchived: Bool = false
        var createdAt: Date = Date()
        @Relationship(deleteRule: .cascade, inverse: \Goal.area) var goals: [Goal]? = []

        init(name: String, colorKey: String = "blue", symbol: String = "square.stack.3d.up", order: Int = 0) {
            self.name = name
            self.colorKey = colorKey
            self.symbol = symbol
            self.order = order
        }
    }

    @Model final class Goal {
        var uid: UUID = UUID()
        var title: String = ""
        var detail: String = ""
        var statusRaw: String = "active"
        var priorityRaw: Int = 0
        var order: Int = 0
        var dueDate: Date?
        var createdAt: Date = Date()
        var completedAt: Date?
        var area: Area?
        @Relationship(deleteRule: .cascade, inverse: \Stage.goal) var stages: [Stage]? = []
        @Relationship(deleteRule: .cascade, inverse: \TaskItem.goal) var tasks: [TaskItem]? = []

        init(title: String, area: Area?, order: Int = 0) {
            self.title = title
            self.area = area
            self.order = order
        }
    }

    @Model final class Stage {
        var uid: UUID = UUID()
        var title: String = ""
        var detail: String = ""
        var statusRaw: String = "active"
        var order: Int = 0
        var dueDate: Date?
        var createdAt: Date = Date()
        var completedAt: Date?
        var goal: Goal?
        @Relationship(deleteRule: .cascade, inverse: \TaskItem.stage) var tasks: [TaskItem]? = []

        init(title: String, goal: Goal?, order: Int = 0) {
            self.title = title
            self.goal = goal
            self.order = order
        }
    }

    /// Задача. Может жить в этапе, прямо в цели или во «Входящих» (без цели).
    /// `scheduledAt` — когда делать (попадает в календарь), `dueDate` — крайний срок.
    @Model final class TaskItem {
        var uid: UUID = UUID()
        var title: String = ""
        var detail: String = ""
        var isDone: Bool = false
        var isPaused: Bool = false
        var completedAt: Date?
        var priorityRaw: Int = 0
        var order: Int = 0
        var dueDate: Date?
        var scheduledAt: Date?
        var hasTime: Bool = false
        var durationMinutes: Int = 30
        var reminder: Bool = false
        var createdAt: Date = Date()
        var goal: Goal?
        var stage: Stage?
        var parent: TaskItem?
        @Relationship(deleteRule: .cascade, inverse: \TaskItem.parent) var subtasks: [TaskItem]? = []

        init(title: String, goal: Goal? = nil, stage: Stage? = nil, order: Int = 0) {
            self.title = title
            self.goal = goal
            self.stage = stage
            self.order = order
        }
    }
}

extension Area {
    var goalList: [Goal] { (goals ?? []).filter { !$0.isDeleted }.sorted { $0.order < $1.order } }
    var activeGoals: [Goal] { goalList.filter { $0.status != .done } }
    var progress: Double {
        let list = goalList
        guard !list.isEmpty else { return 0 }
        return list.map(\.progress).reduce(0, +) / Double(list.count)
    }
}

extension Goal {
    var status: ItemStatus {
        get { ItemStatus(rawValue: statusRaw) ?? .active }
        set {
            statusRaw = newValue.rawValue
            completedAt = newValue == .done ? (completedAt ?? Date()) : nil
        }
    }
    var priority: Priority {
        get { Priority(rawValue: priorityRaw) ?? .none }
        set { priorityRaw = newValue.rawValue }
    }
    var stageList: [Stage] { (stages ?? []).filter { !$0.isDeleted }.sorted { $0.order < $1.order } }
    /// Задачи верхнего уровня (без подзадач).
    var topTasks: [TaskItem] { (tasks ?? []).filter { $0.parent == nil && !$0.isDeleted } }
    var looseTasks: [TaskItem] { topTasks.filter { $0.stage == nil }.sorted { $0.order < $1.order } }
    var colorKey: String { area?.colorKey ?? "brown" }

    var progress: Double {
        let list = topTasks
        if list.isEmpty { return status == .done ? 1 : 0 }
        return Double(list.filter(\.isDone).count) / Double(list.count)
    }
    var currentStage: Stage? { stageList.first { $0.status == .active } }
}

extension Stage {
    var status: ItemStatus {
        get { ItemStatus(rawValue: statusRaw) ?? .active }
        set {
            statusRaw = newValue.rawValue
            completedAt = newValue == .done ? (completedAt ?? Date()) : nil
        }
    }
    var taskList: [TaskItem] { (tasks ?? []).filter { $0.parent == nil && !$0.isDeleted }.sorted { $0.order < $1.order } }
    var progress: Double {
        let list = taskList
        if list.isEmpty { return status == .done ? 1 : 0 }
        return Double(list.filter(\.isDone).count) / Double(list.count)
    }
}

extension TaskItem {
    var priority: Priority {
        get { Priority(rawValue: priorityRaw) ?? .none }
        set { priorityRaw = newValue.rawValue }
    }
    var subtaskList: [TaskItem] { (subtasks ?? []).filter { !$0.isDeleted }.sorted { $0.order < $1.order } }
    var colorKey: String { goal?.area?.colorKey ?? parent?.goal?.area?.colorKey ?? "gray" }
    var contextTitle: String {
        [goal?.area?.name, goal?.title, stage?.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var scheduledEnd: Date? {
        guard let scheduledAt, hasTime else { return nil }
        return scheduledAt.addingTimeInterval(TimeInterval(max(durationMinutes, 5) * 60))
    }

    func setDone(_ done: Bool) {
        isDone = done
        completedAt = done ? Date() : nil
    }

    /// Задача относится к дню: запланирована на него, либо у неё в этот день срок.
    func belongs(to day: Date, calendar: Calendar = .current) -> Bool {
        if let scheduledAt, calendar.isDate(scheduledAt, inSameDayAs: day) { return true }
        if scheduledAt == nil, let dueDate, calendar.isDate(dueDate, inSameDayAs: day) { return true }
        return false
    }

    func isOverdue(asOf now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard !isDone, !isPaused else { return false }
        let today = calendar.startOfDay(for: now)
        if let scheduledAt, scheduledAt < today { return true }
        if let dueDate, dueDate < today { return true }
        return false
    }
}
