import ActivityKit
import Foundation
import GymDomain
import GymCore

/// Mirrors the active workout onto the Lock Screen. Updated from the app on every change;
/// countdowns are date-based so they keep running while the app is suspended.
@MainActor
enum LiveActivityController {
    private static var current: ActivityKit.Activity<WorkoutActivityAttributes>? {
        ActivityKit.Activity<WorkoutActivityAttributes>.activities.first
    }

    static func update(_ model: ActiveWorkoutModel) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = contentState(model)
        let content = ActivityContent(state: state, staleDate: state.countdownEnd)
        if current != nil {
            Task.detached {
                for activity in ActivityKit.Activity<WorkoutActivityAttributes>.activities { await activity.update(content) }
            }
        } else {
            let attributes = WorkoutActivityAttributes(workoutName: model.session.daySnapshot.name,
                                                       isRTL: model.settings.isRTL)
            _ = try? ActivityKit.Activity.request(attributes: attributes, content: content, pushType: nil)
        }
    }

    static func end() {
        Task.detached {
            for activity in ActivityKit.Activity<WorkoutActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private static func contentState(_ model: ActiveWorkoutModel) -> WorkoutActivityAttributes.ContentState {
        let s = model.settings
        let now = model.now
        let state = model.state
        let total = state.totalSeconds(now: now)
        let progress = state.progress
        var phase: WorkoutActivityAttributes.ContentState.Phase = .exercise
        var label = s.t("Total")
        var end: Date?
        var start: Date?

        if let rest = state.currentRest(now: now), let restEnd = rest.endsAt {
            phase = .rest
            label = s.t("Rest")
            end = restEnd
            start = restEnd.addingTimeInterval(-TimeInterval(rest.totalSeconds))
        } else if let activity = state.runningActivity(now: now) {
            phase = .activity
            label = model.currentStep?.isActivity == true ? s.t("Warm-up / cardio") : s.t("Time")
            if let reached = activity.targetReachedAt, let target = activity.targetSeconds {
                end = reached
                start = reached.addingTimeInterval(-TimeInterval(target))
            }
        }
        if state.status == .paused { phase = .paused; label = s.t("Paused") }

        let step = model.currentStep
        let title: String
        var detail = ""
        if let step, let activity = step.activity {
            title = activity.title.resolved(s.language)
            detail = activity.duration.map { s.durationRangeText($0) } ?? ""
        } else if let step {
            let pe = model.plannedExercise(step.ref.plannedExerciseID)
            title = s.displayName(pe, model.exercise(step.exerciseID))
            let pos = model.setPosition(step)
            detail = [s.t("Set %@", "\(s.num(pos.index))/\(s.num(pos.total))"),
                      s.repTargetText(step.plannedSet.target),
                      pe?.tempo.map { "TUT " + s.tempoShort($0) }]
                .compactMap { $0 }.joined(separator: " · ")
        } else {
            title = s.t("All sets done")
        }

        return .init(
            phase: phase, title: title, detail: detail, timerLabel: label,
            countdownEnd: end, countdownStart: start,
            countUpFrom: now.wall.addingTimeInterval(-total),
            pausedText: state.status == .paused ? s.calendar.duration(total) : nil,
            progress: progress.fraction,
            progressText: s.t("%@/%@ sets", s.num(progress.setsCompleted), s.num(progress.setsTotal)))
    }
}
