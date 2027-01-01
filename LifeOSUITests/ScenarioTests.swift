import XCTest

/// Сценарии «как пользователь»: каждый начинается с чистых демо-данных и проверяет результат, а не только отсутствие падений.
@MainActor
final class ScenarioTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    // MARK: Помощники

    private func start(tab: Int, _ extra: [String] = []) {
        app = AppDriver.launch(tab: tab, extra)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20), "приложение не открылось")
        sleep(3)
    }

    /// Тот же телефон после полного закрытия приложения: данные должны остаться.
    private func reopen(tab: Int) {
        sleep(4)
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-startTab", "\(tab)"]
        app.launch()
        sleep(2)
    }

    private func element(_ label: String, in query: XCUIElementQuery) -> XCUIElement {
        query.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, label)).firstMatch
    }

    /// Нажимает кнопку, при необходимости прокручивая до неё экран. Нажатие — в точку экрана, как пальцем:
    /// обычный `tap()` сначала просит систему прокрутить к кнопке и на кнопках верхней панели сбоит.
    private func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        _ = element(label, in: app.buttons).waitForExistence(timeout: 6)
        for attempt in 0..<7 {
            if let button = visibleButton(label) {
                AppDriver.tap(app, CGPoint(x: button.frame.midX, y: button.frame.midY))
                usleep(700_000)
                return
            }
            if attempt < 6 { app.swipeUp(velocity: .slow) }
        }
        print("STEP нет кнопки «\(label)»; видно: \(app.buttons.allElementsBoundByIndex.prefix(40).map(\.label))")
        XCTFail("нет кнопки «\(label)»", file: file, line: line)
    }

    /// Точное название важнее начала; кнопка на верхнем экране важнее такой же под ним.
    private func visibleButton(_ label: String) -> XCUIElement? {
        for format in ["label == %@", "label BEGINSWITH %@"] {
            let found = app.buttons.matching(NSPredicate(format: format, label)).allElementsBoundByIndex
            if let hit = found.last(where: \.isHittable) { return hit }
            let screen = app.frame
            if let shown = found.last(where: { !$0.frame.isEmpty && $0.frame.midY < 110 && screen.contains($0.frame) }) { return shown }
        }
        return nil
    }

    /// Кнопка подтверждения поверх экрана: в диалоге она последняя с таким именем.
    private func confirm(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = app.buttons.matching(NSPredicate(format: "label == %@", label))
        XCTAssertTrue(found.firstMatch.waitForExistence(timeout: 5), "нет подтверждения «\(label)»", file: file, line: line)
        let all = found.allElementsBoundByIndex
        (all.last { $0.isHittable } ?? found.firstMatch).tap()
        sleep(1)
    }

    private func type(_ text: String, into placeholder: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "placeholderValue BEGINSWITH %@ OR label BEGINSWITH %@ OR value BEGINSWITH %@", placeholder, placeholder, placeholder)
        let found = [app.textFields, app.textViews, app.searchFields].map { $0.matching(predicate).firstMatch }
        guard let field = found.first(where: { $0.waitForExistence(timeout: 3) }) else {
            print("STEP нет поля «\(placeholder)»; видно: \(app.textFields.allElementsBoundByIndex.map { "\($0.placeholderValue ?? "")=\($0.value ?? "")" })")
            return XCTFail("нет поля «\(placeholder)»", file: file, line: line)
        }
        field.tap()
        field.typeText(text)
    }

    private func expect(_ text: String, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", text, text)).firstMatch
        if !found.waitForExistence(timeout: 8) {
            print("STEP нет «\(text)»; видно: \(AppDriver.elements(app).map(\.label).filter { !$0.isEmpty }.prefix(60))")
            XCTFail("на экране нет «\(text)» \(message)", file: file, line: line)
        }
    }

    private func expectNo(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        sleep(1)
        XCTAssertFalse(AppDriver.elements(app).contains { $0.label.localizedCaseInsensitiveContains(text) }, "«\(text)» всё ещё на экране", file: file, line: line)
    }

    private func back() { app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1) }

    private let pairs = ["米饭": ("варёный рис", "mifan"), "茶": ("чай", "cha"), "水": ("вода", "shui")]

    private func prompt() -> (word: String, translation: String, reading: String)? {
        let labels = AppDriver.elements(app).filter { $0.type == .staticText }.map(\.label)
        for (word, (translation, reading)) in pairs where labels.contains(word) || labels.contains(translation) {
            if labels.contains(word) { return (word, translation, reading) }
        }
        for (word, (translation, reading)) in pairs where labels.contains(translation) { return (word, translation, reading) }
        return nil
    }

    // MARK: Слова

    func testAddFindAndDeleteChineseWord() {
        start(tab: 2)
        tap("Добавить")
        tap("Одно слово")
        type("猫", into: "汉字")
        tap("Подставить по иероглифам")
        expect("māo", "пиньинь не подставился")
        type("кошка", into: "Перевод")
        tap("Готово")
        type("mao", into: "Мои слова")
        expect("кошка", "слово не нашлось по пиньиню без тонов")
        reopen(tab: 2)
        type("кошка", into: "Мои слова")
        expect("猫", "слово пропало после перезапуска")
        tap("猫")
        tap("Удалить слово")
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground)
        expect("Мои слова · 0")
    }

    func testGermanWordStaysInGermanSection() {
        start(tab: 2)
        tap("Немецкий")
        tap("Добавить")
        tap("Одно слово")
        type("Haus", into: "Слово")
        type("дом", into: "Перевод")
        tap("Готово")
        tap("Все слова")
        expect("Haus", "немецкое слово ушло в другой раздел")
        back()
        tap("Английский")
        tap("Все слова")
        expect("library")
        expectNo("Haus")
    }

    func testImportList() {
        start(tab: 2)
        tap("Добавить")
        tap("Добавить списком")
        tap("Пример")
        expect("Добавить 1", "повторы не отсеяны")
        for _ in 0..<2 { app.swipeUp() }
        expect("уже есть", "повторы не отмечены")
        tap("Добавить 1")
        type("лапша", into: "Мои слова")
        expect("miàn", "пиньинь не подставился при импорте")
    }

    func testFolderLifecycle() {
        start(tab: 2)
        tap("Добавить")
        tap("Новая папка")
        type("Путешествия", into: "Название, например")
        tap("Готово")
        expect("В папке пока нет")
        tap("Слово")
        type("飞机", into: "汉字")
        type("самолёт", into: "Перевод")
        tap("Готово")
        expect("самолёт", "слово не попало в папку")
        tap("Действия с папкой")
        tap("Изменить папку")
        type(" 2", into: "Название, например")
        tap("Готово")
        expect("Путешествия 2", "папка не переименовалась")
        tap("Действия с папкой")
        tap("Удалить папку")
        confirm("Удалить папку")
        expect("Тренировка", "после удаления папки экран не закрылся")
        type("самолёт", into: "Мои слова")
        expect("飞机", "слово пропало вместе с папкой")
    }

    func testNewFolderTile() {
        start(tab: 2)
        tap("Папка")
        expect("От языка зависят", "плитка «Папка» не открыла редактор")
    }

    func testRenameAndMergeDeck() {
        start(tab: 2, ["-wordsScreen", "deck"])
        tap("Действия с набором")
        tap("Переименовать")
        let field = app.alerts.textFields.firstMatch
        field.tap()
        field.typeText(" и напитки")
        app.alerts.buttons["Сохранить"].tap()
        expect("Еда и напитки")
        expect("варёный рис", "слова потерялись при переименовании")
        tap("Действия с набором")
        tap("Переименовать")
        app.alerts.textFields.firstMatch.tap()
        app.alerts.textFields.firstMatch.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "Приветствия")
        app.alerts.buttons["Сохранить"].tap()
        confirm("Объединить")
        expect("Слова · 8", "наборы не объединились")
        tap("Действия с набором")
        tap("Удалить набор")
        confirm("Удалить")
        expect("HSK 1, 0 наб. · 0 сл.", "набор не удалился или остался открыт")
    }

    func testSwipeCards() {
        start(tab: 2, ["-wordsScreen", "deck"])
        tap("Карточки")
        for _ in 0..<2 { tap("Знаю") }
        tap("Отменить")
        expect("2 / 3", "отмена не вернула карточку")
        tap("Знаю")
        tap("Ещё учу")
        tap("Повторить «Учу» (1)")
        tap("Знаю")
        tap("Готово")
        expect("Заучивание")
    }

    func testLearnToTheEnd() {
        start(tab: 2, ["-wordsScreen", "learn"])
        for _ in 0..<20 {
            if app.staticTexts["Все слова выучены!"].exists { break }
            if app.buttons["Следующий раунд"].exists { tap("Следующий раунд"); continue }
            guard let card = prompt() else { XCTFail("непонятный вопрос"); return }
            if app.buttons["Ответить"].exists {
                type(card.reading, into: "Пиньинь")
                tap("Ответить")
            } else {
                app.buttons[card.translation].firstMatch.tap()
            }
            sleep(2)
        }
        expect("Все слова выучены!")
        expect("3 слова", "неверное число слов")
        tap("Готово")
    }

    func testQuiz() {
        start(tab: 2, ["-wordsScreen", "test"])
        tap("Верно")
        tap("Проверить ответы")
        sleep(1)
        app.swipeDown()
        expect("%", "нет оценки")
        tap("Новый тест")
        expect("В наборе 3 слова.")
        tap("Начать тест")
        expect("Отвечено 0")
    }

    func testMatchGame() {
        start(tab: 2, ["-wordsScreen", "match"])
        for (word, (translation, _)) in pairs {
            app.buttons[word].firstMatch.tap()
            app.buttons[translation].firstMatch.tap()
            usleep(500_000)
        }
        expect("Новый рекорд!")
        tap("Готово")
    }

    func testTrainingModes() {
        start(tab: 2, ["-wordsScreen", "deck"])
        tap("Пиньинь")
        for _ in 0..<3 {
            guard let card = prompt() else { XCTFail("непонятный вопрос"); return }
            type(card.reading, into: "Пиньинь")
            tap("Проверить")
            tap("Дальше")
        }
        expect("Верно 3 из 3")
        tap("Готово")
        // В наборе три перевода: выбор из четырёх невозможен, вместо него — карточки.
        tap("Выбор")
        for _ in 0..<3 { tap("Показать ответ"); tap("Помню") }
        expect("Верно 3 из 3")
    }

    func testEnglishSpelling() {
        start(tab: 2, ["-studyLanguage", "en"])
        tap("Написание")
        let answers = ["книга": "book", "брать взаймы": "to borrow", "библиотека": "library"]
        for _ in 0..<3 {
            let labels = AppDriver.elements(app).map(\.label)
            guard let answer = answers.first(where: { labels.contains($0.key) })?.value else { XCTFail("непонятный вопрос"); return }
            XCTAssertFalse(labels.contains(answer), "ответ виден до проверки")
            type(answer, into: "Слово")
            tap("Проверить")
            tap("Дальше")
        }
        expect("Верно 3 из 3")
    }

    func testMoveAndDeleteSelectedWords() {
        start(tab: 2)
        tap("Все слова")
        tap("Выбрать")
        tap("朋友")
        expect("Выбрано: 1")
        tap("Удалить выбранные")
        confirm("Удалить")
        expect("Слова · 11")
        tap("Выбрать")
        tap("Выбрать все")
        expect("Выбрано: 11")
        tap("Снять все")
        expect("Отметьте слова")
    }

    // MARK: Тексты

    func testTextWithPinyin() {
        start(tab: 2)
        tap("Тексты")
        tap("Добавить текст")
        type("Проба", into: "Название")
        app.textViews.firstMatch.tap()
        app.textViews.firstMatch.typeText("我喝茶。")
        tap("Готово")
        expect("hē", "над текстом нет пиньиня")
        tap("喝")
        expect("В слова")
        type("пить", into: "Перевод")
        tap("Сохранить")
        back()
        expect("Проба", "текст не сохранился")
        reopen(tab: 2)
        tap("Тексты")
        expect("Проба", "текст пропал после перезапуска")
    }

    // MARK: Книги

    func testReadBookBookmarkAndClose() {
        start(tab: 1, ["-startBook", "epub"])
        sleep(4)
        tap("Добавить закладку")
        XCTAssertTrue(app.buttons["Убрать закладку"].waitForExistence(timeout: 4), "закладка не поставилась")
        tap("Следующая глава")
        sleep(2)
        tap("Оглавление, закладки и выделения")
        tap("Закладки")
        XCTAssertFalse(app.staticTexts["Закладок пока нет"].exists)
        tap("Оглавление")
        tap("Глава 3. Практика")
        sleep(2)
        expect("Глава 3. Практика")
        tap("Закрыть книгу")
        expect("Мои цитаты")
    }

    func testEditAndDeleteBook() {
        start(tab: 1)
        app.swipeUp()
        tap("Обложка: Маленькие шаги")
        expect("Выделения и цитаты")
        for _ in 0..<5 { app.swipeUp() }
        tap("Удалить книгу")
        confirm("Удалить")
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground)
        expectNo("Маленькие шаги")
    }

    func testDeleteBookFromContextMenuAsks() {
        start(tab: 1)
        app.swipeUp()
        element("Обложка: Маленькие шаги", in: app.buttons).press(forDuration: 1.3)
        tap("Удалить")
        expect("вместе с цитатами", "книга удаляется без вопроса")
        confirm("Удалить")
        expectNo("Обложка: Маленькие шаги")
    }

    // MARK: Избранное, заметки, планы

    func testQuoteOpensInBook() {
        start(tab: 3)
        tap("Цитаты")
        element("Привычка — это", in: app.buttons).tap()
        tap("Копировать")
        expect("Скопировано")
        tap("Открыть в книге")
        XCTAssertTrue(app.buttons["Закрыть книгу"].waitForExistence(timeout: 10), "книга не открылась")
        tap("Закрыть книгу")
        expect("Избранное")
    }

    func testNoteLifecycle() {
        start(tab: 4, ["-startScreen", "notes"])
        tap("Новая заметка")
        tap("Идея")
        type("Моя идея", into: "Заголовок")
        type("тест\n", into: "Добавить тег")
        expect("Убрать тег тест")
        tap("Закрыть")
        expect("Моя идея")
        tap("Моя идея")
        tap("Действия с заметкой")
        tap("Удалить")
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground)
        expectNo("Моя идея")
    }

    func testGoalStageAndTasks() {
        start(tab: 4, ["-startScreen", "plans"])
        tap("Добавить")
        tap("Цель")
        type("Новая цель", into: "Название цели")
        tap("Готово")
        tap("Прогресс, 0, Новая цель")
        type("Шаг один\n", into: "Новая задача")
        expect("Шаг один")
        tap("Отметить выполненной")
        expect("100%")
        tap("Действия с целью")
        tap("Удалить цель")
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground, "падение при удалении цели")
        expectNo("Новая цель")
    }

    func testTodayTask() {
        start(tab: 0)
        tap("Задача")
        tap("Отмена")
        tap("Задача")
        type("Позвонить", into: "Что нужно сделать")
        tap("Готово")
        for _ in 0..<3 { app.swipeUp() }
        expect("Позвонить")
        expectNo("Без названия")
    }

    // MARK: Настройки

    func testBackupAndWipe() {
        start(tab: 4, ["-startScreen", "settings"])
        tap("Создать резервную копию")
        XCTAssertTrue(element("Сохранить или отправить файл", in: app.buttons).waitForExistence(timeout: 30), "копия не создалась")
        tap("Удалить все данные")
        confirm("Удалить всё")
        sleep(2)
        app.tabBars.buttons["Библиотека"].tap()
        expect("Библиотека пуста")
        app.tabBars.buttons["Слова"].tap()
        expect("Слов пока нет")
        app.tabBars.buttons["Сегодня"].tap()
        expect("С чего начать")
    }
}
