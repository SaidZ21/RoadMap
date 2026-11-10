import Foundation

struct Occurrence: Identifiable {
    let event: Event
    let start: Date
    let end: Date
    var id: String { "\(event.uid.uuidString)-\(Int(start.timeIntervalSince1970))" }
}

struct Deadline: Identifiable {
    let ref: EntityRef
    let title: String
    let date: Date
    let colorKey: String
    var id: UUID { ref.id }
}

/// Элемент единого календаря: событие, задача или срок из Roadmap.
enum AgendaItem: Identifiable {
    case event(Occurrence)
    case task(TaskItem)
    case deadline(Deadline)

    var id: String {
        switch self {
        case .event(let o): "e-" + o.id
        case .task(let t): "t-" + t.uid.uuidString
        case .deadline(let d): "d-" + d.id.uuidString
        }
    }
    var title: String {
        switch self {
        case .event(let o): o.event.title
        case .task(let t): t.title
        case .deadline(let d): d.title
        }
    }
    var colorKey: String {
        switch self {
        case .event(let o): o.event.colorKey
        case .task(let t): t.colorKey
        case .deadline(let d): d.colorKey
        }
    }
    /// Время начала, если элемент привязан к часам.
    var start: Date? {
        switch self {
        case .event(let o): o.event.isAllDay ? nil : o.start
        case .task(let t): t.hasTime ? t.scheduledAt : nil
        case .deadline: nil
        }
    }
    var end: Date? {
        switch self {
        case .event(let o): o.event.isAllDay ? nil : o.end
        case .task(let t): t.scheduledEnd
        case .deadline: nil
        }
    }
    var isDone: Bool {
        if case .task(let t) = self { return t.isDone }
        return false
    }
    var symbol: String {
        switch self {
        case .event: "calendar"
        case .task(let t): t.isDone ? "checkmark.circle.fill" : "circle"
        case .deadline: "flag.fill"
        }
    }
}

enum Agenda {
    static func occurrence(of event: Event, on day: Date, calendar: Calendar = .current) -> Occurrence? {
        guard event.rule.occurs(on: day, calendar: calendar) else { return nil }
        let dayStart = calendar.startOfDay(for: day)
        if event.isAllDay {
            return Occurrence(event: event, start: dayStart, end: dayStart.addingTimeInterval(86_399))
        }
        let start = dayStart.settingTime(from: event.start)
        let length = max(event.end.timeIntervalSince(event.start), 300)
        return Occurrence(event: event, start: start, end: start.addingTimeInterval(length))
    }

    static func items(on day: Date, events: [Event], tasks: [TaskItem], goals: [Goal] = [], stages: [Stage] = []) -> [AgendaItem] {
        let cal = Calendar.current
        var result: [AgendaItem] = events.compactMap { occurrence(of: $0, on: day, calendar: cal) }.map(AgendaItem.event)
        result += tasks.filter { !$0.isPaused && $0.belongs(to: day, calendar: cal) }.map(AgendaItem.task)
        result += deadlines(goals: goals, stages: stages)
            .filter { cal.isDate($0.date, inSameDayAs: day) }
            .map(AgendaItem.deadline)
        return result.sorted { lhs, rhs in
            switch (lhs.start, rhs.start) {
            case let (a?, b?): a < b
            case (nil, _?): true
            case (_?, nil): false
            case (nil, nil): lhs.title < rhs.title
            }
        }
    }

    static func deadlines(goals: [Goal], stages: [Stage]) -> [Deadline] {
        var list: [Deadline] = []
        for goal in goals where goal.status == .active {
            if let date = goal.dueDate {
                list.append(Deadline(ref: EntityRef(kind: .goal, id: goal.uid), title: "Срок цели: \(goal.title)", date: date, colorKey: goal.colorKey))
            }
        }
        for stage in stages where stage.status == .active {
            if let date = stage.dueDate, stage.goal?.status != .done {
                list.append(Deadline(ref: EntityRef(kind: .stage, id: stage.uid), title: "Срок этапа: \(stage.title)", date: date, colorKey: stage.goal?.colorKey ?? "gray"))
            }
        }
        return list
    }

    /// Ближайшие элементы после указанного дня, не более `limit`.
    static func upcoming(after day: Date, days: Int, limit: Int, events: [Event], tasks: [TaskItem], goals: [Goal], stages: [Stage]) -> [(day: Date, item: AgendaItem)] {
        var result: [(day: Date, item: AgendaItem)] = []
        for offset in 1...max(days, 1) {
            let d = day.startOfDay.adding(days: offset)
            for item in items(on: d, events: events, tasks: tasks, goals: goals, stages: stages) where !item.isDone {
                result.append((day: d, item: item))
                if result.count >= limit { return result }
            }
        }
        return result
    }
}

enum HabitEngine {
    static func isDue(_ habit: Habit, on day: Date) -> Bool {
        guard day.startOfDay >= habit.createdAt.startOfDay else { return false }
        switch habit.frequency {
        case .daily, .perWeek: return true
        case .weekdays: return habit.weekdays.isEmpty || habit.weekdays.contains(day.weekday)
        }
    }

    static func isDone(_ habit: Habit, on day: Date) -> Bool {
        habit.logList.contains { $0.day.isSameDay(as: day) }
    }

    static func doneCount(_ habit: Habit, inWeekOf day: Date) -> Int {
        let start = day.startOfWeek
        let end = start.adding(days: 7)
        return habit.logList.filter { $0.day >= start && $0.day < end }.count
    }

    /// Нужно ли показывать привычку как невыполненную на этот день.
    static func isPending(_ habit: Habit, on day: Date) -> Bool {
        guard isDue(habit, on: day), !isDone(habit, on: day) else { return false }
        if habit.frequency == .perWeek { return doneCount(habit, inWeekOf: day) < habit.timesPerWeek }
        return true
    }

    /// Текущая серия: дни подряд (для недельной цели — недели подряд).
    static func streak(_ habit: Habit, asOf today: Date = Date()) -> Int {
        let days = Set(habit.logList.map { $0.day.startOfDay })
        if habit.frequency == .perWeek {
            var count = 0
            var week = today.startOfWeek
            let target = max(habit.timesPerWeek, 1)
            func done(_ w: Date) -> Int { days.filter { $0 >= w && $0 < w.adding(days: 7) }.count }
            if done(week) < target { week = week.adding(days: -7) }
            while done(week) >= target, count < 520 {
                count += 1
                week = week.adding(days: -7)
            }
            return count
        }
        var count = 0
        var day = today.startOfDay
        if !days.contains(day) { day = day.adding(days: -1) }
        let limit = habit.createdAt.startOfDay
        while day >= limit, count < 3650 {
            if isDue(habit, on: day) {
                guard days.contains(day) else { break }
                count += 1
            }
            day = day.adding(days: -1)
        }
        return count
    }

    /// Доля выполненных дней от запланированных за период (0…1).
    static func rate(_ habit: Habit, from: Date, to: Date) -> Double {
        let days = Set(habit.logList.map { $0.day.startOfDay })
        var due = 0, done = 0
        var day = max(from.startOfDay, habit.createdAt.startOfDay)
        let last = min(to.startOfDay, Date().startOfDay)
        guard day <= last else { return 0 }
        if habit.frequency == .perWeek {
            let total = (Calendar.current.dateComponents([.day], from: day, to: last).day ?? 0) + 1
            let target = Double(total) / 7 * Double(max(habit.timesPerWeek, 1))
            let count = days.filter { $0 >= day && $0 <= last }.count
            return target > 0 ? min(Double(count) / target, 1) : 0
        }
        while day <= last {
            if isDue(habit, on: day) {
                due += 1
                if days.contains(day) { done += 1 }
            }
            day = day.adding(days: 1)
        }
        return due > 0 ? Double(done) / Double(due) : 0
    }
}
