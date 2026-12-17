import Foundation
import Testing
@testable import ChoreBoard

/// What the board and task editor screens say: the big number, the one badge,
/// the line under each task and the live status.
@MainActor
struct BoardScreenTests {
    private let alex = Member.sample(name: "Alex", role: .owner)
    private let sam = Member.sample(name: "Sam")

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }

    /// Thursday 17 December 2026, late evening.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 23))!
    }

    private func loaded(_ tasks: [BoardTask]) async -> TasksViewModel {
        let service = FakeTasksService()
        service.members = [alex, sam]
        service.tasks = tasks
        let viewModel = TasksViewModel(board: .sample(), service: service)
        await viewModel.load()
        return viewModel
    }

    @Test func bigNumberCountsEverythingNotDone() async {
        let viewModel = await loaded([.sample(), .sample(status: .inProgress), .sample(status: .done)])
        #expect(viewModel.openTaskCount == 2)
    }

    @Test func onlyTheLongestOverdueTaskGetsTheBadge() async {
        let recent = BoardTask.sample(title: "Plants", dueDate: "2026-12-16")
        let oldest = BoardTask.sample(title: "Bins", dueDate: "2026-12-14")
        let finished = BoardTask.sample(title: "Bill", status: .done, dueDate: "2026-12-01")
        let today = BoardTask.sample(title: "Oven", dueDate: "2026-12-17")
        let viewModel = await loaded([recent, oldest, finished, today])

        #expect(viewModel.badgedTaskId(today: "2026-12-17") == oldest.id)

        // Finishing it passes the badge on.
        await viewModel.toggleDone(oldest)
        #expect(viewModel.badgedTaskId(today: "2026-12-17") == recent.id)
        #expect(await loaded([finished, today]).badgedTaskId(today: "2026-12-17") == nil)
    }

    @Test func detailSaysWhoAndWhen() async {
        let badged = BoardTask.sample(assigneeId: alex.id, dueDate: "2026-12-14")
        let overdue = BoardTask.sample(assigneeId: sam.id, dueDate: "2026-12-16")
        let upcoming = BoardTask.sample(dueDate: "2026-12-18")
        let finished = BoardTask.sample(status: .done, assigneeId: sam.id, dueDate: "2026-12-01")
        let plain = BoardTask.sample()
        let viewModel = await loaded([badged, overdue, upcoming, finished, plain])

        let details = viewModel.tasks.map {
            viewModel.detail(for: $0, myUserId: alex.userId, now: now, calendar: calendar)
        }

        #expect(details == ["You, was due Monday", "Sam, overdue since yesterday", "Due tomorrow", "Sam", nil])
    }

    @Test func liveStatusNamesOthersOrTheConnectionProblem() async {
        let viewModel = await loaded([])
        #expect(viewModel.liveStatus(.connected, myUserId: alex.userId) == nil)

        await viewModel.apply(BoardEvent(boardId: viewModel.board.id,
                                         change: .presenceChanged(online: [alex.userId, sam.userId])))

        #expect(viewModel.liveStatus(.connected, myUserId: alex.userId) == "Sam is here now")
        #expect(viewModel.liveStatus(.connected, myUserId: nil)?.hasSuffix("are here now") == true)
        #expect(viewModel.liveStatus(.idle, myUserId: alex.userId) == nil)
    }

    @Test(arguments: [
        (14, "Was due Monday, 3 days ago"),
        (16, "Was due yesterday"),
        (17, "Due today"),
        (18, "Due tomorrow"),
        (19, "Due Saturday, in 2 days"),
    ])
    func dueDateCaption(day: Int, expected: String) {
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: day))!
        #expect(DueDate.caption(date, now: now, calendar: calendar) == expected)
    }
}
