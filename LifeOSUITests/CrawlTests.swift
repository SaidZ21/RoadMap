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

    private struct Place {
        var path: [Step]
        var depth: Int
    }

    private let maxDepth = 5
    private var tried: Set<String> = []
    private var seen: Set<String> = []
    private var crashes: [String] = []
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
        let deadline = Date().addingTimeInterval(budget)
        var queue = [Place(path: [], depth: 0)]
        var taps = 0

        func open(_ path: [Step]) -> XCUIApplication? {
            let app = AppDriver.launch(tab: tab, arguments)
            sleep(arguments.contains("-startBook") ? 5 : 3)
            for step in path {
                guard perform(step, app) else { return nil }
            }
            return app
        }

        while !queue.isEmpty, Date() < deadline {
            let place = queue.removeFirst()
            guard var app = open(place.path) else {
                print("CRAWL \(name) ? не повторился путь \(place.path)")
                continue
            }
            var screen = AppDriver.elements(app)
            let title = screenTitle(screen)
            print("CRAWL \(name) === \(place.path) [\(title)] \(screen.filter { isButton($0) }.count) кнопок")
            reportUnlabeled(screen, name, title)

            var pending = candidates(screen, title)
            while !pending.isEmpty, Date() < deadline {
                let (label, index) = pending.removeFirst()
                guard tried.insert(title + "|" + label).inserted else { continue }
                let before = signature(screen)
                let step = Step.tap(label, index)
                guard perform(step, app) else { continue }
                taps += 1
                let system = dismissSystemAlert()
                let path = place.path + [step]
                if app.state == .notRunning {
                    crashes.append("\(path)")
                    print("CRAWL \(name) ПАДЕНИЕ \(path)")
                } else if app.state != .runningForeground {
                    print("CRAWL \(name) ушли из приложения \(path)")
                } else {
                    let after = AppDriver.elements(app)
                    let changed = signature(after) != before
                    print("CRAWL \(name) \(changed ? "ок" : "БЕЗ ИЗМЕНЕНИЙ") \(path)\(system) → [\(screenTitle(after))] \(summary(after, since: screen))")
                    if !changed { continue }
                    if place.depth < maxDepth, seen.insert(shape(after)).inserted {
                        queue.append(Place(path: path, depth: place.depth + 1))
                    }
                }
                guard !pending.isEmpty, let again = open(place.path) else { break }
                app = again
                screen = AppDriver.elements(app)
            }
            // Часть кнопок ниже края экрана: следующий «экран» — тот же, но прокрученный.
            if place.depth < maxDepth, let again = open(place.path) {
                let before = signature(AppDriver.elements(again))
                _ = perform(.scroll, again)
                let after = AppDriver.elements(again)
                if signature(after) != before, seen.insert(shape(after)).inserted {
                    queue.insert(Place(path: place.path + [.scroll], depth: place.depth + 1), at: 0)
                }
            }
        }
        print("CRAWL \(name) ИТОГ нажатий \(taps), экранов \(seen.count + 1), не разобрано \(queue.count), падений \(crashes.count)")
        XCTAssertEqual(crashes, [], "приложение упало")
    }

    // MARK: Действия

    private func perform(_ step: Step, _ app: XCUIApplication) -> Bool {
        switch step {
        case .scroll:
            app.swipeUp()
        case .tap(let label, let index):
            let same = AppDriver.elements(app).filter { isButton($0) && $0.label == label }
            guard same.indices.contains(index) else { return false }
            AppDriver.tap(app, CGPoint(x: same[index].frame.midX, y: same[index].frame.midY))
        }
        usleep(900_000)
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

    /// Одинаковые строки списка проверяются на двух примерах: сотня книг не даёт ста разных кнопок.
    private func candidates(_ screen: [AppDriver.Element], _ title: String) -> [(String, Int)] {
        var counts: [String: Int] = [:], rows: [String: Int] = [:]
        var result: [(String, Int)] = []
        for e in screen where isButton(e) {
            let index = counts[e.label, default: 0]
            counts[e.label] = index + 1
            guard e.enabled, index == 0, !e.label.isEmpty else { continue }
            let kind = "\(Int(e.frame.minX))×\(Int(e.frame.width))×\(Int(e.frame.height / 12))"
            rows[kind, default: 0] += 1
            if rows[kind, default: 0] <= 3 || e.frame.width < 200 { result.append((e.label, index)) }
        }
        return result
    }

    private func reportUnlabeled(_ screen: [AppDriver.Element], _ name: String, _ title: String) {
        for e in screen where isButton(e) && e.label.isEmpty {
            print("CRAWL \(name) БЕЗ ПОДПИСИ [\(title)] \(e.frame)")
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
