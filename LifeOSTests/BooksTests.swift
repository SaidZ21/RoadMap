import SwiftData
import WebKit
import XCTest
@testable import LifeOS

final class WikisourceTitlesTests: XCTestCase {
    private func works(_ titles: [String], _ query: String) -> [WikisourceTitles.Work] {
        WikisourceTitles.works(titles.map { .init(title: $0, description: "") }, query: query)
    }

    func testChaptersCollapseIntoBook() {
        let found = works(["Палата № 6 (Чехов)/ВТ", "Палата № 6 (Чехов)/ДО", "ЭСБЕ/Чехов", "Автор:Чехов", "Чехов"], "Чехов")
        XCTAssertEqual(found.map(\.root), ["Палата № 6 (Чехов)", "Чехов"])
        XCTAssertEqual(found.map(\.isByAuthor), [true, false])
        XCTAssertEqual(found[0].title, "Палата № 6")
        XCTAssertEqual(found[0].children, ["ВТ", "ДО"])
    }

    func testShortSurnameIsWholeWord() {
        XCTAssertEqual(works(["Ворон (По; Бальмонт)", "Сказка (Попов)"], "По").map(\.isByAuthor), [true, false])
    }

    func testReferences() {
        for name in ["ЭСБЕ", "ТСД2", "ВЭ", "Категория:Проза"] { XCTAssertTrue(WikisourceTitles.isReference(name), name) }
        for name in ["Я", "Нос", "1984", "Мцыри"] { XCTAssertFalse(WikisourceTitles.isReference(name), name) }
    }

    func testBestEdition() {
        XCTAssertEqual(WikisourceTitles.bestEdition(["ДО", "ВТ", "ВТ:Ё"]), "ВТ:Ё")
        XCTAssertEqual(WikisourceTitles.bestEdition(["Издание 1890 (ДО)", "Издание 1950 (ВТ)"]), "Издание 1950 (ВТ)")
        XCTAssertNil(WikisourceTitles.bestEdition(["Глава I", "ВТ"]), "у книги есть главы")
        XCTAssertNil(WikisourceTitles.bestEdition([]))
    }
}

@MainActor
final class LibraryTests: XCTestCase {
    func testBookFilesAreRecognised() {
        XCTAssertTrue(BookBrowser.isBook(name: "tolstoy.fb2.zip", mimeType: "application/zip"))
        XCTAssertTrue(BookBrowser.isBook(name: "book.epub", mimeType: nil))
        XCTAssertFalse(BookBrowser.isBook(name: "book.epub", mimeType: "text/html; charset=utf-8"))
        XCTAssertFalse(BookBrowser.isBook(name: "index.html", mimeType: "text/html"))
    }

    /// Необязательный метод делегата с чуть другой подписью WebKit молча не вызовет — и загрузка книг перестанет работать.
    func testWebKitSeesDelegateMethods() {
        let browser = BookBrowser()
        for name in ["webView:decidePolicyForNavigationAction:decisionHandler:", "webView:decidePolicyForNavigationResponse:decisionHandler:",
                     "webView:navigationResponse:didBecomeDownload:", "webView:navigationAction:didBecomeDownload:",
                     "download:decideDestinationUsingResponse:suggestedFilename:completionHandler:", "downloadDidFinish:"] {
            XCTAssertTrue(browser.responds(to: NSSelectorFromString(name)), name)
        }
    }

    func testReadingTimeSurvivesBackgroundWithoutDoubleCounting() throws {
        let container = try AppContainer.make(inMemory: true)
        let context = container.mainContext
        let book = Book(uid: UUID(), title: "Книга", author: "", format: .epub)
        context.insert(book)
        ReadingTracker.start()
        ReadingTracker.add(70)
        ReadingTracker.flush(book, context)
        ReadingTracker.flush(book, context)
        ReadingTracker.add(5)
        ReadingTracker.flush(book, context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ReadingSession>()).map(\.seconds), [70])
        XCTAssertEqual(ReadingTracker.total, 75)
    }

    func testSliderJumpDoesNotFinishBook() {
        let book = Book(uid: UUID(), title: "Книга", author: "", format: .pdf)
        book.updateProgress(1, mayFinish: false)
        XCTAssertEqual(book.status, .reading)
        book.updateProgress(1)
        XCTAssertEqual(book.status, .finished)
    }
}

final class ReaderTests: XCTestCase {
    func testTopBooksAreRead() {
        XCTAssertFalse(TopBook.all.isEmpty)
        XCTAssertTrue(TopBook.all.contains(where: \.isFree))
    }

    func testScriptIsInBundle() {
        XCTAssertTrue(EPUBReaderController.readerScript().contains("lifeosReport"))
    }

    func testPaceWords() {
        let text = "Он сказал: 你好 🙂\nда"
        let words = PaceTiming.words(in: text).map { (text as NSString).substring(with: $0) }
        XCTAssertEqual(words, ["Он", "сказал:", "你", "好", "🙂", "да"])
        XCTAssertTrue(PaceTiming.words(in: " \n").isEmpty)
    }

    func testWordPickTakesWordsNotSentences() {
        XCTAssertEqual(WordPick(selection: " 学习 ")?.text, "学习")
        XCTAssertEqual(WordPick(selection: "break the ice")?.text, "break the ice")
        XCTAssertNil(WordPick(selection: " \n"))
        XCTAssertNil(WordPick(selection: String(repeating: "学", count: 13)))
        XCTAssertNil(WordPick(selection: String(repeating: "a", count: 41)))
    }
}
