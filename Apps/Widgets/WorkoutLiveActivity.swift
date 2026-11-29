import ActivityKit
import SwiftUI
import WidgetKit

@main
struct GymWidgetsBundle: WidgetBundle {
    var body: some Widget {
        WorkoutLiveActivity()
    }
}

/// Lock Screen / Dynamic Island view of the running workout. Countdowns are rendered by the system
/// from dates, so they keep ticking while the app is suspended.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreenView(state: context.state, attributes: context.attributes)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.title).font(.headline).lineLimit(2)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TimerText(state: context.state).font(.title2.bold()).foregroundStyle(phaseColor(context.state))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.detail).font(.caption).foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: icon(context.state)).foregroundStyle(phaseColor(context.state))
            } compactTrailing: {
                TimerText(state: context.state).frame(maxWidth: 52).foregroundStyle(phaseColor(context.state))
            } minimal: {
                Image(systemName: icon(context.state)).foregroundStyle(phaseColor(context.state))
            }
        }
    }
}

private let lime = Color(red: 0.776, green: 1.0, blue: 0.282)
private let restBlue = Color(red: 0.35, green: 0.70, blue: 1.0)
private let warmOrange = Color(red: 1.0, green: 0.62, blue: 0.25)

private func phaseColor(_ s: WorkoutActivityAttributes.ContentState) -> Color {
    switch s.phase {
    case .rest: restBlue
    case .activity: warmOrange
    case .paused: .gray
    case .exercise: lime
    }
}

private func icon(_ s: WorkoutActivityAttributes.ContentState) -> String {
    switch s.phase {
    case .rest: "timer"
    case .activity: "figure.walk"
    case .paused: "pause.fill"
    case .exercise: "figure.strengthtraining.traditional"
    }
}

struct TimerText: View {
    let state: WorkoutActivityAttributes.ContentState
    var body: some View {
        Group {
            if let paused = state.pausedText {
                Text(paused)
            } else if let end = state.countdownEnd, let start = state.countdownStart, end > start {
                Text(timerInterval: start...end, countsDown: true)
            } else {
                Text(timerInterval: state.countUpFrom...Date.distantFuture, countsDown: false)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct LockScreenView: View {
    let state: WorkoutActivityAttributes.ContentState
    let attributes: WorkoutActivityAttributes

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.title).font(.headline).foregroundStyle(.white).lineLimit(2)
                    Text(state.detail).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(state.timerLabel).font(.caption.weight(.semibold)).foregroundStyle(phaseColor(state))
                    TimerText(state: state)
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(minWidth: 110, alignment: .trailing)
                }
            }
            if let end = state.countdownEnd, let start = state.countdownStart, end > start, state.pausedText == nil {
                ProgressView(timerInterval: start...end, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(phaseColor(state))
            } else {
                ProgressView(value: state.progress).tint(lime)
            }
            HStack {
                Text(attributes.workoutName).lineLimit(1)
                Spacer()
                Text(state.progressText)
            }
            .font(.caption2).foregroundStyle(.white.opacity(0.6))
        }
        .padding(16)
        .environment(\.layoutDirection, attributes.isRTL ? .rightToLeft : .leftToRight)
    }
}
