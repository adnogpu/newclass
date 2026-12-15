import BackgroundTasks
import Flutter
import UIKit
import UserNotifications
import WidgetKit

/// All engines use the same main-queue state. The notification center owns delivery
/// when the process is asleep. Neither a widget extension nor a timer is required.
final class IOSReminders {
    private static let defaults = UserDefaults.standard
    private static let prefix = ReminderEvent.prefix
    private static let center = UNUserNotificationCenter.current()
    private static var options = ReminderOptions(defaults.dictionary(forKey: prefix + "options") ?? [:])
    private static var snapshots = defaults.dictionary(forKey: prefix + "snapshots") as? [String: String] ?? [:]
    private static var armed = defaults.dictionary(forKey: prefix + "armed") as? [String: Double] ?? [:]
    private static var generation = 0
    private static var planning = false
    private static var dirty = false
    private static var completions: [() -> Void] = []
    private static weak var foreground: IOSReminders?
    private let channel: FlutterMethodChannel
    private let owner = UUID()
    private var ready = false
    private var widgets: IOSWidgets?

    init(messenger: FlutterBinaryMessenger, headless: Bool = false) {
        channel = FlutterMethodChannel(name: "newclass/background", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self = self else { result(FlutterMethodNotImplemented); return }
            self.background(call, result: result)
        }
        if headless {
            DispatchQueue.main.async { [weak self] in
                self?.widgets = IOSWidgets(messenger: messenger, publish: { [weak self] key, data in
                    self?.publish(key: key, data: data)
                })
            }
        } else { Self.foreground = self }
    }

    deinit {
        let id = owner
        DispatchQueue.main.async { IOSReminders.release(id, detach: true) }
    }

    private static var holder: UUID?
    private static var waiting: [(UUID, FlutterResult)] = []
    private static func release(_ id: UUID, detach: Bool = false) {
        if detach { waiting.removeAll { $0.0 == id } }
        guard holder == id else { return }
        holder = nil
        if !waiting.isEmpty {
            let next = waiting.removeFirst()
            holder = next.0
            next.1(true)
        }
    }

    func publish(key: String, data: String) {
        let name: String
        switch key {
        case "planner_tasks", "planner_countdowns", "today_schedule_json", "electricity_json": name = key
        default:
            guard let json = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? ReminderValues,
                  let value = json["data"] as? ReminderValues, value["daily"] != nil else { return }
            name = "weather"
        }
        guard Self.snapshots[name] != data else { return }
        Self.snapshots[name] = data
        Self.defaults.set(Self.snapshots, forKey: Self.prefix + "snapshots")
        Self.refresh()
    }

    func resume() {
        Self.refresh()
        Self.submit()
        if ready { channel.invokeMethod("resume", arguments: nil) }
    }

    private static func access(_ done: @escaping (Bool, Bool) -> Void) {
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            let granted = status == .authorized || status == .provisional || status == .ephemeral
            let visible = settings.notificationCenterSetting == .enabled || settings.alertSetting == .enabled || settings.lockScreenSetting == .enabled
            DispatchQueue.main.async { done(granted, granted && visible) }
        }
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
        switch call.method {
        case "requestNotifications":
            Self.center.requestAuthorization(options: [.alert]) { granted, _ in
                DispatchQueue.main.async {
                    Self.refresh()
                    result(granted)
                }
            }
        case "requestStartupPermissions":
            // Notification consent belongs to the individual opt-in action.
            Self.refresh()
            result(true)
        case "notificationSettings", "openNotificationSettings", "openDiagnosticSettings", "openAppSettings":
            let target = (call.arguments as? ReminderValues)?["target"] as? String
            var url = UIApplication.openSettingsURLString
            if #available(iOS 16.0, *), target == "notifications" || call.method == "notificationSettings" || call.method == "openNotificationSettings" {
                url = UIApplication.openNotificationSettingsURLString
            }
            guard let destination = URL(string: url) else { result(false); return true }
            UIApplication.shared.open(destination, options: [:]) { result($0) }
        case "backgroundDiagnostics": Self.status(result, diagnostics: true)
        default: return false
        }
        return true
    }

    private static func status(_ result: @escaping FlutterResult, diagnostics: Bool = false) {
        access { permission, enabled in
            center.getPendingNotificationRequests { requests in
                DispatchQueue.main.async {
                    let pending = requests.filter { $0.identifier.hasPrefix(prefix) }
                    var value = options.values
                    value["permission"] = permission
                    value["enabled"] = enabled
                    value["canNotify"] = enabled
                    value["channelSilent"] = true
                    value["taskReminders"] = pending.contains { $0.identifier.hasPrefix(prefix + "task.") }
                    value["pending"] = pending.count
                    guard diagnostics else { result(value); return }
                    value["powerSaver"] = ProcessInfo.processInfo.isLowPowerModeEnabled
                    value["backgroundRefresh"] = UIApplication.shared.backgroundRefreshStatus == .available
                    value["lastResult"] = defaults.string(forKey: prefix + "lastResult")
                    let snapshot = value
                    BGTaskScheduler.shared.getPendingTaskRequests { requests in
                        DispatchQueue.main.async {
                            var report = snapshot
                            let next = requests.first { $0.identifier == taskID }
                            report["workState"] = activeTask != nil ? "RUNNING" : next == nil ? "INACTIVE" : "ENQUEUED"
                            if let at = next?.earliestBeginDate { report["nextAt"] = Int(at.timeIntervalSince1970 * 1000) }
                            result(report)
                        }
                    }
                }
            }
        }
    }

    private func background(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? ReminderValues ?? [:]
        switch call.method {
        case "acquire":
            if Self.holder == nil { Self.holder = owner; result(true) }
            else { Self.waiting.append((owner, result)) }
        case "release": Self.release(owner); result(nil)
        case "ready":
            ready = true
            Self.submit()
            result(true)
            if let task = Self.activeTask { Self.run(task, using: self) }
            else if self === Self.foreground { resume() }
        case "pickupWake":
            if let millis = call.arguments as? Int, millis > 0 {
                Self.pickupDate = Date(timeIntervalSince1970: Double(millis) / 1000)
            } else { Self.pickupDate = nil }
            Self.submit()
            result(true)
        case "state": Self.status(result)
        case "configure":
            let old = Self.options
            Self.options.update(args)
            Self.defaults.set(Self.options.values, forKey: Self.prefix + "options")
            for key in ["changes", "pickup", "power", "course", "morningBriefing", "eveningBriefing"] where old.enabled(key) && !Self.options.enabled(key) {
                if key == "power" { Self.clearPower() }
                else if key.hasSuffix("Briefing") { Self.cancel("briefing." + String(key.dropLast(8)) + ".") }
                else { Self.cancel(key) }
                if key == "pickup" { Self.pickupDate = nil; Self.submit() }
            }
            Self.refresh { Self.status(result) }
        case "schedule", "tasks": Self.refresh { result(true) }
        case "weatherDemand":
            let briefing = Self.options.enabled("morningBriefing") || Self.options.enabled("eveningBriefing")
            WidgetCenter.shared.getCurrentConfigurations { response in
                let widget = (try? response.get())?.contains { $0.kind == "newclass.weather" || $0.kind == "newclass.combined" } ?? false
                DispatchQueue.main.async { result(["widget": widget, "briefing": briefing]) }
            }
        case "changes":
            guard let count = call.arguments as? Int, count > 0 else { result(false); return }
            Self.post("changes", title: "课表有 \(count) 处变动", body: "点击查看课程变动详情", target: "changes", result: result)
        case "pickup": Self.post("pickup", title: "外卖已入柜", body: "点击查看取餐信息", target: "pickup", result: result)
        case "power": Self.power(args, result: result)
        case "clearPower": Self.clearPower(); result(true)
        case "reset":
            Self.generation += 1
            Self.snapshots = [:]
            Self.armed = [:]
            Self.pickupDate = nil
            for key in ["snapshots", "armed", "readings"] { Self.defaults.removeObject(forKey: Self.prefix + key) }
            Self.cancel("")
            Self.submit()
            Self.refresh { result(true) }
        default: result(FlutterMethodNotImplemented)
        }
    }

    private static func power(_ input: ReminderValues, result: @escaping FlutterResult) {
        guard let room = input["roomKey"] as? String, !room.isEmpty else { result(false); return }
        let id = ReminderEvent.digest(room)
        let key = prefix + "readings"
        var records = defaults.dictionary(forKey: key) as? [String: ReminderValues] ?? [:]
        let old = records[id] ?? [:]
        guard let update = options.reading(input, previous: old) else { result(false); return }
        records[id] = update.state
        defaults.set(records, forKey: key)
        guard let title = update.title else {
            if let before = old["degree"] as? Double, let degree = update.state["degree"] as? Double, degree > before { cancel("power." + id) }
            result(false)
            return
        }
        post("power", suffix: "." + id, title: title, body: update.body, target: "electricity", result: result)
    }

    private static func clearPower() {
        defaults.removeObject(forKey: prefix + "readings")
        cancel("power.")
    }

    static func content(title: String, body: String, uri: String) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = nil
        content.interruptionLevel = .passive
        content.userInfo = ["uri": uri]
        return content
    }

    private static func post(_ key: String, suffix: String = "", title: String, body: String,
                             target: String, result: @escaping FlutterResult) {
        let token = generation
        access { _, allowed in
            guard allowed, token == generation, options.enabled(key) else { result(false); return }
            let message = content(title: title, body: body, uri: "newclass://" + target)
            let id = prefix + key + suffix
            center.add(UNNotificationRequest(identifier: id, content: message, trigger: nil)) { error in
                DispatchQueue.main.async {
                    let valid = generation == token && options.enabled(key)
                    if !valid { center.removeDeliveredNotifications(withIdentifiers: [id]) }
                    result(error == nil && valid)
                }
            }
        }
    }

    private static func cancel(_ key: String) {
        let category = prefix + key
        center.getPendingNotificationRequests { items in
            let ids = items.map(\.identifier).filter { $0.hasPrefix(category) }
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
        center.getDeliveredNotifications { items in
            let ids = items.map { $0.request.identifier }.filter { $0.hasPrefix(category) }
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    /// Serialize reconciliation across projections, settings and both engines. A
    /// completed background task must not tear down Flutter between pending adds.
    private static func refresh(_ completion: (() -> Void)? = nil) {
        if let completion = completion { completions.append(completion) }
        if planning { dirty = true; return }
        planning = true
        access { _, enabled in
            let plan = ReminderPlan(snapshots, options: options)
            DispatchQueue.global(qos: .utility).async {
                let events = enabled ? plan.events() : []
                center.getPendingNotificationRequests { pending in
                    DispatchQueue.main.async {
                        guard !dirty else { finishPlanning(); return }
                        apply(events, pending: pending)
                    }
                }
            }
        }
    }

    private static func apply(_ events: [ReminderEvent], pending: [UNNotificationRequest]) {
        let now = Date()
        let active = Set(events.map(\.identifier))
        let previous = pending.filter { $0.identifier.hasPrefix(prefix) }
        let obsolete = previous.filter { !active.contains($0.identifier) }.map(\.identifier)
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: obsolete) }
        let daily = prefix + "briefing."
        let dayStart = Calendar.current.startOfDay(for: now)
        center.getDeliveredNotifications { items in
            let expired = items.filter { item in
                let id = item.request.identifier
                if id.hasPrefix(daily) { return item.date < dayStart }
                if id.hasPrefix(prefix + "task.") || id.hasPrefix(prefix + "course.") { return !active.contains(id) }
                return false
            }.map { $0.request.identifier }
            if !expired.isEmpty { center.removeDeliveredNotifications(withIdentifiers: expired) }
        }
        armed = armed.filter { $0.value >= dayStart.addingTimeInterval(-86400).timeIntervalSince1970 && ($0.value <= now.timeIntervalSince1970 || active.contains($0.key)) }
        let group = DispatchGroup()
        let token = generation
        for event in events {
            let id = event.identifier
            let stamp = event.date.timeIntervalSince1970
            // The system already owned delivery. Reopening the app in the same
            // reminder window, even after a dismissal, must not post it again.
            if let last = armed[id], last <= now.timeIntervalSince1970 { continue }
            let trigger: UNNotificationTrigger?
            if event.date > now {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = .current
                let parts = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: event.date)
                trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                if let old = previous.first(where: { $0.identifier == id }),
                   let prior = old.trigger as? UNCalendarNotificationTrigger,
                   prior.dateComponents == parts, old.content.title == event.title, old.content.body == event.body,
                   old.content.sound == nil, old.content.interruptionLevel == .passive {
                    armed[id] = stamp
                    continue
                }
            } else { trigger = nil }
            let message = content(title: event.title, body: event.body, uri: event.uri)
            group.enter()
            center.add(UNNotificationRequest(identifier: id, content: message, trigger: trigger)) { error in
                DispatchQueue.main.async {
                    if error == nil && generation == token { armed[id] = stamp }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            defaults.set(armed, forKey: prefix + "armed")
            finishPlanning()
        }
    }

    private static func finishPlanning() {
        planning = false
        if dirty { dirty = false; refresh(); return }
        let callbacks = completions
        completions = []
        callbacks.forEach { $0() }
    }

    private static let taskID = "com.adnogpu.newclass.refresh"
    private static var registered = false
    private static var activeTask: BGTask?
    private static var engine: FlutterEngine?
    private static var worker: IOSReminders?
    private static var running = false
    private static var periodicDue = false
    private static var pickupDate: Date? {
        get { defaults.object(forKey: prefix + "pickupDate") as? Date }
        set { defaults.set(newValue, forKey: prefix + "pickupDate") }
    }

    static func registerBackground() {
        guard !registered else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: .main) { task in
            guard activeTask == nil else { task.setTaskCompleted(success: false); return }
            activeTask = task
            task.expirationHandler = { [weak task] in
                DispatchQueue.main.async { if let task = task { finish(task, outcome: "expired") } }
            }
            let periodicKey = prefix + "periodicDate"
            periodicDue = (defaults.object(forKey: periodicKey) as? Date ?? .distantPast) <= Date()
            if periodicDue { defaults.removeObject(forKey: periodicKey) }
            pickupDate = nil
            submit()
            // Replenish the native queue even if Flutter or secure storage is unavailable.
            refresh()
            if let main = foreground, main.ready { run(task, using: main) }
            else { startWorker(task) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak task] in
                if let task = task { finish(task, outcome: "expired") }
            }
        }
    }

    private static func submit() {
        guard registered else { return }
        let key = prefix + "periodicDate"
        let now = Date()
        let periodic = defaults.object(forKey: key) as? Date ?? now.addingTimeInterval(10800)
        defaults.set(periodic, forKey: key)
        let next = min(periodic, pickupDate ?? .distantFuture)
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = max(now, next)
        do { try BGTaskScheduler.shared.submit(request) }
        catch { defaults.set("unavailable", forKey: prefix + "lastResult") }
    }

    private static func startWorker(_ task: BGTask) {
        guard task === activeTask, engine == nil else { return }
        let instance = FlutterEngine(name: "newclass.refresh", project: nil, allowHeadlessExecution: true)
        engine = instance
        guard instance.run(withEntrypoint: "iosBackgroundRefresh", libraryURI: "package:newclass/core/background/background_tasks_io.dart") else {
            finish(task, outcome: "unavailable")
            return
        }
        GeneratedPluginRegistrant.register(with: instance)
        worker = IOSReminders(messenger: instance.binaryMessenger, headless: true)
    }

    private static func run(_ task: BGTask, using bridge: IOSReminders) {
        guard activeTask === task, !running else { return }
        running = true
        let main = bridge === foreground
        bridge.channel.invokeMethod("refresh", arguments: periodicDue) { [weak task] response in
            guard let task = task, activeTask === task else { return }
            if main && (response == nil || response is FlutterError || (response as AnyObject) === FlutterMethodNotImplemented) {
                running = false
                if let worker = worker, worker.ready { run(task, using: worker) }
                else { startWorker(task) }
                return
            }
            refresh { finish(task, outcome: response as? Bool == true ? "success" : "failed") }
        }
    }

    private static func finish(_ task: BGTask, outcome: String) {
        guard activeTask === task else { return }
        activeTask = nil
        running = false
        task.expirationHandler = nil
        defaults.set(outcome, forKey: prefix + "lastResult")
        if let holder = worker { release(holder.owner, detach: true) }
        worker = nil
        engine?.destroyContext()
        engine = nil
        task.setTaskCompleted(success: outcome == "success")
    }
}
