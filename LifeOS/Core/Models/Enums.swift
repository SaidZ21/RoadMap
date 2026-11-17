import Foundation

enum EntityKind: String, CaseIterable, Codable, Sendable {
    case area, goal, stage, task, event, habit, book, note, highlight

    var title: String {
        switch self {
        case .area: "Направление"
        case .goal: "Цель"
        case .stage: "Этап"
        case .task: "Задача"
        case .event: "Событие"
        case .habit: "Привычка"
        case .book: "Книга"
        case .note: "Заметка"
        case .highlight: "Цитата"
        }
    }

    var pluralTitle: String {
        switch self {
        case .area: "Направления"
        case .goal: "Цели"
        case .stage: "Этапы"
        case .task: "Задачи"
        case .event: "События"
        case .habit: "Привычки"
        case .book: "Книги"
        case .note: "Заметки"
        case .highlight: "Цитаты"
        }
    }

    var symbol: String {
        switch self {
        case .area: "square.stack.3d.up"
        case .goal: "target"
        case .stage: "flag"
        case .task: "checkmark.circle"
        case .event: "calendar"
        case .habit: "repeat"
        case .book: "book.closed"
        case .note: "note.text"
        case .highlight: "quote.opening"
        }
    }

    /// Виды, которые можно выбрать в диалоге «Связать с…».
    static let linkable: [EntityKind] = [.goal, .stage, .task, .book, .note, .event, .habit, .area]
}

enum ItemStatus: String, CaseIterable, Sendable {
    case active, paused, done
    var title: String {
        switch self {
        case .active: "Активно"
        case .paused: "На паузе"
        case .done: "Завершено"
        }
    }
    var symbol: String {
        switch self {
        case .active: "play.circle"
        case .paused: "pause.circle"
        case .done: "checkmark.seal"
        }
    }
}

enum Priority: Int, CaseIterable, Sendable {
    case none = 0, low, medium, high
    var title: String {
        switch self {
        case .none: "Нет"
        case .low: "Низкий"
        case .medium: "Средний"
        case .high: "Высокий"
        }
    }
    var marks: String { String(repeating: "!", count: rawValue) }
}

enum NoteKind: String, CaseIterable, Sendable {
    case note, thought, idea, material
    var title: String {
        switch self {
        case .note: "Заметка"
        case .thought: "Мысль"
        case .idea: "Идея"
        case .material: "Материал"
        }
    }
    var symbol: String {
        switch self {
        case .note: "note.text"
        case .thought: "bubble.left"
        case .idea: "lightbulb"
        case .material: "link"
        }
    }
}

enum BookFormat: String, Sendable {
    case pdf, epub, fb2, txt, rtf, docx, html
    var title: String { rawValue.uppercased() }
}

enum BookStatus: String, CaseIterable, Sendable {
    case new, reading, finished, paused
    var title: String {
        switch self {
        case .new: "Не начата"
        case .reading: "Читаю"
        case .finished: "Прочитана"
        case .paused: "Отложена"
        }
    }
}

enum HabitFrequency: String, CaseIterable, Sendable {
    case daily, weekdays, perWeek
    var title: String {
        switch self {
        case .daily: "Каждый день"
        case .weekdays: "По дням недели"
        case .perWeek: "Несколько раз в неделю"
        }
    }
}

enum Recurrence: String, CaseIterable, Sendable {
    case none, daily, weekly, monthly, yearly
    var title: String {
        switch self {
        case .none: "Не повторять"
        case .daily: "Каждый день"
        case .weekly: "Каждую неделю"
        case .monthly: "Каждый месяц"
        case .yearly: "Каждый год"
        }
    }
    var unit: String {
        switch self {
        case .none: ""
        case .daily: "дн."
        case .weekly: "нед."
        case .monthly: "мес."
        case .yearly: "г."
        }
    }
}
