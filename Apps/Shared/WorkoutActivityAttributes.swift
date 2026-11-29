import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// Live Activity payload shared by the app and the widget extension.
/// All text arrives pre-localised from the app (the widget has no access to app settings).
struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        enum Phase: String, Codable, Hashable, Sendable { case exercise, rest, activity, paused }

        var phase: Phase
        /// Exercise (or warm-up) name, as the trainer wrote it.
        var title: String
        /// e.g. "Set 2/3 · 12–15 · TUT 1-0-2"
        var detail: String
        /// Label for the timer: "Rest" / "Total" / "Warm-up".
        var timerLabel: String
        /// Countdown target (rest end or warm-up target). nil → count up from `countUpFrom`.
        var countdownEnd: Date?
        var countdownStart: Date?
        /// Start reference for an up-counting total timer (already shifted for pauses).
        var countUpFrom: Date
        /// Static text shown while paused instead of a running timer.
        var pausedText: String?
        var progress: Double
        var progressText: String
    }

    var workoutName: String
    var isRTL: Bool
}
#endif
