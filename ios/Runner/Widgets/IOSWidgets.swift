import ActivityKit
import Flutter
import UIKit
import WidgetKit

@MainActor
final class IOSWidgets {
    private let channel: FlutterMethodChannel
    private let publish: (String, String) -> Void
    private let liveKey = "widget.courseActivity.enabled"
    private var timer: Timer?
    private var reload: DispatchWorkItem?
    private var updating = false
    private var needsUpdate = false

    init(messenger: FlutterBinaryMessenger, publish: @escaping (String, String) -> Void) {
        self.publish = publish
        channel = FlutterMethodChannel(name: "newclass/iosWidgets", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, reply in
            guard let self else { reply(FlutterMethodNotImplemented); return }
            switch call.method {
            case "publish":
                guard let args = call.arguments as? [String: Any],
                      let key = args["key"] as? String, let data = args["data"] as? String else {
                    reply(FlutterError(code: "invalid", message: "缺少组件数据", details: nil))
                    return
                }
                self.publish(key, data)
                self.store(key: key, data: data)
                reply(nil)
            case "status":
                reply(self.status())
            case "setLive":
                if let enabled = call.arguments as? Bool, self.available {
                    UserDefaults.standard.set(enabled, forKey: self.liveKey)
                    self.resume()
                }
                reply(self.status())
            default:
                reply(FlutterMethodNotImplemented)
            }
        }
    }

    private var available: Bool { IOSGroup.container != nil }
    private var enabled: Bool { UserDefaults.standard.bool(forKey: liveKey) }

    private func status() -> [String: Bool] {
        var result = ["available": available, "enabled": enabled, "supported": false, "authorized": false]
        if #available(iOS 16.1, *), available {
            result["supported"] = true
            result["authorized"] = ActivityAuthorizationInfo().areActivitiesEnabled
        }
        return result
    }

    private func store(key: String, data: String) {
        // Keep the original weather cache key in the callback, but use one
        // stable file name across cache schema versions in the extension.
        let projection = key.contains("weather") ? CampusProjection.weather : CampusProjection(rawValue: key)
        guard let projection, let url = projection.file else { return }
        let bytes = Data(data.utf8)
        guard (try? Data(contentsOf: url)) != bytes else { return }
        do {
            try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // A failed account reset must not leave the previous projection on screen.
            try? FileManager.default.removeItem(at: url)
        }
        reload?.cancel()
        if UIApplication.shared.applicationState == .active {
            let work = DispatchWorkItem { WidgetCenter.shared.reloadAllTimelines() }
            reload = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        } else {
            // Submit before the background task completes and iOS suspends the engine.
            reload = nil
            WidgetCenter.shared.reloadAllTimelines()
        }
        if projection == .schedule { resume() }
    }

    func resume() {
        guard #available(iOS 16.1, *), available else { return }
        timer?.invalidate()
        timer = nil
        needsUpdate = true
        guard !updating else { return }
        updating = true
        Task { @MainActor in
            while needsUpdate {
                needsUpdate = false
                await updateActivity()
            }
            updating = false
        }
    }

    @available(iOS 16.1, *)
    private func updateActivity() async {
        let existing = Activity<CourseActivity>.activities
        let now = Date()
        var state: CourseActivity.ContentState?
        if enabled, ActivityAuthorizationInfo().areActivitiesEnabled,
           let schedule = CampusProjection.schedule.read(CampusSchedule.self) {
            let candidates = schedule.lessons(on: now) + schedule.lessons(on: CampusClock.adding(1, to: now))
            var boundary = CampusClock.adding(1, to: CampusClock.calendar.startOfDay(for: now))
            for lesson in candidates {
                guard let start = lesson.start, let end = lesson.end, end > now else { continue }
                let opens = start.addingTimeInterval(-15 * 60)
                if opens > now {
                    boundary = min(boundary, opens)
                } else if state == nil {
                    state = CourseActivity.ContentState(name: String(lesson.name.prefix(90)),
                                                       room: String(lesson.room.prefix(80)), start: start, end: end)
                    boundary = min(boundary, end)
                }
            }
            timer = Timer.scheduledTimer(withTimeInterval: max(1, boundary.timeIntervalSinceNow), repeats: false) {
                [weak self] _ in
                Task { @MainActor in self?.resume() }
            }
        }

        let kept = state == nil ? nil : existing.first
        for activity in existing where activity.id != kept?.id {
            await activity.end(using: nil, dismissalPolicy: .immediate)
        }
        guard let state, !needsUpdate else { return }
        if #available(iOS 16.2, *) {
            let content = ActivityContent(state: state, staleDate: state.end)
            if let kept {
                if kept.content.state != state { await kept.update(content) }
            } else if UIApplication.shared.applicationState == .active {
                _ = try? Activity.request(attributes: CourseActivity(), content: content, pushType: nil)
            }
        } else if let kept {
            if kept.contentState != state { await kept.update(using: state) }
        } else if UIApplication.shared.applicationState == .active {
            _ = try? Activity.request(attributes: CourseActivity(), contentState: state, pushType: nil)
        }
    }
}
