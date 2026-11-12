import XCTest
@testable import LifeOS

final class ReadingUnitsTests: XCTestCase {
    private func manifest(spine: [String], sizes: [Int], toc: [(String, String)]) -> EPUBManifest {
        EPUBManifest(spine: spine, sizes: sizes,
                     toc: toc.map { TOCEntry(title: $0.0, path: $0.1, fragment: "", level: 0) })
    }

    func testEPUBChaptersFollowTableOfContents() {
        let units = ReadingUnits.epub(manifest(
            spine: ["cover.xhtml", "c1.xhtml", "c1b.xhtml", "c2.xhtml", "notes.xhtml"],
            sizes: [500, 20_000, 10_000, 30_000, 4_000],
            toc: [("Глава 1", "c1.xhtml"), ("Глава 2", "c2.xhtml")]))
        XCTAssertEqual(units.map(\.title), ["Глава 1", "Глава 2"])
        XCTAssertEqual(units.map(\.source), [.epubTOC, .epubTOC])
        XCTAssertEqual(units[0].start, 1)
        XCTAssertEqual(units[0].end, 2)
        XCTAssertEqual(units[1].end, 4)
        XCTAssertEqual(units[0].weight, 30_000)
    }

    func testEPUBWithoutTableOfContentsUsesNeutralSections() {
        let units = ReadingUnits.epub(manifest(spine: ["a.xhtml", "b.xhtml"], sizes: [9_000, 9_000], toc: []))
        XCTAssertEqual(units.map(\.title), ["Раздел 1", "Раздел 2"])
        XCTAssertTrue(units.allSatisfy { $0.source == .epubSpine && !$0.source.isChapter })
    }

    func testTinySectionsGiveNoTicket() {
        let units = ReadingUnits.epub(manifest(spine: ["title.xhtml", "text.xhtml"], sizes: [800, 50_000], toc: []))
        XCTAssertEqual(units.map(\.key), ["spine:text.xhtml"])
    }

    func testFragmentsOfOneFileAreOneUnit() {
        let units = ReadingUnits.epub(manifest(
            spine: ["a.xhtml", "b.xhtml"], sizes: [20_000, 20_000],
            toc: [("1", "a.xhtml"), ("1.1", "a.xhtml"), ("2", "b.xhtml")]))
        XCTAssertEqual(units.count, 2)
    }

    func testEPUBProgressIsHonestShareOfUnitFiles() {
        let unit = ReadingUnit(key: "k", title: "t", source: .epubTOC, start: 1, end: 2, weight: 30_000)
        let sizes = [500, 20_000, 10_000]
        XCTAssertEqual(ReadingUnits.epubProgress(unit, sizes: sizes) { $0 == 0 ? 1 : 0 }, 0, accuracy: 0.001)
        XCTAssertEqual(ReadingUnits.epubProgress(unit, sizes: sizes) { $0 == 1 ? 0.5 : 0 }, 1.0 / 3, accuracy: 0.001)
        XCTAssertEqual(ReadingUnits.epubProgress(unit, sizes: sizes) { _ in 1 }, 1, accuracy: 0.001)
    }

    func testReflowedPDFPartsAreSectionsNotChapters() {
        let units = ReadingUnits.epub(manifest(spine: ["part0001.html", "part0002.html"], sizes: [9_000, 9_000],
                                               toc: [("Страницы 1–8", "part0001.html"), ("Страницы 9–16", "part0002.html")]),
                                      chapters: false)
        XCTAssertEqual(units.count, 2)
        XCTAssertTrue(units.allSatisfy { !$0.source.isChapter })
    }

    func testPDFOutlineUsesTopLevelWithEnoughEntries() {
        let outline: [(title: String, level: Int, page: Int)] = [
            ("Часть I", 0, 0), ("Глава 1", 1, 2), ("Глава 2", 1, 20), ("Часть II", 0, 40), ("Глава 3", 1, 42)
        ]
        let units = ReadingUnits.pdfOutline(outline, pageCount: 60)
        XCTAssertEqual(units.map(\.start), [2, 20, 42])
        XCTAssertEqual(units.map(\.end), [19, 39, 59])
        XCTAssertTrue(units.allSatisfy { $0.source == .pdfOutline })
    }

    func testPDFWithoutOutlineHasNoGuessedChapters() {
        XCTAssertTrue(ReadingUnits.pdfOutline([], pageCount: 100).isEmpty)
    }

    func testPDFSliderJumpDoesNotCountAsReading() {
        let unit = ReadingUnit(key: "k", title: "t", source: .pdfCustom, start: 10, end: 29, weight: 20)
        XCTAssertEqual(ReadingUnits.pdfAdvance(readPages: 0, unit: unit, page: 29), 0)
        XCTAssertEqual(ReadingUnits.pdfAdvance(readPages: 0, unit: unit, page: 5), 0)
        var read = 0
        for page in 10...29 { read = ReadingUnits.pdfAdvance(readPages: read, unit: unit, page: page) }
        XCTAssertEqual(read, 20)
    }

    func testCustomRangeValidation() {
        let existing = [ReadingUnit(key: "k", title: "t", source: .pdfCustom, start: 10, end: 29, weight: 20)]
        XCTAssertNil(ReadingUnits.customRangeError(start: 30, end: 49, pageCount: 100, existing: existing))
        XCTAssertNotNil(ReadingUnits.customRangeError(start: 25, end: 49, pageCount: 100, existing: existing))
        XCTAssertNotNil(ReadingUnits.customRangeError(start: 30, end: 31, pageCount: 100, existing: existing))
        XCTAssertNotNil(ReadingUnits.customRangeError(start: 90, end: 120, pageCount: 100, existing: existing))
    }

    func testCompletionNeedsProgressAndTime() {
        XCTAssertEqual(ReadingUnits.requiredSeconds(ReadingUnit(key: "k", title: "t", source: .epubTOC, start: 0, end: 0, weight: 50_000)), 0)
        XCTAssertEqual(ReadingUnits.state(progress: 0.5, seconds: 999, required: 60, completed: false), .reading(progress: 0.5))
        XCTAssertEqual(ReadingUnits.state(progress: 0.95, seconds: 10, required: 60, completed: false), .needTime(secondsLeft: 50))
        XCTAssertEqual(ReadingUnits.state(progress: 0.95, seconds: 60, required: 60, completed: false), .ready)
        XCTAssertEqual(ReadingUnits.state(progress: 0.1, seconds: 0, required: 60, completed: true), .completed)
    }

    func testRewards() {
        XCTAssertEqual(GameBalance.resourcesReward(collected: 40, victory: true, shelterLevel: 0), 40)
        XCTAssertEqual(GameBalance.resourcesReward(collected: 40, victory: false, shelterLevel: 0), 20)
        XCTAssertEqual(GameBalance.resourcesReward(collected: 40, victory: false, shelterLevel: 5), 40)
        XCTAssertEqual(GameBalance.experienceReward(kills: 100, wave: 9, victory: true), 340)
    }
}
