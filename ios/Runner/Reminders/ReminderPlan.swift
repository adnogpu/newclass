import Foundation
import CryptoKit

typealias ReminderValues = [String: Any]

struct ReminderOptions {
    var values: ReminderValues = [
        "course": false, "minutes": 10, "changes": false, "live": false,
        "morningBriefing": false, "morningMinute": 420,
        "eveningBriefing": false, "eveningMinute": 1260,
        "power": false, "thresholds": [30, 15, 8], "forecast": false, "pickup": false
    ]

    init(_ settings: ReminderValues = [:]) { update(settings) }

    func enabled(_ key: String) -> Bool { values[key] as? Bool == true }
    func number(_ key: String) -> Int { values[key] as? Int ?? 0 }

    mutating func update(_ changes: ReminderValues) {
        for key in ["course", "changes", "power", "forecast", "pickup", "morningBriefing", "eveningBriefing"] {
            if let value = changes[key] as? Bool { values[key] = value }
        }
        for key in ["minutes", "morningMinute", "eveningMinute"] {
            let range = key == "minutes" ? 1...1440 : 0...1439
            if let value = changes[key] as? Int, range.contains(value) { values[key] = value }
        }
        if let levels = changes["thresholds"] as? [Int] {
            let valid = Set(levels.filter { (1...9999).contains($0) }).sorted(by: >)
            if !valid.isEmpty { values["thresholds"] = Array(valid.prefix(5)) }
        }
    }

    // Match Android's threshold crossings and once-per-day standalone advisory.
    func reading(_ input: ReminderValues, previous: ReminderValues) -> (state: ReminderValues, title: String?, body: String)? {
        guard enabled("power"), let raw = (input["degree"] as? NSNumber)?.doubleValue,
              raw.isFinite, let stamp = input["fetchedAt"] as? Int,
              stamp > (previous["fetchedAt"] as? Int ?? 0) else { return nil }
        let degree = (raw * 100).rounded() / 100
        guard degree.isFinite else { return nil }
        let old = previous["degree"] as? Double
        let levels = values["thresholds"] as? [Int] ?? []
        let crossed = levels.last { degree < Double($0) && (old ?? .infinity) >= Double($0) }
        let text = (input["advisory"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let warning = enabled("forecast") && !text.isEmpty
        let sent = warning && previous["forecastSent"] as? Bool == true
        let last = previous["lastForecastAt"] as? Int ?? 0
        let standalone = !sent && old != degree && (last == 0 || stamp - last >= 86_400_000)
        let advise = warning && (crossed != nil || standalone)
        let state: ReminderValues = ["degree": degree, "fetchedAt": stamp,
            "forecastSent": sent || advise, "lastForecastAt": advise ? stamp : last]
        let title = crossed.map { "宿舍电量低于 \($0) 度" } ?? (advise ? "宿舍用电提醒" : nil)
        let body = "学校最近返回 \(NSNumber(value: degree).stringValue) 度，读数可能延迟" + (advise ? "。\(text)" : "")
        return (state, title, body)
    }
}

struct ReminderEvent {
    static let prefix = "newclass.reminders."
    static let limit = 60  // Leave room for immediate notifications under the iOS limit of 64.
    let key: String
    let date: Date
    let title: String
    let body: String
    let uri: String
    var identifier: String { Self.prefix + key }
    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Pure snapshot planning. No network, notification center or Flutter engine is needed.
struct ReminderPlan {
    let now: Date
    let calendar: Calendar
    let options: ReminderOptions
    private let schedule: ReminderValues
    private let tasks: [ReminderValues]
    private let countdowns: [ReminderValues]
    private let power: ReminderValues
    private let weather: ReminderValues

    init(_ snapshots: [String: String], options: ReminderOptions, now: Date = Date(), zone: TimeZone = .current) {
        self.now = now
        self.options = options
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        calendar = local
        func parse(_ key: String) -> Any? {
            guard let raw = snapshots[key] else { return nil }
            return try? JSONSerialization.jsonObject(with: Data(raw.utf8))
        }
        schedule = parse("today_schedule_json") as? ReminderValues ?? [:]
        tasks = (parse("planner_tasks") as? [Any] ?? []).compactMap { $0 as? ReminderValues }
        countdowns = (parse("planner_countdowns") as? [Any] ?? []).compactMap { $0 as? ReminderValues }
        power = parse("electricity_json") as? ReminderValues ?? [:]
        weather = parse("weather") as? ReminderValues ?? [:]
    }

    private func day(_ date: Date, _ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: date) ?? date
    }

    private func ymd(_ date: Date) -> String {
        String(format: "%04d-%02d-%02d", calendar.component(.year, from: date),
               calendar.component(.month, from: date), calendar.component(.day, from: date))
    }

    private func parseDay(_ value: Any?) -> Date? {
        guard let raw = value as? String, raw.count == 10 else { return nil }
        let parts = raw.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              ymd(date) == raw else { return nil }
        return date
    }

    private func at(_ date: Date, _ minute: Int) -> Date? {
        calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date)
    }

    private func clock(_ date: Date) -> String {
        String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }

    private func monthDay(_ date: Date) -> String {
        "\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日"
    }

    private struct Task {
        let key: String
        let title: String
        let due: Date
    }

    private func taskEvents() -> [ReminderEvent] {
        var groups: [Date: [Task]] = [:]
        var seen = Set<String>()
        for row in tasks.reversed() {
            guard let id = row["id"] as? String, !id.isEmpty,
                  let title = row["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let due = row["due"] as? Int, let remind = row["remind"] as? Int,
                  let weekly = row["weekly"] as? Bool, row["done"] as? Bool != true,
                  remind > 0, due >= remind, due <= 253402300799999, due - remind < 604800000,
                  seen.insert(id).inserted else { continue }
            let original = Date(timeIntervalSince1970: Double(due) / 1000)
            let lead = Double(due - remind) / 1000
            // Preserve the deadline's local wall time across daylight-saving changes.
            let days = calendar.dateComponents([.day], from: original, to: now).day ?? 0
            let start = weekly ? max(0, days / 7 - 1) : 0
            for index in start...(weekly ? start + 10 : 0) {
                let deadline = day(original, index * 7)
                let fire = deadline.addingTimeInterval(-lead)
                let delay = now.timeIntervalSince(fire)
                guard delay < 300, now < deadline.addingTimeInterval(lead == 0 ? 60 : 0) else { continue }
                groups[fire, default: []].append(Task(key: id, title: title, due: deadline))
            }
        }
        return groups.map { fire, rows in
            let sorted = rows.sorted { ($0.due, $0.key) < ($1.due, $1.key) }
            let first = sorted[0]
            let title = rows.count == 1 ? first.title : "\(rows.count) 项待办提醒"
            let body = rows.count == 1 ? "\(monthDay(first.due)) \(clock(first.due)) 截止" : sorted.prefix(4).map(\.title).joined(separator: "、")
            let event = "\(Int((fire.timeIntervalSince1970 * 1000).rounded()))|" + sorted.map(\.key).joined(separator: "|")
            return ReminderEvent(key: "task." + ReminderEvent.digest(event), date: fire, title: title, body: body, uri: "newclass://tasks")
        }
    }

    private struct Lesson {
        let name: String
        let room: String
        let teacher: String
        let weekday: Int
        let start: Int
        let end: Int
        let minute: Int?
        let weeks: Set<Int>
        let section: String
        var subject: [String] { [name, room, teacher] }

        init?(_ row: ReminderValues) {
            guard let title = row["name"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let day = row["day"] as? Int, (1...7).contains(day),
                  let first = row["start"] as? Int, first > 0 else { return nil }
            name = title
            weekday = day
            room = row["room"] as? String ?? ""
            teacher = row["teacher"] as? String ?? ""
            start = first
            end = row["end"] as? Int ?? first
            guard end >= first else { return nil }
            weeks = Set(row["weeks"] as? [Int] ?? [])
            section = row["section"] as? String ?? ""
            let parts = (row["startTime"] as? String ?? "").split(separator: ":", omittingEmptySubsequences: false)
            if parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
               let hour = Int(parts[0]), let mins = Int(parts[1]), (0...23).contains(hour), (0...59).contains(mins) {
                minute = hour * 60 + mins
            } else { minute = nil }
        }
    }

    private func course(_ lesson: Lesson, date: Date, week: Int) -> ReminderEvent? {
        guard let minute = lesson.minute, let start = at(date, minute), start > now else { return nil }
        var link = URLComponents()
        link.scheme = "newclass"
        link.host = "schedule"
        let fields = [("semester", schedule["semester"] as? String ?? ""), ("date", ymd(date)),
                      ("week", String(week)), ("day", String(lesson.weekday)), ("start", String(lesson.start)),
                      ("end", String(lesson.end)), ("name", lesson.name), ("room", lesson.room), ("teacher", lesson.teacher)]
        link.queryItems = fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let uri = link.string?.replacingOccurrences(of: "+", with: "%2B") else { return nil }
        let fire = start.addingTimeInterval(-Double(options.number("minutes")) * 60)
        let detail = [clock(start), lesson.room, lesson.teacher].filter { !$0.isEmpty }.joined(separator: " · ")
        return ReminderEvent(key: "course." + ReminderEvent.digest(uri), date: fire, title: lesson.name, body: detail, uri: uri)
    }

    func events() -> [ReminderEvent] {
        var events = taskEvents()
        let today = calendar.startOfDay(for: now)
        let synced = schedule["state"] as? String == "synced"
        let semester = parseDay(schedule["semesterStart"])
        let monday = semester.map { day($0, -((calendar.component(.weekday, from: $0) + 5) % 7)) }
        let lessons = (schedule["courses"] as? [ReminderValues] ?? []).compactMap(Lesson.init).sorted {
            ($0.start, $0.minute ?? 1440, $0.name, $0.room) < ($1.start, $1.minute ?? 1440, $1.name, $1.room)
        }
        let maxWeek = min(100, schedule["maxWeek"] as? Int ?? 20)
        var byDay: [Date: [Lesson]] = [:]
        if synced, let monday = monday, !lessons.isEmpty, maxWeek > 0 {
            let days = calendar.dateComponents([.day], from: monday, to: today).day ?? 0
            let startWeek = max(1, days / 7 + 1)
            if startWeek <= maxWeek {
                for week in startWeek...min(maxWeek, startWeek + 10) {
                    var last: [Date: [[String]: Int]] = [:]
                    for lesson in lessons where lesson.weeks.isEmpty || lesson.weeks.contains(week) {
                        let date = day(monday, (week - 1) * 7 + lesson.weekday - 1)
                        guard date >= today else { continue }
                        byDay[date, default: []].append(lesson)
                        guard options.enabled("course"), lesson.minute != nil else { continue }
                        let previous = last[date]?[lesson.subject]
                        last[date, default: [:]][lesson.subject] = lesson.end
                        if previous == lesson.start - 1 { continue }
                        if let event = course(lesson, date: date, week: week) { events.append(event) }
                    }
                }
            }
        }
        for slot in ["morning", "evening"] where options.enabled(slot + "Briefing") {
            let morning = slot == "morning"
            for offset in 0..<14 {
                let date = day(today, offset)
                guard let fire = at(date, options.number(slot + "Minute")), fire > now else { continue }
                let target = morning ? date : day(date, 1)
                let body = briefing(at: fire, target: target, morning: morning, lessons: byDay[target] ?? [], synced: synced && monday != nil)
                events.append(ReminderEvent(key: "briefing.\(slot).\(ymd(date))", date: fire,
                                            title: morning ? "早间简报" : "晚间简报", body: body, uri: "newclass://schedule"))
            }
        }
        var seen = Set<String>()
        return Array(events.sorted { ($0.date, $0.key) < ($1.date, $1.key) }
            .filter { seen.insert($0.key).inserted }.prefix(ReminderEvent.limit))
    }

    private func briefing(at fire: Date, target: Date, morning: Bool, lessons: [Lesson], synced: Bool) -> String {
        let label = morning ? "今日" : "明日"
        var lines: [String] = []
        if !synced { lines.append("课表未同步") }
        else if let first = lessons.first {
            let fallback = first.section.isEmpty ? "第\(first.start)节" : first.section
            let time = first.minute.flatMap { at(target, $0) }.map(clock) ?? fallback
            lines.append("\(label)\(lessons.count) 节课 · 首课 \(time) \(first.name.prefix(32)) \(first.room.prefix(24))")
        } else { lines.append(label + "无课") }
        if let forecast = forecast(at: fire, target: target) { lines.append(forecast) }
        let until = day(target, 1)
        var late = 0
        var upcoming: [(Date, String)] = []
        for row in tasks {
            guard let stamp = row["due"] as? Int, stamp > 0, row["done"] as? Bool != true,
                  let title = row["title"] as? String, !title.isEmpty else { continue }
            let due = Date(timeIntervalSince1970: Double(stamp) / 1000)
            guard due < until else { continue }
            if due <= fire { late += 1 } else { upcoming.append((due, title)) }
        }
        if late > 0 { lines.append("\(late) 项已逾期") }
        if let next = upcoming.min(by: { $0.0 < $1.0 }) {
            lines.append("\(upcoming.count) 项待办 · \(next.1.prefix(28)) \(monthDay(next.0)) \(clock(next.0)) 截止")
        }
        var nearest: (Date, String)?
        for row in countdowns {
            guard let date = parseDay(row["date"]), let title = row["title"] as? String, !title.isEmpty else { continue }
            let end = parseDay(row["end"]) ?? date
            if end >= date && end >= target && date < (nearest?.0 ?? .distantFuture) {
                nearest = (date, title + (row["tentative"] as? Bool == true ? "（暂定）" : ""))
            }
        }
        if let (date, title) = nearest {
            let detail = date < target ? "进行中" : date == target ? label : monthDay(date)
            lines.append("\(title.prefix(42)) · \(detail)")
        }
        if let value = power["degree"] as? String, Double(value)?.isFinite == true,
           let stamp = power["fetchedAt"] as? Int, stamp > 0 {
            let read = Date(timeIntervalSince1970: Double(stamp) / 1000)
            if read <= now { lines.append("电量缓存 \(value) 度 · \(monthDay(read)) \(clock(read))") }
        }
        return lines.joined(separator: "\n")
    }

    private func forecast(at fire: Date, target: Date) -> String? {
        // Never project today's cached observations into a later, stale briefing.
        func timestamp(_ value: Any?) -> Date? {
            guard let text = value as? String, text.count >= 16, let date = parseDay(String(text.prefix(10))) else { return nil }
            let time = text.dropFirst(11).prefix(5).split(separator: ":")
            guard time.count == 2, let h = Int(time[0]), let m = Int(time[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
            return at(date, h * 60 + m)
        }
        guard let fetched = timestamp(weather["fetchedAt"]), fetched <= now, fire.timeIntervalSince(fetched) < 3600,
              let data = weather["data"] as? ReminderValues, data["utc_offset_seconds"] as? Int == 28800,
              let current = data["current"] as? ReminderValues, let observed = timestamp(current["time"]),
              observed <= now, fire.timeIntervalSince(observed) < 4500, calendar.isDate(observed, inSameDayAs: fire),
              let daily = data["daily"] as? ReminderValues, let dates = daily["time"] as? [String],
              let index = dates.firstIndex(of: ymd(target)) else { return nil }
        func number(_ key: String) -> Double? {
            guard let list = daily[key] as? [Any], list.indices.contains(index) else { return nil }
            return (list[index] as? NSNumber)?.doubleValue
        }
        guard let low = number("temperature_2m_min"), let high = number("temperature_2m_max"),
              low >= -90, high <= 65, low <= high else { return nil }
        let tip: String
        switch number("weather_code") ?? -1 {
        case 95, 96, 99: tip = "留意雷雨"
        case 56, 57, 66, 67, 71, 73, 75, 77, 85, 86: tip = "注意防滑保暖"
        case 45, 48: tip = "有雾，提前出门"
        case 51, 53, 55, 61, 63, 65, 80, 81, 82: tip = "记得带伞"
        default:
            let rain = number("precipitation_probability_max") ?? -1
            tip = (50...100).contains(rain) ? "记得带伞" : high >= 30 ? "注意防晒补水" : low <= 10 ? "出门多穿一层" : "留意天气变化"
        }
        return "\(Int(low.rounded()))°–\(Int(high.rounded()))° · \(tip) · Open-Meteo"
    }
}
