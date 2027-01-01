import XCTest
@testable import LifeOS

/// Страницы собраны вручную по разметке сайта, а не скачаны: живой сайт проверяют снимки экрана в CI.
final class BKRSPageTests: XCTestCase {
    private let url = URL(string: "https://bkrs.info/slovo.php?ch=x")!

    private func parse(_ html: String, _ query: String) throws -> BKRSService.SearchResult {
        try BKRSPage.parse(html, query: query, url: url)
    }

    func testChineseWord() throws {
        let html = """
        <html><head><script>var a = "<div class='ru'>не то</div>";</script></head><body>
        <div id='ch'>学习</div><div class="py">xuéxí</div>
        <div class='ru'><div class="m1">1) учиться, заниматься</div><div class="m1">2) перенимать&nbsp;опыт</div>
        <div class="ex">学习文化 учиться грамоте</div></div>
        <a href='slovo.php?ch=学'>学</a><a href="/slovo.php?ch=习">习</a><a href="slovo.php?ch=学习">学习</a>
        </body></html>
        """
        guard case let .found(entry, related) = try parse(html, "学习") else { return XCTFail("статья не найдена") }
        XCTAssertEqual(entry.headword, "学习")
        XCTAssertEqual(entry.pinyin, "xuéxí")
        XCTAssertEqual(related, ["学", "习"])
        XCTAssertEqual(DictionaryText.senses(entry.meaningText), ["учиться, заниматься", "перенимать опыт"])
        XCTAssertEqual(DictionaryText.examples(entry.meaningText), ["学习文化 учиться грамоте"])
        XCTAssertEqual(DictionaryText.short(entry.meaningText), "учиться, заниматься; перенимать опыт")
        XCTAssertTrue(entry.meaningHTML.contains("class=\"m1\""))
    }

    func testRussianWord() throws {
        let html = """
        <div id='ru_ru'>привет</div><div class='ch_ru'>敬礼 jìnglǐ, 问候 wènhòu<br>передать привет — 转达问候</div>
        <div id="xinsheng_fullsearch"><a class='ch' href='#'>你好</a> <i>привет</i>; здравствуй<br><a class='ch'>问候</a> привет</div>
        """
        guard case let .found(entry, _) = try parse(html, "привет") else { return XCTFail("статья не найдена") }
        XCTAssertFalse(entry.isChinese)
        XCTAssertEqual(entry.chinese.map(\.hanzi), ["敬礼", "问候", "你好"])
        XCTAssertEqual(entry.chinese.last?.meaning, "привет; здравствуй")
    }

    func testPhraseWithoutArticle() throws {
        let html = """
        <div id="no-such-word">Такого слова нет</div>
        <table class="tbl_bywords"><tr><td><a>猫</a></td><td><a>啊</a></td></tr>
        <tr><td class="td_trans"><center>māo</center>кошка<br>кот</td><td class='td_trans'><center>_</center>а?</td></tr></table>
        """
        guard case let .matches(.wordByWord, parts, _, _) = try parse(html, "猫啊") else { return XCTFail("нет разбора по словам") }
        XCTAssertEqual(parts.map(\.hanzi), ["猫", "啊"])
        XCTAssertEqual(parts.map(\.pinyin), ["māo", ""])
        XCTAssertEqual(parts[0].meaning, "кошка\nкот")
    }

    func testNotFoundAndBrokenPage() throws {
        guard case .notFound = try parse("<div id='no-such-word'>нет</div>", "ыы") else { return XCTFail("должно быть «не найдено»") }
        XCTAssertThrowsError(try parse("<html><body>Технические работы</body></html>", "ыы"))
    }

    func testChallenge() {
        XCTAssertEqual(BKRSPage.challengeToken(in: #"<script>document.cookie = "ca=a1B2; path=/"; location.reload();</script>"#), "a1B2")
        XCTAssertEqual(BKRSPage.challengeToken(in: "<form><input type='hidden' name='ca' value='xyz'></form>"), "xyz")
        XCTAssertNil(BKRSPage.challengeToken(in: "<script>document.cookie = 'theme=1';</script>"))
    }

    /// Настоящая страница со своими cookie не должна приниматься за заглушку.
    func testArticleWithScriptsIsNotChallenge() throws {
        let html = "<script>document.cookie = 'theme=1'; var u = '/x?ca=12';</script><div id='ch'>茶</div><div class='ru'>чай</div>"
        XCTAssertNil(BKRSPage.challengeToken(in: html))
        guard case .found = try parse(html, "茶") else { return XCTFail("статья не найдена") }
    }

    func testNumbering() {
        for (line, expected) in [("1) дом", "дом"), ("12. дом", "дом"), ("а) дом", "дом"), ("IV дом", "дом"), ("II. дом", "дом"),
                                 ("1)дом", "дом"), ("дом 1)", "дом 1)"), ("и т. д.", "и т. д."), ("10 дней", "10 дней")] {
            XCTAssertEqual(DictionaryText.withoutNumbering(line), expected, line)
        }
    }
}

final class HTMLDocumentTests: XCTestCase {
    func testUnclosedAndStrayTags() {
        let page = HTMLDocument.parse("<ul><li>раз<li>два</ul></b><p>три<p>че<br/>тыре<!-- <p>пять -->")
        XCTAssertEqual(page.all { $0.tag == "li" }.map(\.plainText), ["раз", "два"])
        XCTAssertEqual(page.all { $0.tag == "p" }.map(\.plainText), ["три", "че\nтыре"])
    }

    func testEntitiesAreDecodedOnce() {
        XCTAssertEqual(HTMLDocument.decodeEntities("&amp;lt; &#1071; &#x41; AT&T &nope;"), "&lt; Я A AT&T &nope;")
    }

    func testAttributes() {
        let node = HTMLDocument.parse("<A HREF=/a?b=1&amp;c=2 class='x y' disabled>t</A>").children[0]
        XCTAssertEqual(node.attributes["href"], "/a?b=1&c=2")
        XCTAssertTrue(node.hasClass("y"))
        XCTAssertEqual(node.attributes["disabled"], "")
    }

    func testNestedTableKeepsOuterRow() {
        let page = HTMLDocument.parse("<table><tr><td><table><tr><td>a</td></tr></table></td><td>b</td></tr></table>")
        XCTAssertEqual(page.children[0].children[0].children.count, 2)
    }
}
