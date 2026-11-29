import SwiftUI
import GymDomain
import GymCore

struct TodayView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    @State private var plan: WorkoutPlan?
    @State private var nextDay: PlanDay?
    @State private var exercises: [UUID: Exercise] = [:]
    @State private var monthCount = 0
    @State private var weekCount = 0
    @State private var lastSession: WorkoutSession?
    @State private var bodyWeight: BodyWeightEntry?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Text(verbatim: s.calendar.weekdayDayMonth(.now))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let workout = app.activeWorkout {
                        resumeCard(workout)
                    } else if let plan, let day = nextDay {
                        nextWorkoutCard(plan: plan, day: day)
                    } else {
                        Card {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(verbatim: s.t("No active plan")).font(.title3.bold())
                                Text(verbatim: s.t("Create or import your trainer's plan in the Plans tab.")).foregroundStyle(.secondary)
                            }
                        }
                    }

                    HStack(spacing: 12) {
                        statTile(s.t("This week"), s.num(weekCount), "flame.fill")
                        statTile(s.t("This month"), s.num(monthCount), "calendar")
                    }
                    if let bodyWeight {
                        statTile(s.t("Body weight"), s.weightText(bodyWeight.kilograms), "scalemass.fill")
                    }
                    if let last = lastSession {
                        Card {
                            VStack(alignment: .leading, spacing: 4) {
                                SectionHeader(title: s.t("Last workout"))
                                Text(verbatim: last.daySnapshot.name).font(.headline)
                                Text(verbatim: s.calendar.mediumDate(last.startedAt)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(Theme.gutter)
            }
            .background(Theme.background)
            .navigationTitle(s.t("Today"))
            .task(id: "\(app.dataVersion)|\(s.language.rawValue)") { reload() }
        }
    }

    private func resumeCard(_ workout: ActiveWorkoutModel) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label(s.t("Workout in progress"), systemImage: "figure.strengthtraining.traditional")
                    .font(.headline).foregroundStyle(Theme.accent)
                Text(verbatim: workout.session.daySnapshot.name).font(.title2.bold())
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(verbatim: s.t("%@ elapsed", s.calendar.duration(workout.state.totalSeconds(now: workout.now))))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Button { app.isWorkoutPresented = true } label: { Label(s.t("Resume workout"), systemImage: "play.fill") }
                    .buttonStyle(BigButtonStyle())
            }
        }
    }

    private func nextWorkoutCard(plan: WorkoutPlan, day: PlanDay) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: s.t("Next workout"))
                Text(verbatim: day.name).font(.largeTitle.bold())
                Text(verbatim: plan.title).foregroundStyle(.secondary)
                let names = day.blocks.flatMap { $0.exercises.compactMap { exercises[$0.exerciseID]?.name.resolved(s.language) } }
                Text(verbatim: names.prefix(4).joined(separator: " · ") + (names.count > 4 ? " …" : ""))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                if !day.notes.isEmpty {
                    Label { Text(verbatim: day.notes) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                        .font(.footnote).foregroundStyle(Theme.warning)
                }
                Button { app.startWorkout(plan: plan, day: day) } label: { Label(s.t("Start workout"), systemImage: "play.fill") }
                    .buttonStyle(BigButtonStyle())
                Menu {
                    ForEach(plan.days) { d in Button(d.name) { app.startWorkout(plan: plan, day: d) } }
                } label: {
                    Text(verbatim: s.t("Choose another day")).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func statTile(_ title: String, _ value: String, _ icon: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon).foregroundStyle(Theme.accent)
                Text(verbatim: value).font(.title.bold().monospacedDigit())
                Text(verbatim: title).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func reload() {
        plan = try? app.repository.activePlan()
        nextDay = plan.flatMap { app.nextDay(in: $0) }
        exercises = (try? app.repository.exercisesByID()) ?? [:]
        let cal = s.calendar
        monthCount = (try? app.repository.finishedSessions(in: cal.interval(.month, containing: .now)).count) ?? 0
        weekCount = (try? app.repository.finishedSessions(in: cal.interval(.weekOfYear, containing: .now)).count) ?? 0
        lastSession = (try? app.repository.finishedSessions())?.first
        bodyWeight = (try? app.repository.bodyWeights())?.first
    }
}
