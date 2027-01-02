import XCTest
import SwiftData
@testable import LifeOS

@MainActor
final class WordFolderTests: XCTestCase {
    private func store(_ json: String? = nil) throws -> (WordFolderStore, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        if let json { try Data(json.utf8).write(to: url) }
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (WordFolderStore(url: url), url)
    }

    /// Файл, который уже лежит на телефоне: без языка и текстов.
    func testReadsFileOfPreviousVersion() throws {
        let (store, _) = try store(#"[{"id":"5B3B8E0A-6B0B-4B39-9B62-3E0C6A3C1F11","name":"HSK 1","colorKey":"red","symbol":"folder","decks":["Еда"]}]"#)
        XCTAssertEqual(store.folders.first?.decks, ["Еда"])
        XCTAssertEqual(store.folders.first?.textIDs, [])
    }

    /// Испорченный файл остаётся рядом, а новые папки снова сохраняются.
    func testBrokenFileIsSetAside() throws {
        let (store, url) = try store("не json")
        SaveReporter.shared.message = nil
        store.upsert(WordFolder(name: "Новая"))
        XCTAssertEqual(WordFolderStore(url: url).folders.map(\.name), ["Новая"])

        let name = url.deletingPathExtension().lastPathComponent
        let directory = url.deletingLastPathComponent()
        let broken = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(name + ".broken-") }
        addTeardownBlock { for file in broken { try? FileManager.default.removeItem(at: file) } }
        XCTAssertEqual(try broken.map { try String(contentsOf: $0, encoding: .utf8) }, ["не json"])
    }

    func testRenameIntoExistingDeckLeavesOneEntry() throws {
        let (store, _) = try store()
        let a = WordFolder(name: "A", decks: ["один"]), b = WordFolder(name: "B", decks: ["два"])
        store.upsert(a)
        store.upsert(b)
        store.rename(deck: "один", to: "два")
        XCTAssertEqual(store.folder(id: a.id)?.decks, [])
        XCTAssertEqual(store.folder(id: b.id)?.decks, ["два"])
    }

    func testTextLivesInOneFolderAndLanguageComesFromFolder() throws {
        let (store, url) = try store()
        let text = UUID()
        let a = WordFolder(name: "A", language: .german), b = WordFolder(name: "B", decks: ["Kurs"], language: .german)
        store.upsert(a)
        store.upsert(b)
        store.move(text: text, to: a.id)
        store.move(text: text, to: b.id)
        XCTAssertEqual(WordFolderStore(url: url).folder(ofText: text)?.id, b.id)
        XCTAssertEqual(store.language(deck: "Kurs", sample: "Haus"), .german)
        XCTAssertEqual(store.language(deck: "другой", sample: "house"), .english)
        XCTAssertEqual(store.language(deck: "", sample: "房子"), .chinese)
    }
}

final class MatchRecordTests: XCTestCase {
    func testRecordFollowsDeckAndMergeKeepsBest() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "match"))
        defer { defaults.removePersistentDomain(forName: "match") }
        defaults.set(12.5, forKey: MatchRecord.key("a"))
        MatchRecord.move(from: "a", to: "b", defaults)
        XCTAssertEqual(defaults.double(forKey: MatchRecord.key("b")), 12.5)
        XCTAssertNil(defaults.object(forKey: MatchRecord.key("a")))
        defaults.set(20.0, forKey: MatchRecord.key("c"))
        MatchRecord.move(from: "c", to: "b", defaults)
        XCTAssertEqual(defaults.double(forKey: MatchRecord.key("b")), 12.5)
    }
}

final class TextTests: XCTestCase {
    func testPinyinStandsOverEachCharacter() {
        let text = AnnotatedText("我学习中文。\n\n你好！", language: .chinese)
        XCTAssertEqual(text.paragraphs.count, 2)
        let units = text.paragraphs[0].words.flatMap(\.units)
        XCTAssertEqual(units.map(\.text).joined(), "我学习中文")
        XCTAssertEqual(units.map(\.reading), ["wǒ", "xué", "xí", "zhōng", "wén"])
        XCTAssertEqual(text.paragraphs[0].words.last?.trailing, "。")
    }

    func testOwnReadingWins() {
        XCTAssertEqual(AnnotatedText.units("银行", reading: "yín háng").map(\.reading), ["yín", "háng"])
        XCTAssertEqual(AnnotatedText.units("学习", reading: "xuéxí").map(\.reading), ["xué", "xí"])
        XCTAssertEqual(AnnotatedText.units("学习", reading: "другое"), [.init(text: "学习", reading: "другое")])
    }

    func testEnglishText() {
        let words = AnnotatedText("Hello, world!", language: .english).paragraphs[0].words
        XCTAssertEqual(words.map(\.text), ["Hello", "world"])
        XCTAssertEqual(words.map(\.trailing), [", ", "!"])
    }

    func testEnglishDictionary() throws {
        let json = #"[{"word":"run","phonetics":[{"audio":""},{"text":"/ɹʌn/"}],"meanings":[{"partOfSpeech":"verb","definitions":[{"definition":"To move fast.","example":"Run!","synonyms":[]}]}]}]"#
        let entry = try EnglishDictionary.decode(Data(json.utf8))
        XCTAssertEqual(entry.phonetic, "/ɹʌn/")
        XCTAssertEqual(entry.summary, "verb: To move fast.")
        XCTAssertEqual(entry.examples, ["Run!"])
    }
}

@MainActor
final class WordDestinationTests: XCTestCase {
    private var container: ModelContainer!

    override func setUp() async throws {
        let schema = Schema(versionedSchema: WordsSchemaV1.self)
        container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration("WordDestinationTest", schema: schema, isStoredInMemoryOnly: true),
        ])
    }

    func testDeckChoice() {
        XCTAssertEqual(DeckChoice(name: ""), .loose)
        XCTAssertEqual(DeckChoice(name: "Урок"), .existing("Урок"))
        var destination = WordDestination(deck: .new, newDeck: "  ")
        XCTAssertFalse(destination.isValid)
        destination.newDeck = " Урок 2 "
        XCTAssertEqual(destination.resolvedDeck, "Урок 2")
    }

    func testNewWordIsInsertedIntoChosenDeck() throws {
        let card = WordCard(hanzi: "学习", translation: "учиться")
        var destination = WordDestination(deck: .existing("Урок"))
        XCTAssertTrue(destination.save(card, language: .chinese, cards: [], in: container.mainContext))
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<WordCard>()).map(\.deck), ["Урок"])
    }

    /// Слово уже лежит в наборе, а новый набор не выбрали: оно остаётся на месте.
    func testKnownWordKeepsItsDeck() throws {
        let card = WordCard(hanzi: "学习", deck: "Урок")
        container.mainContext.insert(card)
        var destination = WordDestination()
        XCTAssertTrue(destination.save(card, language: .chinese, cards: [card], in: container.mainContext))
        XCTAssertEqual(card.deck, "Урок")
    }

    /// Немецкое слово не узнать по буквам: без папки оно попало бы в раздел «Английский».
    func testGermanWordGoesToGermanFolder() throws {
        let store = WordFolderStore.shared
        let folder = WordFolder(name: "Немецкий для теста", language: .german)
        store.upsert(folder)
        defer { store.delete(folder.id) }
        let card = WordCard(hanzi: "Haus", translation: "дом")
        var destination = WordDestination()
        XCTAssertTrue(destination.save(card, language: .german, cards: [], in: container.mainContext))
        XCTAssertEqual(card.language, .german)
    }
}

@MainActor
final class MatchDealTests: XCTestCase {
    func testOnlyUnambiguousPairsArePlayed() {
        let cards = [WordCard(hanzi: "大", translation: "большой"), WordCard(hanzi: "巨", translation: "большой"),
                     WordCard(hanzi: "大", translation: "крупный"), WordCard(hanzi: "小", translation: "маленький"),
                     WordCard(hanzi: "无", translation: "")]
        XCTAssertEqual(MatchDeal.playable(cards).map(\.hanzi), ["大", "小"])
    }
}
