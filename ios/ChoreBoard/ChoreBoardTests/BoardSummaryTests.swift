import Foundation
import Testing
@testable import ChoreBoard

/// The task summary on the Boards screen, and the plan numbers on Account.
@MainActor
struct BoardSummaryTests {
    private func board(_ name: String = "Home", open: Int?, next: NextDueTask? = nil) -> Board {
        var board = Board.sample(name: name, description: "Chores for the flat")
        board.openTaskCount = open
        board.nextDueTask = next
        return board
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }

    /// Wednesday 16 December 2026, 23:30 in Los Angeles (already Thursday in UTC).
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 23, minute: 30))!
    }

    @Test func decodesTheListSummaryAndBoardsWithoutOne() throws {
        let base = #""id":"7b0a7c51-9f3e-4a4e-8a7c-111111111111","name":"Home","description":null,"ownerId":"7b0a7c51-9f3e-4a4e-8a7c-222222222222","createdAt":"2026-12-01T10:00:00.000Z","updatedAt":"2026-12-01T10:00:00.000Z","myRole":"owner""#
        let decoder = JSONCoding.makeDecoder()

        let listed = try decoder.decode(Board.self, from: Data(
            "{\(base),\"openTaskCount\":3,\"nextDueTask\":{\"title\":\"Bins\",\"dueDate\":\"2026-12-14\"}}".utf8))
        #expect(listed.openTaskCount == 3)
        #expect(listed.nextDueTask == NextDueTask(title: "Bins", dueDate: "2026-12-14"))

        let undated = try decoder.decode(Board.self, from: Data(
            "{\(base),\"openTaskCount\":1,\"nextDueTask\":null}".utf8))
        #expect(undated.openTaskCount == 1 && undated.nextDueTask == nil)

        let single = try decoder.decode(Board.self, from: Data("{\(base)}".utf8))
        #expect(single.openTaskCount == nil)
    }

    @Test(arguments: [
        ("2026-12-14", "Overdue since Monday: Bins"),
        ("2026-12-15", "Overdue since yesterday: Bins"),
        ("2026-12-16", "Due today: Bins"),      // still today here, though UTC has moved on
        ("2026-12-17", "Due tomorrow: Bins"),
        ("2026-12-22", "Due Tuesday: Bins"),
    ])
    func summaryNamesTheNextDueTask(dueDate: String, expected: String) {
        let board = board(open: 2, next: NextDueTask(title: "Bins", dueDate: dueDate))
        #expect(board.summary(now: now, calendar: calendar) == expected)
    }

    @Test func datesAWeekAwayAreNotShownAsAWeekday() {
        // "Wednesday" would be ambiguous: it's Wednesday today.
        #expect(DueDate.relative("2026-12-23", now: now, calendar: calendar).contains("23"))
        #expect(DueDate.relative("2026-12-09", now: now, calendar: calendar).contains("9"))
    }

    @Test func summaryWithoutDueDates() {
        #expect(board(open: 0).summary() == "Nothing to do")
        #expect(board(open: 2).summary() == "No due dates")
        #expect(board(open: nil).summary() == "Chores for the flat")
    }

    @Test func totalAddsUpOpenTasksAndIsUnknownWithoutCounts() async {
        let service = FakeBoardsService()
        service.boards = [board(open: 3), board(open: 2), board(open: nil)]
        let viewModel = BoardsViewModel(service: service)
        #expect(viewModel.openTaskTotal == nil)

        await viewModel.load()

        #expect(viewModel.openTaskTotal == 5)
    }

    @Test func renamingABoardKeepsItsSummary() async {
        let next = NextDueTask(title: "Bins", dueDate: "2026-12-14")
        let original = board(open: 3, next: next)
        let service = FakeBoardsService()
        service.boards = [original]
        let viewModel = BoardsViewModel(service: service)
        await viewModel.load()

        viewModel.upsert(.sample(id: original.id, name: "Flat 4B"))   // an editor response: no summary

        #expect(viewModel.boards.map(\.name) == ["Flat 4B"])
        #expect(viewModel.boards[0].openTaskCount == 3)
        #expect(viewModel.boards[0].nextDueTask == next)
    }

    @Test func summaryIsSavedForOffline() throws {
        let cache = SwiftDataCache.inMemory()
        let next = NextDueTask(title: "Bins", dueDate: "2026-12-14")
        cache.saveBoards([board(open: 3, next: next), board(open: nil)])

        let saved = try #require(cache.cachedBoards()).value

        #expect(saved.map(\.openTaskCount) == [3, nil])
        #expect(saved.map(\.nextDueTask) == [next, nil])
    }

    @Test func planUsageReadsNaturally() {
        func plan(limit: Int?, owned: Int) -> Entitlements {
            Entitlements(plan: limit == nil ? .premium : .free, boardLimit: limit, ownedBoards: owned,
                         canCreateBoard: true, productId: nil, expiresAt: nil)
        }
        #expect(plan(limit: 3, owned: 2).usage == "2 of 3")
        #expect(plan(limit: nil, owned: 5).usage == "5")
        #expect(plan(limit: nil, owned: 1).usageCaption == "board of your own")
    }
}
