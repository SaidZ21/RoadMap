import XCTest

/// Сценарии «как пользователь»: каждый начинается с чистых демо-данных и проверяет результат, а не только отсутствие падений.
@MainActor
final class ScenarioTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    /// Уменьшенный снимок экрана прямо в журнал CI: архивы с картинками не всегда можно скачать.
    override func tearDown() async throws {
        if (testRun?.failureCount ?? 0) > 0 { shot(name) }
    }

    private func shot(_ title: String) {
        let image = XCUIScreen.main.screenshot().image
        let size = CGSize(width: 360, height: 360 * image.size.height / image.size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.4) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        print("SHOT \(title) \(data.base64EncodedString())")
    }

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
        let started = Date()
        defer { if Date().timeIntervalSince(started) > 20 { print("STEP долго «\(label)»: \(Int(Date().timeIntervalSince(started))) с") } }
        _ = element(label, in: app.buttons).waitForExistence(timeout: 6)
        for attempt in 0..<7 {
            if let button = visibleButton(label) {
                // Крайняя плитка ряда видна частично: палец должен попасть в видимую часть.
                let visible = button.frame.intersection(app.frame)
                AppDriver.tap(app, CGPoint(x: visible.midX, y: visible.midY))
                usleep(700_000)
                return
            }
            if attempt == 0 { print("STEP прокрутка до «\(label)»"); shot("scroll") }
            if attempt < 6 { app.swipeUp(velocity: .slow) }
        }
        print("STEP нет кнопки «\(label)»; видно: \(app.buttons.allElementsBoundByIndex.prefix(40).map(\.label))")
        XCTFail("нет кнопки «\(label)»", file: file, line: line)
    }

    /// Точное название важнее начала; кнопка на верхнем экране важнее такой же под ним.
    private func visibleButton(_ label: String) -> XCUIElement? {
        // Кнопка, заехавшая под панель вкладок, считается доступной, но палец попадёт в панель.
        let bar = app.tabBars.firstMatch
        let bottom = bar.exists && bar.isHittable ? bar.frame.minY : app.frame.maxY - 20
        for format in ["label == %@", "label BEGINSWITH %@"] {
            let found = app.buttons.matching(NSPredicate(format: format, label)).allElementsBoundByIndex
            if let hit = found.last(where: { $0.isHittable && $0.frame.midY < bottom }) { return hit }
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
        for _ in 0..<5 where field.frame.midY > app.frame.maxY - 110 { app.swipeUp(velocity: .slow) }
        // Первое касание иногда только закрывает клавиатуру прошлого поля.
        for _ in 0..<3 where field.value(forKey: "hasKeyboardFocus") as? Bool != true {
            field.tap()
            usleep(900_000)
        }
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
        confirm("Удалить")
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

    // MARK: Меню и редакторы

    /// Переключатель в форме: срабатывает только сам ползунок, а не вся строка.
    private func toggle(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = element(label, in: app.switches)
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
        guard row.exists else { return XCTFail("нет переключателя «\(label)»", file: file, line: line) }
        let before = row.value as? String
        AppDriver.tap(app, CGPoint(x: row.frame.maxX - 32, y: row.frame.midY))
        usleep(700_000)
        XCTAssertNotEqual(before, element(label, in: app.switches).value as? String, "«\(label)» не переключился", file: file, line: line)
    }

    private func hold(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let started = Date()
        defer { print("STEP удержание «\(label)»: \(Int(Date().timeIntervalSince(started))) с") }
        let item = element(label, in: app.buttons)
        for _ in 0..<5 where !(item.exists && item.isHittable) { app.swipeUp(velocity: .slow) }
        guard item.exists else { return XCTFail("нет «\(label)»", file: file, line: line) }
        item.press(forDuration: 1.2)
        sleep(1)
    }

    private func allowSystemAlert() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if alert.waitForExistence(timeout: 2) { alert.buttons.element(boundBy: alert.buttons.count - 1).tap() }
    }

    func testTextMenu() {
        start(tab: 2, ["-wordsScreen", "texts"])
        tap("我的朋友")
        for item in ["Крупнее", "Мельче", "Прочитать вслух", "Не показывать"] { tap("Вид и действия"); tap(item) }
        expectNo("péngyou")
        tap("Вид и действия"); tap("Над всеми словами")
        tap("Вид и действия"); tap("Папка"); tap("HSK 1")
        back()
        expect("HSK 1", "текст не переехал в папку")
        expectNo("Без папки")
    }

    func testCardSettings() {
        start(tab: 2, ["-wordsScreen", "deck"])
        tap("Карточки")
        tap("Знаю")
        for item in ["Перемешать", "Сначала перевод", "Пиньинь на лицевой стороне", "Озвучивать автоматически", "Начать заново"] {
            tap("Настройки карточек"); tap(item)
        }
        expect("1 / 3", "«Начать заново» не вернуло к первой карточке")
    }

    func testLearnWithMistakes() {
        start(tab: 2, ["-wordsScreen", "learn"])
        var overridden = false, gaveUp = false
        for _ in 0..<25 {
            if app.staticTexts["Все слова выучены!"].exists { break }
            if app.buttons["Следующий раунд"].exists { tap("Следующий раунд"); continue }
            guard let card = prompt() else { XCTFail("непонятный вопрос"); return }
            if app.buttons["Ответить"].exists {
                if !overridden {
                    type("zzz", into: "Пиньинь")
                    tap("Ответить")
                    expect("Пока не запомнили")
                    tap("Я ответил верно")
                    overridden = true
                } else if !gaveUp {
                    tap("Не знаю")
                    expect("Пока не запомнили")
                    tap("Продолжить")
                    gaveUp = true
                } else {
                    type(card.reading, into: "Пиньинь")
                    tap("Ответить")
                }
            } else {
                app.buttons[card.translation].firstMatch.tap()
            }
            sleep(2)
        }
        expect("Все слова выучены!")
        XCTAssertTrue(overridden && gaveUp)
        tap("Пройти ещё раз")
        expect("Раунд 1")
    }

    func testQuizTypes() {
        start(tab: 2, ["-wordsScreen", "test"])
        tap("Проверить ответы")
        tap("Новый тест")
        toggle("Верно / неверно")
        toggle("Выбор из вариантов")
        tap("Начать тест")
        XCTAssertEqual(app.textFields.count, 3, "остались не только письменные вопросы")
        app.textFields.firstMatch.tap()
        app.textFields.firstMatch.typeText("cha")
        expect("Отвечено 1")
    }

    func testMoveWordsToFolder() {
        start(tab: 2)
        tap("Все слова")
        tap("Выбрать")
        tap("朋友")
        tap("В папку / набор")
        tap("Папка")
        tap("HSK 1")
        tap("Перенести")
        expect("Слова · 12")
        back()
        expect("2 наб. · 9 сл.", "слово не переехало в папку")
    }

    func testDeckMenu() {
        start(tab: 2, ["-wordsScreen", "deck"])
        tap("Действия с набором"); tap("Начать учить заново")
        confirm("Начать заново")
        expect("Ступень 0 из 6")
        expectNo("Ступень 6 из 6")
        tap("Действия с набором"); tap("Папка"); tap("Для книг")
        back()
        expect("2 наб. · 7 сл.", "набор не переехал в другую папку")
    }

    func testFolderLanguageAndToneNumbers() {
        start(tab: 2)
        tap("Добавить"); tap("Одно слово")
        type("好", into: "汉字")
        type("hao3", into: "Пиньинь")
        tap("Цифры → тоны")
        expect("hǎo")
        type("хорошо", into: "Перевод")
        tap("Готово")
        sleep(1)
        tap("Папка")
        type("Reise", into: "Название")
        tap("Язык"); tap("Немецкий")
        tap("Готово")
        expect("Reise")
        back()
        tap("Немецкий")
        expect("Reise, 0 наб.", "немецкой папки нет в немецком разделе")
    }

    func testRemoveFromFavorites() {
        start(tab: 3)
        hold("Маленький шаг")
        tap("Убрать из избранного")
        expectNo("Маленький шаг")
        hold("Привычка — это")
        tap("Копировать")
        expect("Привычка — это")
    }

    func testNoteLinks() {
        start(tab: 4, ["-startScreen", "notes"])
        tap("Идея: трекер")
        tap("Действия с заметкой"); tap("Закрепить")
        tap("Действия с заметкой")
        expect("Открепить")
        tap("Открепить")
        tap("Связать с…")
        tap("Китайский язык")
        expect("Китайский язык", "связь не появилась")
        element("Китайский язык", in: app.buttons).swipeLeft()
        tap("Отвязать")
        expectNo("Китайский язык")
    }

    func testStageMenu() {
        start(tab: 4, ["-startScreen", "plans"])
        tap("Прогресс, 50, Прочитать 12")
        // Кнопка в заголовке секции для XCTest «недоступна», хотя палец её нажимает.
        func menu(_ item: String) {
            let button = app.buttons.matching(identifier: "Действия с этапом").allElementsBoundByIndex
                .first { $0.frame.midY > 120 && $0.frame.midY < app.tabBars.firstMatch.frame.minY }
            guard let button else { return XCTFail("нет меню этапа") }
            AppDriver.tap(app, CGPoint(x: button.frame.midX, y: button.frame.midY))
            sleep(1)
            tap(item)
            sleep(1)
        }
        for item in ["Вернуть в работу", "Поставить на паузу", "Завершить этап", "Ниже", "Выше"] { menu(item) }
        menu("Изменить")
        expect("Срок", "редактор этапа не открылся")
        tap("Готово")
        menu("Удалить")
        expect("Удалить этап вместе с задачами?")
        confirm("Удалить")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testTaskEditor() {
        start(tab: 4, ["-startScreen", "plans"])
        tap("Задачи без цели")
        tap("Купить новые кроссовки")
        toggle("Указать время")
        expect("Длительность:")
        toggle("Напомнить")
        tap("Приоритет"); tap("Высокий")
        toggle("На паузе")
        type("Выбрать размер\n", into: "Новая подзадача")
        expect("Выбрать размер")
        tap("Готово")
        allowSystemAlert()
        tap("Купить новые кроссовки")
        tap("Удалить задачу")
        expectNo("Купить новые кроссовки")
    }

    func testReaderSettingsAndPace() {
        start(tab: 1, ["-startBook", "epub"])
        sleep(4)
        if app.buttons["Скрыть подсказку"].exists { tap("Скрыть подсказку") }
        tap("Цвет фона и размер шрифта")
        for theme in ["Сепия", "Ночь", "Авто"] { tap("Фон: " + theme) }
        tap("Крупнее"); expect("110%")
        tap("Мельче"); expect("100%")
        tap("Лента"); expect("Глава прокручивается")
        tap("Страницы"); expect("Как в бумажной книге")
        tap("Готово")
        tap("Запуск")
        tap("Скорость 2×")
        tap("Пауза")
        expect("Пауза ·")
        tap("Цвет и темп"); tap("300 слов/мин")
        expect("600 слов/мин", "темп не изменился")
        tap("Остановить")
        expect("Отсюда", "место остановки не запомнилось")
        tap("Отсюда"); tap("Остановить")
        tap("Следующая глава"); sleep(2)
        tap("Предыдущая глава"); sleep(2)
        expect("Глава 1")
    }

    /// Листание ведёт скрипт читалки: без его событий книга открывается, но страницы не переворачиваются.
    func testSwipeTurnsPage() {
        start(tab: 1, ["-startBook", "epub"])
        func page(_ number: Int) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Стр. \(number) из")).firstMatch
        }
        XCTAssertTrue(page(1).waitForExistence(timeout: 15), "книга не открылась")
        app.webViews.firstMatch.swipeLeft()
        XCTAssertTrue(page(2).waitForExistence(timeout: 5), "страница не перевернулась")
        app.webViews.firstMatch.swipeRight()
        XCTAssertTrue(page(1).waitForExistence(timeout: 5), "страница не вернулась")
    }

    func testHighlightFromSelection() {
        for (format, close) in [("epub", true), ("pdf", false)] {
            start(tab: 1, ["-startBook", format, "-demoSelect", "YES"])
            XCTAssertTrue(app.buttons["Сохранить в избранное"].waitForExistence(timeout: 15), "нет панели выделения: \(format)")
            tap("Выделить цветом green")
            tap("Оглавление, закладки и выделения")
            tap("Выделения")
            XCTAssertFalse(app.staticTexts["Выделений пока нет"].exists, format)
            tap("Готово")
            if close { tap("Закрыть книгу") }
        }
        tap("Показать исходные страницы PDF")
        sleep(3)
        tap("Поиск по книге")
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("шаг\n")
        let hit = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", ", Страница ")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 8), "поиск по PDF ничего не нашёл")
        hit.tap()
        expect("Сохранить в избранное", "найденное место не открылось")
    }

    func testTopBooksAndBookStatus() {
        start(tab: 1)
        tap("Топ книг мира")
        tap("Русская классика")
        XCTAssertTrue(element("Русская классика", in: app.buttons).isSelected, "раздел не выбрался")
        tap("Где взять")
        expect("У меня есть файл")
        tap("Скопировать название")
        back()
        tap("Обложка: Тихий час")
        tap("Статус"); tap("Прочитана")
        tap("Новая заметка к книге")
        tap("Закрыть")
        expect("Заметки: Тихий час", "заметка не привязалась к книге")
    }

    func testSettingsPersist() {
        start(tab: 4, ["-startScreen", "settings"])
        tap("Тема"); tap("Тёмная")
        let stepper = app.steppers.firstMatch
        AppDriver.tap(app, CGPoint(x: stepper.frame.maxX - 20, y: stepper.frame.midY))
        expect("Цель: 25 мин")
        toggle("Напоминания")
        allowSystemAlert()
        reopen(tab: 4)
        tap("Настройки")
        expect("Тёмная", "тема не сохранилась")
        expect("Цель: 25 мин", "цель не сохранилась")
    }

    // MARK: Редкие кнопки

    func testCancelLeavesNoFolder() {
        start(tab: 2)
        tap("Немецкий")
        tap("Добавить"); tap("Добавить списком"); tap("Отмена")
        tap("Добавить"); tap("Одно слово"); tap("Готово")
        expect("Слов пока нет")
        expectNo("Немецкий, 0 наб.")
    }

    func testLinkToTask() {
        start(tab: 4, ["-startScreen", "notes"])
        tap("Идея: трекер")
        tap("Связать с…")
        tap("Тип"); tap("Задачи")
        tap("Купить новые кроссовки")
        expect("Связи")
        expect("Купить новые кроссовки", "задача не связалась с заметкой")
    }

    func testImportOptions() {
        start(tab: 2)
        tap("Добавить"); tap("Добавить списком")
        tap("Пример")
        for _ in 0..<2 { toggle("2-й столбец — пиньинь или транскрипция") }
        for _ in 0..<2 { toggle("Подставлять пиньинь, если не указан") }
        tap("Тире"); tap("Точка с запятой"); tap("Новая строка")
        for _ in 0..<2 { toggle("Поменять местами слово и перевод") }
        toggle("Пропускать слова, которые уже есть")
        for _ in 0..<4 { app.swipeDown() }
        tap("Очистить")
        expect("Добавить 0")
    }

    func testTaskContextMenu() {
        start(tab: 4, ["-startScreen", "plans"])
        tap("Прогресс, 50, Прочитать 12")
        hold("Аристотель"); tap("На завтра")
        expect("Завтра")
        hold("Аристотель"); tap("На сегодня")
        hold("Аристотель"); tap("На паузу")
        hold("Аристотель"); tap("Снять с паузы")
        hold("Аристотель"); tap("Переместить в этап"); tap("Новое время")
        expect("0/2", "задача не переехала в другой этап")
    }

    func testSwipeGoalAsksFirst() {
        start(tab: 4, ["-startScreen", "plans"])
        element("Прогресс, 67, Пробежать", in: app.buttons).swipeLeft()
        tap("Удалить")
        expect("вместе с этапами и задачами?")
        confirm("Удалить")
        expectNo("Пробежать 10 км")
    }

    func testHighlightSheet() {
        start(tab: 1, ["-startBook", "epub", "-demoSelect", "YES"])
        XCTAssertTrue(app.buttons["Выделить с заметкой"].waitForExistence(timeout: 15), "нет панели выделения")
        tap("Выделить с заметкой")
        for _ in 0..<2 { toggle("Цитата в избранном") }
        tap("Удалить выделение")
        tap("Оглавление, закладки и выделения")
        tap("Выделения")
        expect("Выделений пока нет", "выделение не удалилось")
    }

    func testPaceMark() {
        start(tab: 1, ["-startBook", "epub"])
        sleep(4)
        tap("Запуск"); sleep(2); tap("Остановить")
        tap("Продолжить с места остановки"); sleep(1); tap("Остановить")
        hold("Продолжить с места остановки")
        tap("Убрать отметку")
        expect("Запуск", "отметка не убралась")
        tap("Запуск")
        tap("Цвет и темп"); tap("Запоминать, где остановился")
        tap("Остановить")
        expect("Запуск", "отметка осталась, хотя запоминание выключено")
    }

    func testTrainingForget() {
        start(tab: 2, ["-wordsScreen", "deck"])
        tap("Выбор")
        for _ in 0..<3 { tap("Произнести"); tap("Показать ответ"); tap("Не помню") }
        expect("Верно 0 из 3")
        tap("Готово")
        expectNo("Ступень 6 из 6")
    }

    func testMaterialNote() {
        start(tab: 4, ["-startScreen", "notes"])
        tap("Новая заметка"); tap("Материал")
        type("Статья", into: "Заголовок")
        type("https://example.com", into: "Ссылка на источник")
        expect("Открыть источник")
        tap("Просмотр"); expect("Пусто")
        tap("Редактировать")
        tap("Закрыть")
        expect("Статья")
    }

    func testSearchWordsOpensDictionary() {
        start(tab: 2)
        type("кит", into: "Мои слова")
        tap("Найти «кит» в словаре")
        expect("Словарь 大БКРС")
        tap("Закрыть")
    }

    // MARK: Интернет

    func testDictionaryOnline() {
        start(tab: 2)
        tap("Найти слово в словаре")
        type("鲸鱼\n", into: "Иероглифы")
        XCTAssertTrue(app.buttons["Добавить в слова"].waitForExistence(timeout: 60), "БКРС не ответил")
        tap("Произнести")
        tap("Добавить в слова")
        expect("Добавлено")
        for _ in 0..<2 { app.swipeDown() }
        tap("Очистить")
        type("дракон\n", into: "Иероглифы")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '龙'")).firstMatch.waitForExistence(timeout: 40), "нет перевода с русского")
        tap("Закрыть")
        tap("Найти слово в словаре")
        expect("Недавние")
        tap("Очистить")
        expectNo("Недавние")
        tap("Закрыть")
        type("鲸", into: "Мои слова")
        expect("jīngyú", "слово из словаря не попало в карточки")
    }

    func testEnglishDictionaryOnline() {
        start(tab: 2, ["-studyLanguage", "en"])
        tap("Найти и перевести слово")
        app.textFields.firstMatch.tap()
        app.textFields.firstMatch.typeText("whale\n")
        // В симуляторе вместо перевода Apple открывает окно «не поддерживается».
        if app.buttons["Done"].waitForExistence(timeout: 8) { app.buttons["Done"].tap(); sleep(1) }
        type("кит", into: "Перев")
        tap("Добавить в слова")
        expect("Добавлено")
        tap("Закрыть")
        type("whale", into: "Мои слова")
        expect("кит")
    }

    func testFindAndDownloadBook() {
        start(tab: 1)
        tap("Найти книгу"); tap("Поиск бесплатных книг")
        tap("Викитека")
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("Дама с собачкой\n")
        XCTAssertTrue(app.buttons["Скачать"].firstMatch.waitForExistence(timeout: 40), "ничего не нашлось")
        app.buttons["Скачать"].firstMatch.tap()
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'В библиотеке'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 240), "книга не скачалась")
        // Первое «назад» закрывает поиск, второе — экран.
        for _ in 0..<2 where app.navigationBars["Найти книгу"].exists || app.searchFields["Автор или название, 汉字"].exists { back() }
        tap("Обложка: Дама с собачкой")
        tap("Читать")
        XCTAssertTrue(app.buttons["Закрыть книгу"].waitForExistence(timeout: 15), "скачанная книга не открылась")
    }

    // MARK: Экраны iOS

    func testShareDeck() {
        start(tab: 2, ["-wordsScreen", "deck"])
        tap("Действия с набором"); tap("Поделиться как текст")
        expect("Скопировать", "окно отправки не открылось")
    }

    /// Копия уходит в «Файлы», данные стираются и возвращаются из неё: путь, который нужен при смене телефона.
    func testBackupThroughFiles() {
        start(tab: 4, ["-startScreen", "settings"])
        tap("Создать резервную копию")
        XCTAssertTrue(element("Сохранить или отправить файл", in: app.buttons).waitForExistence(timeout: 30), "копия не создалась")
        tap("Сохранить или отправить файл")
        sleep(3)
        shot("share")
        let save = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Сохранить в' OR label == 'Save to Files'")).firstMatch
        for _ in 0..<4 where !(save.exists && save.isHittable) { app.swipeUp() }
        XCTAssertTrue(save.exists, "нет «Сохранить в Файлы»")
        save.tap()
        sleep(10)
        shot("files")
        print("STEP «Файлы»: \(AppDriver.elements(app).filter { !$0.label.isEmpty }.map { "\($0.label) \(Int($0.frame.midX)),\(Int($0.frame.midY))" })")
        let done = app.buttons.matching(NSPredicate(format: "label == 'Сохранить' OR label == 'Save'")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "«Файлы» не открылись")
        done.tap()
        sleep(4)
        tap("Удалить все данные")
        confirm("Удалить всё")
        sleep(2)
        tap("Восстановить из копии")
        sleep(4)
        shot("picker")
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS[c] 'zip' OR label CONTAINS[c] 'LifeOS' OR label CONTAINS[c] 'копия'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10), "копии нет в «Файлах»")
        file.tap()
        sleep(2)
        for name in ["Открыть", "Open"] where app.buttons[name].exists { app.buttons[name].tap() }
        expect("Добавлено записей", "копия не восстановилась")
        tap("OK")
        app.tabBars.buttons["Библиотека"].tap()
        expect("Искусство внимания", "книги не вернулись")
        app.tabBars.buttons["Слова"].tap()
        expect("HSK 1", "папки слов не вернулись")
    }
}
