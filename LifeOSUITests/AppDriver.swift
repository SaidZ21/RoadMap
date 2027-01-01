import XCTest

/// Запуск приложения с чистыми демо-данными и снимок экрана в виде списка элементов.
@MainActor
enum AppDriver {
    static func launch(tab: Int, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let common = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-startTab", "\(tab)"]
        let demo = ["-resetDemo", "YES", "-seedDemo", "YES"]
        // Экран из аргумента открывается сразу при запуске, поэтому данные к этому времени уже должны лежать в базе.
        let needsData = extra.contains("-wordsScreen") || extra.contains("-startBook")
        if needsData {
            app.launchArguments = common + demo
            app.launch()
            _ = app.tabBars.firstMatch.waitForExistence(timeout: 20)
            sleep(4)
            app.terminate()
        }
        app.launchArguments = common + (needsData ? [] : demo) + extra
        app.launch()
        return app
    }

    struct Element {
        let type: XCUIElement.ElementType
        let label: String
        let value: String
        let frame: CGRect
        let enabled: Bool
        let selected: Bool
    }

    /// Всё, что видно на экране. Содержимое веб-страниц, клавиатура и панель вкладок пропускаются:
    /// чужие сайты тест не нажимает, а вкладки обходит отдельными запусками.
    static func elements(_ app: XCUIApplication) -> [Element] {
        guard let root = try? app.snapshot() else { return [] }
        var screen = root.frame
        // Кнопки под панелью вкладок не нажать: палец попадёт во вкладку.
        func tabBar(_ node: XCUIElementSnapshot) -> CGRect? {
            node.elementType == .tabBar ? node.frame : node.children.lazy.compactMap(tabBar).first
        }
        if let bar = tabBar(root), bar.minY > 0 { screen.size.height = bar.minY }
        var result: [Element] = []
        func walk(_ node: XCUIElementSnapshot) {
            if [.webView, .keyboard, .tabBar, .statusBar].contains(node.elementType) { return }
            let label = node.label.isEmpty ? node.identifier : node.label
            if !node.frame.isEmpty, !label.contains("полоса прокрутки"), screen.contains(CGPoint(x: node.frame.midX, y: node.frame.midY)) {
                result.append(Element(type: node.elementType, label: label, value: node.value.map { "\($0)" } ?? "",
                                      frame: node.frame, enabled: node.isEnabled, selected: node.isSelected))
            }
            node.children.forEach(walk)
        }
        walk(root)
        return result
    }

    static func tap(_ app: XCUIApplication, _ point: CGPoint) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
    }
}
