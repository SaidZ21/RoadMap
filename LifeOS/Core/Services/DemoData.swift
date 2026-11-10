#if DEBUG
import Foundation
import SwiftData
import UIKit

/// Демонстрационное наполнение для скриншотов и просмотра в симуляторе.
/// Есть только в отладочной сборке и запускается только явно (аргумент `-seedDemo YES`
/// или кнопка в настройках отладочной сборки). Обычная установка остаётся пустой.
@MainActor
enum DemoData {
    static func seedIfEmpty(_ c: ModelContext) async {
        let hasData = !DataService.all(Area.self, c).isEmpty || !DataService.all(Habit.self, c).isEmpty
            || !DataService.all(Note.self, c).isEmpty || !DataService.all(Book.self, c).isEmpty
        guard !hasData else { return }

        let cal = Calendar.current
        let today = Date().startOfDay
        func at(_ day: Date, _ hour: Int, _ minute: Int = 0) -> Date {
            cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }

        // Направления
        let health = Area(name: "Здоровье", colorKey: "green", symbol: "figure.run", order: 0)
        let mind = Area(name: "Знания", colorKey: "indigo", symbol: "book", order: 1)
        let career = Area(name: "Карьера", colorKey: "orange", symbol: "briefcase", order: 2)
        [health, mind, career].forEach(c.insert)

        // Цель: философия
        let philosophy = Goal(title: "Прочитать 12 книг по философии", area: mind, order: 0)
        philosophy.detail = "Понять основные школы мысли и вести конспект каждой книги."
        philosophy.dueDate = today.adding(months: 7)
        philosophy.priority = .high
        c.insert(philosophy)
        let basics = Stage(title: "Основы", goal: philosophy, order: 0)
        basics.status = .done
        let antiquity = Stage(title: "Античная философия", goal: philosophy, order: 1)
        antiquity.dueDate = today.adding(days: 40)
        let modern = Stage(title: "Новое время", goal: philosophy, order: 2)
        [basics, antiquity, modern].forEach(c.insert)

        var tasks: [TaskItem] = []
        func task(_ title: String, _ goal: Goal?, _ stage: Stage?, done: Bool = false, doneDaysAgo: Int = 0) -> TaskItem {
            let item = TaskItem(title: title, goal: goal, stage: stage, order: tasks.count)
            if done {
                item.isDone = true
                item.completedAt = at(today.adding(days: -doneDaysAgo), 19)
            }
            c.insert(item)
            tasks.append(item)
            return item
        }
        _ = task("Выбрать вводную книгу", philosophy, basics, done: true, doneDaysAgo: 20)
        _ = task("Прочитать «Мир Софии»", philosophy, basics, done: true, doneDaysAgo: 12)
        _ = task("Апология Сократа", philosophy, antiquity, done: true, doneDaysAgo: 5)
        let republic = task("Конспект «Государства», книги 1–3", philosophy, antiquity)
        republic.scheduledAt = today
        _ = task("Аристотель, «Никомахова этика»", philosophy, antiquity)
        _ = task("Декарт, «Размышления о первой философии»", philosophy, modern)

        // Цель: китайский
        let chinese = Goal(title: "Китайский язык: уровень HSK 2", area: mind, order: 1)
        chinese.dueDate = today.adding(months: 5)
        c.insert(chinese)
        let hsk1 = Stage(title: "HSK 1: 150 слов", goal: chinese, order: 0)
        hsk1.status = .done
        let hsk2 = Stage(title: "HSK 2: 300 слов", goal: chinese, order: 1)
        [hsk1, hsk2].forEach(c.insert)
        _ = task("Тоны и пиньинь", chinese, hsk1, done: true, doneDaysAgo: 30)
        _ = task("Пробный тест HSK 1", chinese, hsk1, done: true, doneDaysAgo: 3)
        let lesson = task("Урок 5: время и даты", chinese, hsk2)
        lesson.scheduledAt = at(today, 10)
        lesson.hasTime = true
        lesson.durationMinutes = 45
        _ = task("Урок 6: покупки", chinese, hsk2)

        // Цель: бег
        let run = Goal(title: "Пробежать 10 км без остановки", area: health, order: 0)
        run.dueDate = today.adding(months: 3)
        c.insert(run)
        _ = task("Неделя 1–2: интервалы 1/1 мин", run, nil, done: true, doneDaysAgo: 9)
        _ = task("Неделя 3–4: бег 5 км", run, nil, done: true, doneDaysAgo: 1)
        _ = task("Неделя 5–6: бег 7 км", run, nil)

        // Цель: проект
        let project = Goal(title: "Запустить личный проект", area: career, order: 0)
        c.insert(project)
        _ = task("Сформулировать идею на одну страницу", project, nil, done: true, doneDaysAgo: 2)
        let plan = task("Составить план на месяц", project, nil)
        plan.scheduledAt = today
        plan.priority = .medium
        _ = task("Поговорить с тремя потенциальными пользователями", project, nil, done: true, doneDaysAgo: 0)

        let inbox = TaskItem(title: "Купить новые кроссовки", order: 0)
        inbox.scheduledAt = today.adding(days: 1)
        c.insert(inbox)

        // События
        let workout = Event(title: "Тренировка", start: at(today.adding(days: -21), 7, 30), end: at(today.adding(days: -21), 8, 30))
        workout.colorKey = "green"
        workout.recurrence = .weekly
        workout.weekdays = [2, 4, 6]
        workout.reminderMinutes = 15
        let reading = Event(title: "Чтение", start: at(today.adding(days: -14), 21), end: at(today.adding(days: -14), 21, 30))
        reading.colorKey = "indigo"
        reading.recurrence = .daily
        let focus = Event(title: "Работа над проектом", start: at(today, 14), end: at(today, 16))
        focus.colorKey = "orange"
        let mentor = Event(title: "Встреча с наставником", start: at(today.adding(days: 2), 18), end: at(today.adding(days: 2), 19))
        mentor.colorKey = "purple"
        [workout, reading, focus, mentor].forEach(c.insert)

        // Привычки с историей за 8 недель
        let habitSpecs: [(String, String, String, HabitFrequency)] = [
            ("Чтение 30 минут", "book", "indigo", .daily),
            ("Пробежка", "figure.run", "green", .perWeek),
            ("Утро без телефона", "sun.max", "orange", .daily),
            ("10 китайских слов", "character.book.closed", "red", .daily)
        ]
        for (index, spec) in habitSpecs.enumerated() {
            let habit = Habit(name: spec.0, order: index)
            habit.symbol = spec.1
            habit.colorKey = spec.2
            habit.frequency = spec.3
            habit.timesPerWeek = 3
            habit.createdAt = today.adding(days: -56)
            c.insert(habit)
            for offset in 1...56 {
                let day = today.adding(days: -offset)
                let skip = spec.3 == .perWeek ? (offset % 7 != 1 && offset % 7 != 3 && offset % 7 != 5)
                                              : ((offset * 7 + index * 3) % 9 == 0)
                if !skip { c.insert(HabitLog(day: day, habit: habit)) }
            }
            if index == 0 || index == 2 { c.insert(HabitLog(day: today, habit: habit)) }
        }

        // Заметки
        let summary = Note(kind: .note, title: "Конспект: Платон, «Государство»",
                           body: "## Главная мысль\nСправедливость — это порядок, при котором каждая часть занимается своим делом.\n\n## Ключевые идеи\n- Три части души: разум, дух, вожделение\n- Миф о пещере как образ познания\n- [x] Книга 1\n- [ ] Книги 2–3\n\n> Начало — самая важная часть работы.")
        summary.tags = ["философия", "конспект"]
        summary.isPinned = true
        let idea = Note(kind: .idea, title: "Идея: трекер чтения для друзей",
                        body: "Общий список книг и короткие заметки после каждой главы.")
        idea.isFavorite = true
        idea.tags = ["проект"]
        let thought = Note(kind: .thought, title: "",
                           body: "Регулярность важнее интенсивности: 30 минут каждый день дают больше, чем 5 часов раз в месяц.")
        thought.isFavorite = true
        [summary, idea, thought].forEach(c.insert)
        DataService.link(EntityRef(kind: .note, id: summary.uid), EntityRef(kind: .goal, id: philosophy.uid), c)
        DataService.link(EntityRef(kind: .note, id: idea.uid), EntityRef(kind: .goal, id: project.uid), c)

        // Книга: сгенерированный PDF проходит через обычный импорт
        if let url = makeDemoPDF(), let imported = try? await BookImporter.importBook(from: url) {
            let book = Book(uid: imported.uid, title: imported.title, author: imported.author, format: imported.format)
            book.fileName = imported.fileName
            book.coverName = imported.coverName
            book.pageCount = imported.pageCount
            book.pdfPage = 3
            book.updateProgress(4.0 / Double(max(imported.pageCount, 1)))
            book.lastOpenedAt = Date()
            c.insert(book)
            for offset in 0..<10 where offset % 3 != 2 {
                c.insert(ReadingSession(day: today.adding(days: -offset), seconds: 900 + offset * 240, book: book))
            }
            let quote = Highlight(text: "Привычка — это решение, которое однажды перестало требовать усилий.", colorKey: "yellow", book: book)
            quote.isFavorite = true
            quote.pageIndex = 1
            quote.chapter = "Глава 1"
            quote.comment = "Хорошая формулировка для обзора недели."
            let second = Highlight(text: "Маленький шаг, повторённый сто раз, меняет больше, чем один большой рывок.", colorKey: "green", book: book)
            second.isFavorite = true
            second.pageIndex = 2
            second.chapter = "Глава 2"
            [quote, second].forEach(c.insert)
            DataService.link(EntityRef(kind: .book, id: book.uid), EntityRef(kind: .goal, id: philosophy.uid), c)
        }

        try? c.save()
    }

    /// Небольшая книга, созданная на устройстве: текст написан для демо и не является чужим произведением.
    private static func makeDemoPDF() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("demo-book.pdf")
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Маленькие шаги", kCGPDFContextAuthor as String: "Демо-книга Life OS"]
        let bounds = CGRect(x: 0, y: 0, width: 420, height: 595)
        let chapters = [
            ("Глава 1. Привычки", "Привычка — это решение, которое однажды перестало требовать усилий. Каждый день мы повторяем сотни действий, не задумываясь о них. Именно поэтому изменения начинаются не с больших целей, а с того, что мы делаем снова и снова."),
            ("Глава 2. Маленькие шаги", "Маленький шаг, повторённый сто раз, меняет больше, чем один большой рывок. Десять страниц в день — это больше двадцати книг в год. Пять минут практики языка каждое утро складываются в десятки часов."),
            ("Глава 3. Обзор недели", "Раз в неделю полезно остановиться и посмотреть, что получилось. Не для оценки, а для того, чтобы увидеть направление. Что продвинулось? Что застряло? Что стоит убрать?"),
            ("Глава 4. Среда", "Проще изменить окружение, чем постоянно бороться с ним. Книга на столе читается чаще, чем книга на полке. Кроссовки у двери напоминают о пробежке."),
            ("Глава 5. Терпение", "Результаты почти всегда приходят позже, чем хочется. Важно не перестать делать то, что работает, в тот момент, когда эффект ещё не виден.")
        ]
        let data = UIGraphicsPDFRenderer(bounds: bounds, format: format).pdfData { context in
            context.beginPage()
            let title = NSAttributedString(string: "Маленькие\nшаги", attributes: [
                .font: UIFont.systemFont(ofSize: 44, weight: .heavy), .foregroundColor: UIColor.systemIndigo])
            title.draw(in: CGRect(x: 40, y: 160, width: 340, height: 140))
            NSAttributedString(string: "Демо-книга Life OS", attributes: [
                .font: UIFont.systemFont(ofSize: 16), .foregroundColor: UIColor.darkGray
            ]).draw(at: CGPoint(x: 40, y: 320))
            for chapter in chapters {
                context.beginPage()
                NSAttributedString(string: chapter.0, attributes: [.font: UIFont.systemFont(ofSize: 20, weight: .bold)])
                    .draw(in: CGRect(x: 40, y: 50, width: 340, height: 60))
                let body = Array(repeating: chapter.1, count: 4).joined(separator: "\n\n")
                NSAttributedString(string: body, attributes: [.font: UIFont.systemFont(ofSize: 13)])
                    .draw(in: CGRect(x: 40, y: 110, width: 340, height: 440))
            }
        }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
#endif
