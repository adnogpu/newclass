import Foundation
import XCTest
@testable import Runner

final class BackgroundTests: XCTestCase {
    func testMigrationPreservesOnlySyncStateAndCanRunAgain() throws {
        let suite = "BackgroundTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = "newclass.reminders."
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        defaults.set(due, forKey: old + "periodicDate")
        defaults.set("success", forKey: old + "lastResult")
        defaults.set(due.addingTimeInterval(-600), forKey: old + "pickupDate")
        for field in ["options", "snapshots", "armed", "readings"] {
            defaults.set(["example": true], forKey: old + field)
        }
        defaults.set(true, forKey: "widget.courseActivity.enabled")
        defaults.set("keep", forKey: "unrelated")

        XCTAssertTrue(LegacyCleanup.migrate(defaults))
        XCTAssertEqual(defaults.object(forKey: IOSBackground.prefix + "periodicDate") as? Date, due)
        XCTAssertEqual(defaults.string(forKey: IOSBackground.prefix + "lastResult"), "success")
        XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix(old) })
        XCTAssertNil(defaults.object(forKey: "widget.courseActivity.enabled"))
        XCTAssertEqual(defaults.string(forKey: "unrelated"), "keep")

        defaults.set("failed", forKey: IOSBackground.prefix + "lastResult")
        defaults.set("success", forKey: old + "lastResult")
        XCTAssertFalse(LegacyCleanup.migrate(defaults))
        XCTAssertEqual(defaults.string(forKey: IOSBackground.prefix + "lastResult"), "failed")
    }

    func testWeatherDemandIncludesOnlyActiveCatWidgets() {
        let active = CampusCatState(state: "ready")
        XCTAssertTrue(CampusCatState.needsWeather(["newclass.cat"], cat: active))
        XCTAssertFalse(CampusCatState.needsWeather(["newclass.cat"], cat: CampusCatState(state: "disabled")))
        XCTAssertFalse(CampusCatState.needsWeather(["newclass.cat"], cat: nil))
        XCTAssertFalse(CampusCatState.needsWeather(["newclass.schedule"], cat: active))
        XCTAssertTrue(CampusCatState.needsWeather(["newclass.combined"], cat: nil))
        XCTAssertTrue(CampusCatState.needsWeather(["newclass.weather"], cat: nil))
    }

    func testEngineLockSkipsDetachedWaitersAndHandsOffOnExpiry() {
        let lock = EngineLock()
        let first = UUID(), expired = UUID(), next = UUID(), last = UUID()
        var granted: [UUID] = []
        for id in [first, expired, next, last] {
            lock.acquire(id) { value in
                XCTAssertEqual(value as? Bool, true)
                granted.append(id)
            }
        }
        lock.release(expired, detach: true)
        lock.release(last)
        XCTAssertEqual(granted, [first])
        lock.release(first, detach: true)
        XCTAssertEqual(granted, [first, next])
        lock.release(first)
        XCTAssertEqual(granted, [first, next])
        lock.release(next)
        XCTAssertEqual(granted, [first, next, last])
    }

    func testCountdownRetainsFixedTargetWhenRenderingIsDelayed() throws {
        let day = try XCTUnwrap(CampusClock.day("2026-12-14"))
        let start = try XCTUnwrap(CampusClock.at("08:00", on: day))
        let end = try XCTUnwrap(CampusClock.at("09:40", on: day))
        let lesson = CampusLesson(name: "数学", room: "", section: "", start: start, end: end)
        let before = start.addingTimeInterval(-60)
        let early = try XCTUnwrap(lesson.countdown(at: before, renderedAt: day))
        XCTAssertEqual(early.interval, before...start)
        let stale = try XCTUnwrap(lesson.countdown(at: before, renderedAt: start))
        XCTAssertEqual(stale.label, "08:00 上课")
        XCTAssertNil(stale.interval)
        let active = try XCTUnwrap(lesson.countdown(at: start, renderedAt: start))
        XCTAssertEqual(active.interval, start...end)
        let late = try XCTUnwrap(lesson.countdown(at: start, renderedAt: end.addingTimeInterval(1)))
        XCTAssertEqual(late.label, "09:40 下课")
        XCTAssertNil(late.interval)
        XCTAssertNil(lesson.countdown(at: end, renderedAt: start)?.interval)
    }

    func testScheduleUsesEntryDateForLessonsAndOnlyFetchedAtForDataTime() throws {
        let data = Data("""
        {"semesterStart":"2026-12-14","maxWeek":18,"fetchedAt":1797177600000,
         "courses":[{"name":"数学","room":"A","section":"1–2","day":1,"start":1,
                     "startTime":"08:00","endTime":"09:40","weeks":[1]}]}
        """.utf8)
        var schedule = try JSONDecoder().decode(CampusSchedule.self, from: data)
        let entry = try XCTUnwrap(CampusClock.day("2026-12-14"))
        XCTAssertEqual(schedule.lessons(on: entry).first?.period, "08:00–09:40")
        XCTAssertEqual(schedule.dataDate, Date(timeIntervalSince1970: 1_797_177_600))
        schedule.fetchedAt = nil
        XCTAssertNil(schedule.dataDate)
        XCTAssertEqual(schedule.lessons(on: entry).count, 1)
        XCTAssertTrue(schedule.exams.isEmpty)
        XCTAssertEqual(schedule.daily(at: entry, limit: 1, includeExams: true).items.first?.name, "数学")
    }

    func testExamOnlyAfterSemesterUsesBeijingDateAndExamBoundaries() throws {
        let data = Data("""
        {"state":"synced","semesterStart":"2026-09-07","maxWeek":16,"courses":[],
         "exams":[{"date":"2027-01-08","start":"09:00","end":"11:00","name":"高等数学","room":"A301","seat":"037"},
                  {"date":"2027-01-09","start":"14:00","end":"16:00","name":"物理","room":"","seat":""}]}
        """.utf8)
        let schedule = try JSONDecoder().decode(CampusSchedule.self, from: data)
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-07T16:00:00Z"))
        let before = midnight.addingTimeInterval(-1)
        XCTAssertTrue(schedule.exams(on: before).isEmpty)
        XCTAssertTrue(schedule.daily(at: before, limit: 2, includeExams: true).tomorrow)
        XCTAssertGreaterThan(schedule.week(on: midnight), schedule.maxWeek)
        let today = schedule.daily(at: midnight, limit: 2, includeExams: true)
        XCTAssertFalse(today.tomorrow)
        XCTAssertEqual(today.items.map(\.name), ["高等数学"])
        let exam = try XCTUnwrap(today.items.first)
        XCTAssertEqual(exam.room, "A301")
        XCTAssertEqual(exam.exam?.seat, "037")
        XCTAssertEqual(exam.period, "09:00–11:00")
        XCTAssertEqual(exam.countdown(at: midnight, renderedAt: midnight)?.label, "09:00 开考")
        let start = try XCTUnwrap(exam.start)
        XCTAssertEqual(exam.countdown(at: start, renderedAt: start)?.label, "11:00 结束")
        let end = try XCTUnwrap(exam.end)
        let tomorrow = schedule.daily(at: end, limit: 2, includeExams: true)
        XCTAssertTrue(tomorrow.tomorrow)
        XCTAssertEqual(tomorrow.items.map(\.name), ["物理"])
        XCTAssertFalse(schedule.daily(at: CampusClock.adding(1, to: midnight), limit: 2, includeExams: true).tomorrow)
    }

    func testDailyReservesSpaceForExamsAndReplacesThemOnRefresh() throws {
        func decode(_ exams: String) throws -> CampusSchedule {
            let data = Data("""
            {"semesterStart":"2027-01-04","maxWeek":18,
             "courses":[{"name":"英语","room":"A","section":"1–2","day":5,"start":1,
                         "startTime":"08:00","endTime":"09:40","weeks":[1]}],"exams":\(exams)}
            """.utf8)
            return try JSONDecoder().decode(CampusSchedule.self, from: data)
        }
        let day = try XCTUnwrap(CampusClock.day("2027-01-08"))
        var schedule = try decode("""
        [{"date":"2027-01-08","start":"15:00","end":"17:00","name":"物理"},
         {"date":false},
         {"date":"2027-01-08","start":"10:00","end":"12:00","name":"数学"}]
        """)
        XCTAssertEqual(schedule.daily(at: day, limit: 5, includeExams: true).items.map(\.name), ["英语", "数学", "物理"])
        let small = schedule.daily(at: day, limit: 1, includeExams: true)
        XCTAssertEqual(small.items.map(\.name), ["数学"])
        XCTAssertEqual(small.extraExams, 1)
        XCTAssertEqual(schedule.daily(at: day, limit: 2, includeExams: false).items.map(\.name), ["英语"])
        XCTAssertEqual(schedule.next(after: day)?.name, "英语")
        let noon = try XCTUnwrap(CampusClock.at("12:00", on: day))
        XCTAssertEqual(schedule.daily(at: noon, limit: 2, includeExams: true).items.map(\.name), ["物理"])
        schedule = try decode("[]")
        XCTAssertEqual(schedule.daily(at: day, limit: 2, includeExams: true).items.map(\.name), ["英语"])
        XCTAssertTrue(schedule.daily(at: noon, limit: 2, includeExams: true).items.isEmpty)
    }
}
