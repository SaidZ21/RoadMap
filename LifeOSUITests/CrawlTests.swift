import XCTest

/// Обход приложения: нажимает каждую кнопку, до которой может добраться, и пишет в лог, что изменилось.
/// Падение приложения — ошибка теста. «БЕЗ ИЗМЕНЕНИЙ» — повод посмотреть на кнопку глазами: озвучка, например, тоже не меняет экран.
@MainActor
final class CrawlTests: XCTestCase {
    private enum Step: CustomStringConvertible {
        case tap(String, Int)
        case scroll
        var description: String {
            switch self {
            case .tap(let label, let index): index == 0 ? "«\(label)»" : "«\(label)»[\(index)]"
            case .scroll: "↓"
            }
        }
    }

    private let maxDepth = 6
    private var tried: Set<String> = []
    private var seen: Set<String> = []
    private var crashes: [String] = []
    private var app: XCUIApplication!
    private var section = "", tab = 0, arguments: [String] = []
    private var deadline = Date.distantFuture
    private var taps = 0, restarts = 0
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    func testToday() { crawl("Сегодня", tab: 0) }
    func testLibrary() { crawl("Библиотека", tab: 1) }
    func testWords() { crawl("Слова", tab: 2) }
    func testWordsEnglish() { crawl("Английский", tab: 2, ["-studyLanguage", "en"]) }
    func testText() { crawl("Текст", tab: 2, ["-wordsScreen", "text"]) }
    func testFavorites() { crawl("Избранное", tab: 3) }
    func testMore() { crawl("Ещё", tab: 4) }
    func testEPUB() { crawl("Читалка EPUB", tab: 1, ["-startBook", "epub"]) }
    func testPDF() { crawl("Читалка PDF", tab: 1, ["-startBook", "pdf"]) }

    /// Минут на один раздел; задаётся в CI, чтобы обход всегда укладывался в задание.
    private var budget: TimeInterval { (Double(ProcessInfo.processInfo.environment["CRAWL_MINUTES"] ?? "") ?? 4) * 60 }

    private func crawl(_ name: String, tab: Int, _ arguments: [String] = []) {
        continueAfterFailure = true
        (section, self.tab, self.arguments) = (name, tab, arguments)
        deadline = Date().addingTimeInterval(budget)
        _ = open([])
        explore([])
        print("CRAWL \(section) ИТОГ нажатий \(taps), экранов \(seen.count), перезапусков \(restarts), падений \(crashes.count)\(Date() < deadline ? "" : ", время вышло")")
        XCTAssertEqual(crashes, [], "приложение упало")
    }

    /// Чистый запуск и повтор пути до экрана.
    private func open(_ path: [Step]) -> Bool {
        restarts += 1
        app = AppDriver.launch(tab: tab, arguments)
        sleep(arguments.contains("-startBook") ? 5 : 3)
        return path.allSatisfy { perform($0) }
    }

    /// Нажимает всё на текущем экране, заходит в каждый новый экран и возвращается.
    private func explore(_ path: [Step]) {
        var screen = AppDriver.elements(app)
        let title = screenTitle(screen)
        guard seen.insert(shape(screen)).inserted else { return }
        print("CRAWL \(section) === \(path) [\(title)] \(screen.filter { isButton($0) }.count) кнопок")
        reportUnlabeled(screen, title)

        while Date() < deadline, let (label, index) = candidates(screen).first(where: { !tried.contains(title + "|" + $0.0) }) {
            tried.insert(title + "|" + label)
            let before = signature(screen)
            let step = Step.tap(label, index)
            guard perform(step) else { continue }
            taps += 1
            let system = dismissSystemAlert()
            let here = path + [step]
            if app.state != .runningForeground {
                let crashed = app.state == .notRunning
                if crashed { crashes.append("\(here)") }
                print("CRAWL \(section) \(crashed ? "ПАДЕНИЕ" : "ушли из приложения") \(here)")
                guard open(path) else { return }
                screen = AppDriver.elements(app)
                continue
            }
            let after = AppDriver.elements(app)
            let changed = signature(after) != before
            print("CRAWL \(section) \(changed ? "ок" : "БЕЗ ИЗМЕНЕНИЙ") \(here)\(system) → [\(screenTitle(after))] \(summary(after, since: screen))")
            if isSamePlace(after, screen) {
                screen = after
                continue
            }
            // Файлы и отправка — экраны самой iOS: проверяется только то, что они открылись.
            let isSystem = after.contains { $0.label.hasPrefix("DOC.") || $0.label == "FullDocumentManagerViewControllerNavigationBar" || $0.label == "ActivityListView" }
            if here.count < maxDepth, !isSystem { explore(here) }
            guard Date() < deadline else { return }
            if !goBack(to: screen) {
                guard open(path) else { return print("CRAWL \(section) не повторился путь \(path)") }
            }
            screen = AppDriver.elements(app)
        }
        // Остальные кнопки ниже края экрана: тот же экран, но прокрученный.
        guard Date() < deadline, here(path) < 5 else { return }
        let before = signature(AppDriver.elements(app))
        _ = perform(.scroll)
        if signature(AppDriver.elements(app)) != before { explore(path + [.scroll]) }
    }

    private func here(_ path: [Step]) -> Int {
        path.reversed().prefix { if case .scroll = $0 { true } else { false } }.count
    }

    /// Тот же экран: название и хотя бы половина кнопок на месте (переключился фильтр, изменилось значение).
    private func isSamePlace(_ a: [AppDriver.Element], _ b: [AppDriver.Element]) -> Bool {
        let x = Set(a.filter { isButton($0) }.map(\.label)), y = Set(b.filter { isButton($0) }.map(\.label))
        return screenTitle(a) == screenTitle(b) && (y.isEmpty || x.intersection(y).count * 2 >= y.count)
    }

    /// Как вернулся бы человек: «Отмена», «Закрыть», стрелка назад, смахнуть лист, нажать мимо меню.
    private func goBack(to screen: [AppDriver.Element]) -> Bool {
        for _ in 0..<4 {
            let now = AppDriver.elements(app)
            if isSamePlace(now, screen) { return true }
            let buttons = now.filter { isButton($0) && $0.enabled }
            if let close = buttons.first(where: { b in ["Отмена", "Отменить", "Закрыть", "Закрыть книгу", "Закрыть тренировку", "OK"].contains(b.label) }) {
                AppDriver.tap(app, CGPoint(x: close.frame.midX, y: close.frame.midY))
            } else if let arrow = buttons.first(where: { $0.frame.minX < 30 && $0.frame.midY > 45 && $0.frame.midY < 110 && $0.frame.width < 200 }) {
                AppDriver.tap(app, CGPoint(x: arrow.frame.midX, y: arrow.frame.midY))
            } else if let done = buttons.first(where: { $0.label == "Готово" }) {
                AppDriver.tap(app, CGPoint(x: done.frame.midX, y: done.frame.midY))
            } else {
                AppDriver.tap(app, CGPoint(x: 196, y: 52))
            }
            usleep(900_000)
            guard app.state == .runningForeground else { return false }
        }
        return isSamePlace(AppDriver.elements(app), screen)
    }

    // MARK: Действия

    private func perform(_ step: Step) -> Bool {
        switch step {
        case .scroll:
            app.swipeUp()
        case .tap(let label, let index):
            let same = AppDriver.elements(app).filter { isButton($0) && $0.label == label }
            guard same.indices.contains(index) else { return false }
            AppDriver.tap(app, CGPoint(x: same[index].frame.midX, y: same[index].frame.midY))
        }
        usleep(700_000)
        return true
    }

    private func dismissSystemAlert() -> String {
        let alert = springboard.alerts.firstMatch
        guard alert.exists else { return "" }
        let label = alert.label
        alert.buttons.element(boundBy: alert.buttons.count - 1).tap()
        return " (системный запрос: \(label))"
    }

    // MARK: Разбор экрана

    private func isButton(_ e: AppDriver.Element) -> Bool {
        [.button, .switch, .toggle, .link, .menuItem, .popUpButton, .slider].contains(e.type)
    }

    /// Кнопки выхода нажимает `goBack`; клавиатуру и системные ссылки обходить незачем.
    private func isExit(_ e: AppDriver.Element) -> Bool {
        if e.frame.minX < 30, e.frame.midY > 45, e.frame.midY < 110, e.frame.width < 200 { return true }
        return ["Отмена", "Отменить", "Закрыть", "Закрыть книгу", "Закрыть тренировку", "Готово", "OK",
                "Диктовать", "Следующая клавиатура", "закрыть", "закрыть всплывающее меню"].contains(e.label) || e.label.hasPrefix("www.")
    }

    /// Одинаковые строки списка проверяются на двух примерах: сотня книг не даёт ста разных кнопок.
    private func candidates(_ screen: [AppDriver.Element]) -> [(String, Int)] {
        var counts: [String: Int] = [:], rows: [String: Int] = [:]
        var result: [(String, Int)] = []
        for e in screen where isButton(e) {
            let index = counts[e.label, default: 0]
            counts[e.label] = index + 1
            guard e.enabled, index == 0, !e.label.isEmpty, !isExit(e) else { continue }
            let kind = "\(Int(e.frame.minX))×\(Int(e.frame.width))×\(Int(e.frame.height / 12))"
            rows[kind, default: 0] += 1
            if rows[kind, default: 0] <= 3 || e.frame.width < 200 { result.append((e.label, index)) }
        }
        return result
    }

    private func reportUnlabeled(_ screen: [AppDriver.Element], _ title: String) {
        for e in screen where isButton(e) && e.label.isEmpty && e.frame.minY > 110 {
            print("CRAWL \(section) БЕЗ ПОДПИСИ [\(title)] \(e.frame)")
        }
    }

    private func screenTitle(_ screen: [AppDriver.Element]) -> String {
        let bars = screen.filter { $0.type == .navigationBar || $0.type == .alert || $0.type == .sheet }.map(\.label)
        return bars.isEmpty ? screen.first { $0.type == .staticText }.map(\.label) ?? "?" : bars.joined(separator: "/")
    }

    private func signature(_ screen: [AppDriver.Element]) -> String {
        screen.map { "\($0.type.rawValue)\($0.label)\($0.value)\($0.selected)\(Int($0.frame.minX)),\(Int($0.frame.minY))" }.joined(separator: "|")
    }

    /// Вид экрана без координат: по нему узнаётся уже виденный экран.
    private func shape(_ screen: [AppDriver.Element]) -> String {
        screenTitle(screen) + screen.filter { isButton($0) }.map(\.label).joined(separator: "|")
    }

    private func summary(_ after: [AppDriver.Element], since before: [AppDriver.Element]) -> String {
        let old = Set(before.map(\.label))
        var seen: Set<String> = []
        let new = after.map { $0.value.isEmpty || $0.type == .staticText ? $0.label : "\($0.label)=\($0.value)" }
            .filter { !$0.isEmpty && !old.contains($0) && seen.insert($0).inserted }
        return String(new.prefix(14).map { String($0.prefix(50)) }.joined(separator: " · ").prefix(420))
    }
}
