import XCTest
import SwiftData
@testable import LifeOS

@MainActor
final class TicketTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let book = UUID()
    private let unit = ReadingUnit(key: "toc:c1.xhtml", title: "Глава 1", source: .epubTOC, start: 1, end: 1, weight: 20_000)

    override func setUp() async throws {
        container = try EvolutionContainer.make(inMemory: true)
    }

    func testReopeningUnitDoesNotDuplicateRecord() {
        let first = GameTicketService.record(bookUID: book, bookTitle: "Книга", unit: unit, context)
        let second = GameTicketService.record(bookUID: book, bookTitle: "Книга", unit: unit, context)
        XCTAssertEqual(first.uid, second.uid)
        XCTAssertEqual(DataService.all(ReadingUnitRecord.self, context).count, 1)
    }

    func testCompletionGivesExactlyOneTicket() {
        let record = GameTicketService.record(bookUID: book, bookTitle: "Книга", unit: unit, context)
        XCTAssertTrue(GameTicketService.tickets(context).isEmpty)
        XCTAssertTrue(GameTicketService.complete(record, context))
        XCTAssertFalse(GameTicketService.complete(record, context))
        XCTAssertEqual(GameTicketService.tickets(context).count, 1)
    }

    func testRunNeedsTicketAndConsumesItOnce() {
        XCTAssertNil(GameTicketService.startRun(context))
        let record = GameTicketService.record(bookUID: book, bookTitle: "Книга", unit: unit, context)
        GameTicketService.complete(record, context)

        let run = GameTicketService.startRun(context)
        XCTAssertNotNil(run)
        XCTAssertTrue(GameTicketService.tickets(context).isEmpty)
        // Активный забег возвращается повторно без нового списания.
        XCTAssertEqual(GameTicketService.startRun(context)?.uid, run?.uid)
        XCTAssertEqual(DataService.all(EvolutionRun.self, context).count, 1)
    }

    func testRewardsAreGrantedOnce() throws {
        let record = GameTicketService.record(bookUID: book, bookTitle: "Книга", unit: unit, context)
        GameTicketService.complete(record, context)
        let run = try XCTUnwrap(GameTicketService.startRun(context))
        var last = RunSnapshot()
        last.wave = 8
        last.kills = 200
        last.resources = 40

        let first = GameProgressService.finish(run, result: .victory, final: last, context)
        let second = GameProgressService.finish(run, result: .victory, final: last, context)
        let profile = GameProgressService.profile(context)
        XCTAssertEqual(first.experience, second.experience)
        XCTAssertEqual(profile.experience, first.experience)
        XCTAssertEqual(profile.resources, 40)
        XCTAssertNil(GameTicketService.activeRun(context))
        XCTAssertNil(GameTicketService.startRun(context))
    }

    func testCheckpointSurvivesAndKeepsTicketSpent() throws {
        let record = GameTicketService.record(bookUID: book, bookTitle: "Книга", unit: unit, context)
        GameTicketService.complete(record, context)
        let run = try XCTUnwrap(GameTicketService.startRun(context))
        var snapshot = RunSnapshot()
        snapshot.wave = 3
        snapshot.level = 5
        GameProgressService.saveCheckpoint(snapshot, run: run, context)

        let restored = try XCTUnwrap(GameProgressService.snapshot(of: run))
        XCTAssertEqual(restored.wave, 3)
        XCTAssertEqual(restored.level, 5)
        XCTAssertEqual(GameTicketService.startRun(context)?.uid, run.uid)
    }

    func testTrialTicketsAreGrantedOnce() {
        GameTicketService.grantTrialTickets(context)
        GameTicketService.grantTrialTickets(context)
        XCTAssertEqual(GameTicketService.tickets(context).count, GameTicketService.trialTickets)
        XCTAssertNotNil(GameTicketService.startRun(context))
        GameTicketService.grantTrialTickets(context)
        XCTAssertEqual(GameTicketService.tickets(context).count, GameTicketService.trialTickets - 1)
    }

    func testCampUpgradeSpendsResources() {
        let profile = GameProgressService.profile(context)
        XCTAssertFalse(GameProgressService.upgrade(.fire, profile, context))
        profile.resources = 30
        XCTAssertTrue(GameProgressService.upgrade(.fire, profile, context))
        XCTAssertEqual(profile.resources, 0)
        XCTAssertEqual(GameProgressService.level(of: .fire, profile), 1)
    }
}
