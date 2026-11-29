import SwiftUI
import GymDomain
import GymCore

struct HistoryView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    @State private var month = Date.now
    @State private var sessions: [WorkoutSession] = []
    @State private var selectedDay: Date?
    @State private var pendingDelete: WorkoutSession?

    var body: some View {
        NavigationStack {
            List {
                Section { MonthCalendar(month: $month, sessions: sessions, selectedDay: $selectedDay) }
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                Section(s.t("Workouts")) {
                    let shown = sessions.filter { sess in selectedDay.map { s.calendar.calendar.isDate(sess.startedAt, inSameDayAs: $0) } ?? true }
                    if shown.isEmpty {
                        Text(verbatim: s.t("No workouts")).foregroundStyle(.secondary)
                    }
                    ForEach(shown) { sess in
                        NavigationLink { SessionDetailView(session: sess) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: sess.daySnapshot.name).font(.headline)
                                Text(verbatim: s.calendar.weekdayDayMonth(sess.startedAt) + " · " + s.calendar.time(sess.startedAt))
                                    .font(.subheadline).foregroundStyle(.secondary)
                                if let end = sess.endedAt {
                                    Text(verbatim: s.calendar.duration(end.timeIntervalSince(sess.startedAt)))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { pendingDelete = sess } label: { Label(s.t("Delete"), systemImage: "trash") }
                        }
                    }
                }
            }
            .navigationTitle(s.t("History"))
            .confirmationDialog(s.t("Delete this workout?"), isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible, presenting: pendingDelete) { sess in
                Button(s.t("Delete"), role: .destructive) { app.deleteWorkout(id: sess.id) }
            } message: { _ in Text(verbatim: s.t("This cannot be undone.")) }
            .task(id: "\(app.dataVersion)|\(month.timeIntervalSince1970)|\(s.language.rawValue)") {
                sessions = (try? app.repository.finishedSessions(in: s.calendar.interval(.month, containing: month))) ?? []
            }
        }
    }
}

/// Month grid in the app calendar (Jalali in Persian, Gregorian in English). Dots mark workout days.
struct MonthCalendar: View {
    @Environment(AppSettings.self) private var s
    @Binding var month: Date
    let sessions: [WorkoutSession]
    @Binding var selectedDay: Date?

    var body: some View {
        let cal = s.calendar
        let grid = cal.monthGrid(containing: month)
        VStack(spacing: 10) {
            HStack {
                Button { month = cal.adding(-1, .month, to: month); selectedDay = nil } label: { Image(systemName: "chevron.backward") }
                Spacer()
                Text(verbatim: cal.monthYear(month)).font(.headline)
                Spacer()
                Button { month = cal.adding(1, .month, to: month); selectedDay = nil } label: { Image(systemName: "chevron.forward") }
            }
            .buttonStyle(.borderless)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(Array(cal.orderedWeekdaySymbols.enumerated()), id: \.offset) { _, sym in
                    Text(verbatim: sym).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                ForEach(Array(grid.enumerated()), id: \.offset) { _, day in
                    if let day {
                        let worked = sessions.contains { cal.calendar.isDate($0.startedAt, inSameDayAs: day) }
                        let selected = selectedDay.map { cal.calendar.isDate($0, inSameDayAs: day) } ?? false
                        let today = cal.calendar.isDateInToday(day)
                        Button { selectedDay = selected ? nil : day } label: {
                            VStack(spacing: 3) {
                                Text(verbatim: cal.number(cal.components(day).day))
                                    .font(.callout.weight(today ? .bold : .regular))
                                Circle().fill(worked ? Theme.accent : .clear).frame(width: 5, height: 5)
                            }
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(selected ? Theme.accent.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 10))
                            .overlay { if today { RoundedRectangle(cornerRadius: 10).stroke(Theme.accent.opacity(0.6)) } }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear.frame(minHeight: 40)
                    }
                }
            }
        }
    }
}

struct SessionDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    let session: WorkoutSession
    @State private var logs: [SetLog] = []
    @State private var exercises: [UUID: Exercise] = [:]
    @State private var state: SessionState?
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let state, let end = state.end {
                Section {
                    row(s.t("Date"), s.calendar.mediumDate(session.startedAt))
                    row(s.t("Start"), s.calendar.time(session.startedAt))
                    if let ended = session.endedAt { row(s.t("Finish"), s.calendar.time(ended)) }
                    row(s.t("Total"), s.calendar.duration(state.totalSeconds(now: end)))
                    row(s.t("Work"), s.calendar.duration(state.workSeconds(now: end)))
                    row(s.t("Rest"), s.calendar.duration(state.restSeconds(now: end)))
                    row(s.t("Warm-up / cardio"), s.calendar.duration(state.activitySeconds(now: end)))
                }
            }
            let grouped = Dictionary(grouping: logs, by: \.plannedExerciseID)
            ForEach(session.daySnapshot.blocks.flatMap(\.exercises)) { pe in
                if let sets = grouped[pe.id]?.sorted(by: { $0.setIndex < $1.setIndex }) {
                    Section(s.displayName(pe, exercises[pe.exerciseID])) {
                        ForEach(sets) { log in
                            HStack {
                                Text(verbatim: s.t("Set %@", s.num(log.setIndex + 1))).foregroundStyle(.secondary)
                                Spacer()
                                if log.status == .skipped {
                                    Text(verbatim: s.t("Skipped")).foregroundStyle(Theme.warning)
                                } else {
                                    Text(verbatim: s.resultText(log.result)).monospacedDigit()
                                }
                                Text(verbatim: s.repTargetText(log.target)).font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
            if let notes = state?.notes, !notes.isEmpty {
                Section(s.t("Notes")) { ForEach(notes, id: \.self) { Text(verbatim: $0) } }
            }
        }
        .navigationTitle(session.daySnapshot.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                    .accessibilityLabel(s.t("Delete"))
            }
        }
        .confirmationDialog(s.t("Delete this workout?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(s.t("Delete"), role: .destructive) { app.deleteWorkout(id: session.id); dismiss() }
        } message: { Text(verbatim: s.t("This cannot be undone.")) }
        .task {
            logs = (try? app.repository.setLogs(sessionID: session.id)) ?? []
            exercises = (try? app.repository.exercisesByID()) ?? [:]
            let events = (try? app.repository.events(sessionID: session.id)) ?? []
            state = SessionState(day: session.daySnapshot, events: events)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(verbatim: label); Spacer(); Text(verbatim: value).monospacedDigit().foregroundStyle(.secondary) }
    }
}
