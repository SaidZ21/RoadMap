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
            || !DataService.all(Note.self, c).isEmpty   // книги не учитываются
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
            book.lastOpenedAt = Date().addingTimeInterval(-86_400)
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

        // Вторая книга — EPUB: проходит тот же путь, что и настоящий файл (распаковка ZIP, разбор OPF, оглавление).
        if let url = makeDemoEPUB(), let imported = try? await BookImporter.importBook(from: url) {
            let book = Book(uid: imported.uid, title: imported.title, author: imported.author, format: imported.format)
            book.coverName = imported.coverName
            book.pageCount = imported.pageCount
            book.spineIndex = 0
            book.spineScroll = 0
            book.updateProgress(0.12)
            book.lastOpenedAt = Date()
            c.insert(book)
        }

        // Третья — FB2 в windows-1251, как многие книги из сетевых библиотек: импорт превращает её в главы
        // для той же читалки (страницы, оглавление, сноски).
        if let url = makeDemoFB2(), let imported = try? await BookImporter.importBook(from: url) {
            let book = Book(uid: imported.uid, title: imported.title, author: imported.author, format: imported.format)
            book.coverName = imported.coverName
            book.pageCount = imported.pageCount
            book.lastOpenedAt = Date().addingTimeInterval(-3_600)
            c.insert(book)
        }

        if let words = AppStores.words?.mainContext, DataService.all(WordCard.self, words).isEmpty {
            let demo: [(String, String, String, String)] = [
                ("你好", "nǐ hǎo", "привет", "Приветствия"), ("谢谢", "xièxie", "спасибо", "Приветствия"),
                ("再见", "zàijiàn", "до свидания", "Приветствия"), ("对不起", "duìbuqǐ", "извините", "Приветствия"),
                ("没关系", "méi guānxi", "ничего страшного", "Приветствия"),
                ("米饭", "mǐfàn", "варёный рис", "Еда"), ("茶", "chá", "чай", "Еда"), ("水", "shuǐ", "вода", "Еда"),
                ("书", "shū", "книга", "Учёба"), ("学习", "xuéxí", "учиться", "Учёба"), ("朋友", "péngyou", "друг", "Учёба"),
                ("今天", "jīntiān", "сегодня", "Учёба")
            ]
            for (index, item) in demo.enumerated() {
                let card = WordCard(hanzi: item.0, pinyin: item.1, translation: item.2, deck: item.3)
                card.box = [6, 3, 0, 1, 6, 0][index % 6]
                words.insert(card)
            }
            if WordFolderStore.shared.folders.isEmpty {
                WordFolderStore.shared.upsert(WordFolder(name: "HSK 1", colorKey: "red", symbol: "character.book.closed",
                                                         decks: ["Приветствия", "Еда"]))
                WordFolderStore.shared.upsert(WordFolder(name: "Для книг", colorKey: "brown", symbol: "book", decks: ["Учёба"]))
            }
            words.insert(StudyText(title: "我的朋友", body: "今天我和朋友一起学习。我们喜欢看书。谢谢你！"))
            try? words.save()
        }

        try? c.save()
    }

    // MARK: Демо-EPUB

    private static let epubChapters: [(String, [String])] = [
        ("Глава 1. Внимание", [
            "Внимание — самый ограниченный ресурс, который у нас есть. Время можно распланировать, деньги можно заработать, а внимание каждый день выдаётся заново и в одном и том же количестве.",
            "То, чему мы уделяем внимание, постепенно становится нашей жизнью. Не то, что мы считаем важным, а то, на что действительно смотрим час за часом.",
            "Поэтому первый шаг к переменам — не новая цель, а честный ответ на вопрос: куда уходит мой день? Достаточно недели наблюдений, чтобы увидеть картину, которая часто удивляет.",
            "Внимание нельзя растянуть, но его можно защитить. Закрытая дверь, выключенные уведомления и одна задача на столе делают больше, чем любая техника продуктивности.",
            "Хорошая новость в том, что внимание тренируется. Каждый раз, когда вы замечаете, что отвлеклись, и возвращаетесь, вы делаете одно повторение."
        ]),
        ("Глава 2. Чтение", [
            "Чтение — это разговор с человеком, который думал над одной темой годами и уместил свои выводы в несколько часов вашего времени.",
            "Но прочитанное забывается быстро. Через месяц от книги остаётся общее впечатление и две-три мысли, если не оставить следов.",
            "Самый простой след — выделить фразу, которая зацепила, и записать рядом одну строчку своими словами. Не пересказ, а реакцию: согласен, сомневаюсь, хочу попробовать.",
            "Собранные цитаты со временем превращаются в личную библиотеку идей. К ней возвращаешься чаще, чем к самим книгам.",
            "Читать медленно не стыдно. Двадцать минут каждый вечер — это больше двадцати книг в год."
        ]),
        ("Глава 3. Практика", [
            "Знание, которое не меняет поступков, остаётся развлечением. После каждой книги полезно задать себе один вопрос: что я теперь буду делать иначе?",
            "Ответ должен быть маленьким и конкретным. Не «стану внимательнее», а «буду убирать телефон из комнаты на время чтения».",
            "Раз в неделю стоит перечитать свои выделения. Половина покажется очевидной, и это хороший знак: значит, мысль уже стала вашей.",
            "Остальное можно превратить в задачи и привычки. Так чтение перестаёт быть отдельным занятием и становится частью того, как вы живёте."
        ])
    ]

    private static func makeDemoEPUB() -> URL? {
        func xhtml(_ title: String, _ body: String) -> Data {
            Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="ru">
            <head><meta charset="utf-8"/><title>\(title)</title></head>
            <body>\(body)</body>
            </html>
            """.utf8)
        }
        var zip = DemoZip()
        zip.add("mimetype", Data("application/epub+zip".utf8), compress: false)
        zip.add("META-INF/container.xml", Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
            <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
            </container>
            """.utf8))

        var manifest = ""
        var spine = ""
        var nav = ""
        for (index, chapter) in epubChapters.enumerated() {
            let name = "ch\(index + 1).xhtml"
            manifest += "<item id=\"c\(index + 1)\" href=\"\(name)\" media-type=\"application/xhtml+xml\"/>"
            spine += "<itemref idref=\"c\(index + 1)\"/>"
            nav += "<li><a href=\"\(name)\">\(chapter.0)</a></li>"
            let body = "<h1>\(chapter.0)</h1>" + chapter.1.map { "<p>\($0)</p>" }.joined()
            zip.add("OEBPS/" + name, xhtml(chapter.0, body))
        }
        zip.add("OEBPS/nav.xhtml", xhtml("Оглавление", "<nav epub:type=\"toc\"><h1>Оглавление</h1><ol>\(nav)</ol></nav>"))
        zip.add("OEBPS/content.opf", Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
            <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="id">lifeos-demo-epub</dc:identifier>
            <dc:title>Искусство внимания</dc:title>
            <dc:creator>Демо-книга Life OS</dc:creator>
            <dc:language>ru</dc:language>
            </metadata>
            <manifest>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/>
            \(manifest)
            </manifest>
            <spine>\(spine)</spine>
            </package>
            """.utf8))

        let size = CGSize(width: 600, height: 900)
        let cover = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(red: 0.71, green: 0.35, blue: 0.235, alpha: 1).cgColor,
                          UIColor(red: 0.36, green: 0.20, blue: 0.15, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            NSAttributedString(string: "Искусство\nвнимания", attributes: [
                .font: UIFont.systemFont(ofSize: 76, weight: .heavy), .foregroundColor: UIColor.white
            ]).draw(in: CGRect(x: 50, y: 300, width: 500, height: 260))
            NSAttributedString(string: "Демо-книга Life OS", attributes: [
                .font: UIFont.systemFont(ofSize: 28, weight: .medium), .foregroundColor: UIColor.white.withAlphaComponent(0.85)
            ]).draw(at: CGPoint(x: 50, y: 780))
        }
        if let png = cover.pngData() { zip.add("OEBPS/cover.png", png, compress: false) }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("demo-book.epub")
        do {
            try zip.finish().write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// FB2 для демо: текст написан для приложения и не является чужим произведением.
    private static func makeDemoFB2() -> URL? {
        let morning = [
            "Утро начинается не с будильника, а с решения, что следующие пятнадцать минут принадлежат книге. Чашка чая остывает рядом, телефон лежит экраном вниз, и первые строки читаются медленно, будто глаза заново учатся этому занятию.",
            "Привычка читать по утрам держится не на силе воли, а на месте и времени. Одно и то же кресло, один и тот же свет из окна, одна закладка между страницами — и через неделю рука сама тянется к книге раньше, чем к новостям.",
            "Важно не количество прочитанного, а ощущение продолжения. Даже две страницы оставляют в голове мысль, к которой можно вернуться днём, в очереди или по дороге на работу.",
            "Если утро сорвалось, ничего страшного: привычка переживает пропуск, но не переживает чувство вины. Достаточно вечером открыть книгу на той же странице и прочитать хотя бы абзац.",
            "Со временем утреннее чтение перестаёт быть задачей из списка. Оно становится тихим началом дня, в котором ещё никто ничего от тебя не требует."
        ]
        let evening = [
            "Вечернее чтение другое. Оно не готовит к делам, а помогает их отпустить. Страницы перелистываются медленнее, а мысли автора смешиваются с собственными воспоминаниями о прошедшем дне.",
            "Лучше всего вечером читается то, что не требует спешки: длинные романы, письма, дневники. Их можно оставить на середине фразы, зная, что завтра история подождёт ровно на том же месте.",
            "Полезно заканчивать чтение не в конце главы, а чуть раньше, на интересном месте. Тогда на следующий день открывать книгу легко: хочется узнать, что было дальше.",
            "Пусть рядом лежит карандаш. Подчёркнутая фраза — это разговор с книгой, а заметка на полях через год расскажет, каким ты был, когда её читал."
        ]
        func paragraphs(_ list: [String]) -> String { list.map { "<p>\($0)</p>" }.joined(separator: "\n") }
        let xml = """
        <?xml version="1.0" encoding="windows-1251"?>
        <FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink">
        <description><title-info><genre>nonfiction</genre>
        <author><first-name>Демо-книга</first-name><last-name>Life OS</last-name></author>
        <book-title>Тихий час</book-title>
        <annotation><p>Короткая книга о том, как найти в дне время для чтения и не потерять его.</p></annotation>
        <lang>ru</lang></title-info></description>
        <body><title><p>Тихий час</p></title>
        <epigraph><p>Читать — значит разговаривать без спешки.</p><text-author>Из записной книжки</text-author></epigraph>
        <section><title><p>Глава 1. Утро</p></title>
        \(paragraphs(morning))
        <p>Главное правило простое: книга должна быть ближе, чем телефон<a l:href="#n1" type="note">[1]</a>.</p>
        \(paragraphs(morning.reversed()))
        </section>
        <section><title><p>Глава 2. Вечер</p></title>
        \(paragraphs(evening))
        <poem><stanza><v>Закрой глаза — страница помнит,</v><v>где ты остановился вчера,</v><v>и свет от лампы снова полнит</v><v>пустую комнату с утра.</v></stanza></poem>
        \(paragraphs(evening.reversed()))
        </section></body>
        <body name="notes"><title><p>Примечания</p></title>
        <section id="n1"><title><p>1</p></title><p>Буквально: положите книгу туда, где утром оказывается телефон, а телефон — в другую комнату.</p></section>
        </body></FictionBook>
        """
        guard let data = xml.data(using: .windowsCP1251) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("demo-book.fb2")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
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
                .font: UIFont.systemFont(ofSize: 44, weight: .heavy), .foregroundColor: UIColor(red: 0.71, green: 0.35, blue: 0.235, alpha: 1)])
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

/// Минимальная запись ZIP (deflate) — нужна только чтобы собрать демо-EPUB и проверить на нём чтение архивов.
private struct DemoZip {
    private var body = Data()
    private var central = Data()
    private var count: UInt16 = 0

    mutating func add(_ name: String, _ data: Data, compress: Bool = true) {
        let deflated = compress ? (try? (data as NSData).compressed(using: .zlib)) as Data? : nil
        let payload = deflated ?? data
        let method: UInt16 = deflated == nil ? 0 : 8
        let crc = Self.crc32(data)
        let nameData = Data(name.utf8)
        let offset = UInt32(body.count)

        var header = Data()
        header.le(UInt16(20)); header.le(UInt16(0x0800)); header.le(method)
        header.le(UInt16(0)); header.le(UInt16(0x21))
        header.le(crc); header.le(UInt32(payload.count)); header.le(UInt32(data.count))
        header.le(UInt16(nameData.count)); header.le(UInt16(0))

        body.le(UInt32(0x0403_4b50))
        body.append(header)
        body.append(nameData)
        body.append(payload)

        central.le(UInt32(0x0201_4b50)); central.le(UInt16(20))
        central.append(header)
        central.le(UInt16(0)); central.le(UInt16(0)); central.le(UInt16(0)); central.le(UInt32(0))
        central.le(offset)
        central.append(nameData)
        count += 1
    }

    func finish() -> Data {
        var out = body
        out.append(central)
        out.le(UInt32(0x0605_4b50)); out.le(UInt16(0)); out.le(UInt16(0)); out.le(count); out.le(count)
        out.le(UInt32(central.count)); out.le(UInt32(body.count)); out.le(UInt16(0))
        return out
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1))) }
        }
        return ~crc
    }
}

private extension Data {
    mutating func le<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}
#endif
