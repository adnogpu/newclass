import ActivityKit
import SwiftUI
import WidgetKit

@available(iOSApplicationExtension 16.1, *)
struct LiveCourse: Widget {
    private let destination = URL(string: "newclass://schedule")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CourseActivity.self) { context in
            let state = context.state
            HStack(spacing: 12) {
                Image(systemName: "book.fill").font(.title2).foregroundColor(.teal)
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.name).font(.headline).lineLimit(1)
                    Text(detail(state)).font(.caption).lineLimit(2)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing) {
                    Text("距下课").font(.caption)
                    countdown(state).font(.headline)
                }.frame(width: 86, alignment: .trailing)
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.85))
            .foregroundColor(.white)
            .widgetURL(destination)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("课程", systemImage: "book.fill").foregroundColor(.mint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 4) {
                        Text("距下课").font(.caption)
                        countdown(state).frame(width: 78)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.name).font(.headline).lineLimit(1)
                        Text(detail(state)).font(.caption).foregroundColor(.secondary).lineLimit(2)
                        ProgressView(timerInterval: state.start...state.end, countsDown: false)
                            .labelsHidden().tint(.mint)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "book.fill").foregroundColor(.mint)
            } compactTrailing: {
                countdown(state).font(.caption2).frame(width: 54)
            } minimal: {
                Image(systemName: "book.fill").foregroundColor(.mint)
            }
            .widgetURL(destination)
            .keylineTint(.mint)
        }
    }

    private func detail(_ state: CourseActivity.ContentState) -> String {
        let period = CampusClock.time(state.start) + "–" + CampusClock.time(state.end)
        return state.room.isEmpty ? period : period + " · " + state.room
    }

    private func countdown(_ state: CourseActivity.ContentState) -> some View {
        // A bounded timer stays at zero if the app is suspended at class end.
        Text(timerInterval: state.start.addingTimeInterval(-900)...state.end, countsDown: true)
            .monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.7)
    }
}
