import XCTest
import UserNotifications
@testable import Runner

final class ReminderPlanTests: XCTestCase {
    private let zone = TimeZone(secondsFromGMT: 0)!
    private let now = ISO8601DateFormatter().date(from: "2026-12-14T06:30:00Z")!

    private func json(_ object: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    func testEveryNotificationIsPassiveAndContainsOnlyTheRoute() {
        let content = IOSReminders.content(title: "外卖已入柜", body: "点击查看取餐信息", uri: "newclass://pickup")
        XCTAssertNil(content.sound)
        XCTAssertNil(content.badge)
        XCTAssertEqual(content.interruptionLevel, .passive)
        XCTAssertEqual(content.userInfo["uri"] as? String, "newclass://pickup")
        XCTAssertEqual(content.userInfo.count, 1)
    }

    func testCourseMergesContiguousSectionsAndPreservesFirstSectionLink() throws {
        func lesson(_ index: Int, _ teacher: String) -> ReminderValues {
            ["day": 1, "start": index, "name": "C++ & 编程", "teacher": teacher,
             "room": "A 1", "weeks": [1], "startTime": index == 1 ? "8:00" : "09:00"]
        }
        let data: ReminderValues = ["semesterStart": "2026-12-16", "state": "synced", "semester": "test",
            "courses": [lesson(2, "甲"), lesson(1, "甲"), lesson(2, "乙")]]
        let plan = ReminderPlan(["today_schedule_json": try json(data)], options: ReminderOptions(["course": true]), now: now, zone: zone)
        let events = plan.events()
        XCTAssertEqual(events.count, 2)
        let first = try XCTUnwrap(events.first)
        XCTAssertEqual(first.date.timeIntervalSince(now), 80 * 60)
        let params = try XCTUnwrap(URLComponents(string: first.uri)?.queryItems)
        XCTAssertEqual(params.first { $0.name == "name" }?.value, "C++ & 编程")
        XCTAssertEqual(params.first { $0.name == "end" }?.value, "1")
        XCTAssertEqual(params.first { $0.name == "date" }?.value, "2026-12-14")
    }

    func testWeeklyTaskAdvancesWithoutReplayingExpiredAndCompletedTasks() throws {
        let stamp = Int(now.timeIntervalSince1970 * 1000)
        let old = stamp - 7 * 86400000 + 60000
        let tasks: [ReminderValues] = [
            ["id": "a", "title": "报告", "due": old, "remind": old, "weekly": true],
            ["id": "b", "title": "过期", "due": old, "remind": old, "weekly": false],
            ["id": "c", "title": "完成", "due": old, "remind": old, "weekly": true, "done": true]
        ]
        let plan = ReminderPlan(["planner_tasks": try json(tasks)], options: ReminderOptions(), now: now, zone: zone)
        let events = plan.events()
        XCTAssertTrue(events.count > 1)
        XCTAssertEqual(events.first?.date, now.addingTimeInterval(60))
        XCTAssertTrue(events.allSatisfy { $0.title == "报告" && $0.uri == "newclass://tasks" })
    }

    func testBriefingsRespectCivilDayAndNoBackfill() throws {
        let options = ReminderOptions(["morningBriefing": true, "morningMinute": 360, "eveningBriefing": true])
        let data = ["planner_countdowns": try json([["title": "期末考试", "date": "2026-12-15"]])]
        let events = ReminderPlan(data, options: options, now: now, zone: zone).events()
        let first = try XCTUnwrap(events.first)
        XCTAssertEqual(first.title, "晚间简报")
        XCTAssertTrue(first.body.contains("期末考试 · 明日"))
        XCTAssertEqual(events.dropFirst().first?.title, "早间简报")
        XCTAssertTrue(events.allSatisfy { $0.date > now })
    }

    func testPowerRejectsLateReadingsAndRearmsAfterRecharge() throws {
        let config = ReminderOptions(["power": true, "thresholds": [8, 30, 15, 15]])
        func sample(_ degree: Double, _ at: Int) -> ReminderValues { ["degree": degree, "fetchedAt": at] }
        let first = try XCTUnwrap(config.reading(sample(12, 1), previous: [:]))
        XCTAssertEqual(first.title, "宿舍电量低于 15 度")
        XCTAssertNil(config.reading(sample(2, 1), previous: first.state))
        let same = try XCTUnwrap(config.reading(sample(11, 2), previous: first.state))
        XCTAssertNil(same.title)
        let charged = try XCTUnwrap(config.reading(sample(16, 3), previous: same.state))
        XCTAssertEqual(config.reading(sample(14, 4), previous: charged.state)?.title, first.title)
    }
}
