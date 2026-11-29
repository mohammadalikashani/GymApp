import Foundation
import Testing
import GymDomain
@testable import GymCore

@Suite("Jalali / Gregorian calendar")
struct CalendarTests {
    let tehran = TimeZone(identifier: "Asia/Tehran")!
    var fa: AppCalendar { AppCalendar(language: .persian, timeZone: tehran) }
    var en: AppCalendar { AppCalendar(language: .english, timeZone: tehran) }

    func gregorian(_ y: Int, _ m: Int, _ d: Int) -> Date { en.date(year: y, month: m, day: d)! }

    @Test("Nowruz and year boundaries", arguments: [
        // (gregorian y, m, d) → (jalali y, m, d)
        ((2024, 3, 20), (1403, 1, 1)),
        ((2025, 3, 20), (1403, 12, 30)),   // 1403 is a leap year: Esfand has 30 days
        ((2025, 3, 21), (1404, 1, 1)),
        ((2026, 3, 20), (1404, 12, 29)),   // 1404 is not: Esfand ends on the 29th
        ((2026, 3, 21), (1405, 1, 1)),
        ((2026, 11, 29), (1405, 9, 8)),
    ])
    func conversions(_ g: (Int, Int, Int), _ j: (Int, Int, Int)) {
        let c = fa.components(gregorian(g.0, g.1, g.2))
        #expect(c.year == j.0 && c.month == j.1 && c.day == j.2)
    }

    @Test func esfandLengths() {
        #expect(fa.daysInMonth(containing: fa.date(year: 1403, month: 12, day: 1)!) == 30)
        #expect(fa.daysInMonth(containing: fa.date(year: 1404, month: 12, day: 1)!) == 29)
        #expect(fa.daysInMonth(containing: fa.date(year: 1405, month: 1, day: 1)!) == 31)
        #expect(fa.daysInMonth(containing: fa.date(year: 1405, month: 7, day: 1)!) == 30)
    }

    @Test func roundTripOverFiftyYears() {
        var d = gregorian(2000, 1, 1)
        let end = gregorian(2050, 1, 1)
        while d < end {
            let c = fa.components(d)
            let back = fa.date(year: c.year, month: c.month, day: c.day)!
            #expect(Calendar(identifier: .gregorian).isDate(back, inSameDayAs: d) || fa.components(back) == c)
            d = d.addingTimeInterval(86_400 * 13)
        }
    }

    @Test func monthIntervalFollowsDisplayedCalendar() {
        // In Persian mode "this month" on 29 Nov 2026 is Azar 1405: 22 Nov → 21 Dec 2026.
        let i = fa.interval(.month, containing: gregorian(2026, 11, 29))
        #expect(en.components(i.start) == (2026, 11, 22))
        #expect(en.components(i.end.addingTimeInterval(-1)) == (2026, 12, 21))
    }

    @Test func weekStartsSaturdayInPersianMondayInEnglish() {
        let d = gregorian(2026, 11, 29)   // Sunday
        let faWeek = fa.interval(.weekOfYear, containing: d)
        let enWeek = en.interval(.weekOfYear, containing: d)
        #expect(Calendar(identifier: .gregorian).component(.weekday, from: faWeek.start) == 7)
        #expect(Calendar(identifier: .gregorian).component(.weekday, from: enWeek.start) == 2)
    }

    @Test func weeklyBucketAcrossNowruz() {
        // The week containing Nowruz 1405 spans two Jalali years and is still one 7-day bucket.
        let w = fa.interval(.weekOfYear, containing: gregorian(2026, 3, 22))
        #expect(w.duration == 7 * 86_400)
        #expect(fa.components(w.start).year == 1405)
    }

    @Test func monthGridAlignsFirstDay() {
        // 1 Farvardin 1405 is a Saturday → no padding in a Saturday-first grid.
        let grid = fa.monthGrid(containing: fa.date(year: 1405, month: 1, day: 10)!)
        #expect(grid.first! != nil)
        #expect(grid.count == 31)
        // Azar 1405 starts Sunday 22 Nov 2026 → one leading blank.
        let azar = fa.monthGrid(containing: gregorian(2026, 11, 29))
        #expect(azar.first! == nil && azar[1] != nil)
    }

    @Test func persianFormattingUsesPersianDigitsRegardlessOfDevice() {
        let d = gregorian(2026, 3, 21)
        let text = fa.mediumDate(d)
        #expect(text.contains("۱۴۰۵"))
        #expect(text.contains("فروردین"))
        #expect(!text.contains("2026"))
        #expect(en.mediumDate(d).contains("2026"))
        #expect(fa.number(12) == "۱۲")
        #expect(fa.decimal(12.5) == "۱۲٫۵")
        #expect(en.decimal(12.5) == "12.5")
        #expect(en.decimal(14) == "14")
        #expect(fa.duration(65) == "۱:۰۵")
        #expect(en.duration(3723) == "1:02:03")
    }

    @Test func orderedWeekdaySymbolsStartAtFirstWeekday() {
        #expect(fa.orderedWeekdaySymbols.count == 7)
        #expect(en.orderedWeekdaySymbols.first == "M")
    }
}

@Suite("Persian text")
struct PersianTextTests {
    @Test func digitConversion() {
        #expect(PersianText.asciiDigits("۱۲ تا ۱۵") == "12 تا 15")
        #expect(PersianText.asciiDigits("٤٥") == "45")
        #expect(PersianText.persianDigits("1-0-2") == "۱-۰-۲")
    }

    @Test("Decimal input in any script", arguments: [
        ("12.5", 12.5), ("۱۲٫۵", 12.5), ("12,5", 12.5), ("١٢", 12.0), (" 7 ", 7.0),
    ])
    func decimals(_ input: String, _ expected: Double) {
        #expect(PersianText.parseDecimal(input) == expected)
    }

    @Test func invalidInputIsNil() {
        #expect(PersianText.parseDecimal("") == nil)
        #expect(PersianText.parseDecimal("1.2.3") == nil)
        #expect(PersianText.parseDecimal("abc") == nil)
        #expect(PersianText.parseInt("۱۲") == 12)
        #expect(PersianText.parseInt("12a") == nil)
    }

    @Test func searchKeyUnifiesArabicAndPersianLetters() {
        #expect(PersianText.searchKey("پرس سينه") == PersianText.searchKey("پرس سینه"))
        #expect(PersianText.searchKey("كابل") == PersianText.searchKey("کابل"))
        #expect(PersianText.searchKey("جلو\u{200C}بازو") == "جلو بازو")
        #expect(PersianText.searchKey("Lat  PULLDOWN") == "lat pulldown")
        // Presentation-form glyphs (as emitted by some PDFs) fold to base letters.
        #expect(PersianText.searchKey("\u{FEFB}") == "لا")
    }
}

@Suite("Progression & records")
struct ProgressionTests {
    let ex = UUID()
    let s1 = UUID(), s2 = UUID(), s3 = UUID()

    func log(_ session: UUID, _ i: Int, kg: Double?, reps: Int?, target: RepTarget = .range(12, 15),
             day: Double, status: SetLog.Status = .completed, kind: SetKind = .working) -> SetLog {
        SetLog(sessionID: session, exerciseID: ex, plannedExerciseID: UUID(), setIndex: i, kind: kind, target: target,
               result: SetResult(reps: reps, weightKg: kg), status: status,
               completedAt: Date(timeIntervalSince1970: day * 86_400 + Double(i) * 60))
    }

    @Test func lastTwoSessionsNewestFirst() {
        let logs = [log(s1, 0, kg: 10, reps: 12, day: 1), log(s2, 0, kg: 12, reps: 12, day: 3),
                    log(s3, 0, kg: 14, reps: 10, day: 5), log(s3, 1, kg: 14, reps: 9, day: 5)]
        let recent = PerformanceHistory.recent(logs, exerciseID: ex)
        #expect(recent.map(\.sessionID) == [s3, s2])
        #expect(recent[0].sets.map(\.setIndex) == [0, 1])
        #expect(PerformanceHistory.recent(logs, exerciseID: ex, excludingSession: s3).map(\.sessionID) == [s2, s1])
    }

    @Test func suggestIncreaseOnlyWhenEveryWorkingSetHitsTop() {
        let rule = OverloadRule()
        let all15 = PastPerformance(sessionID: s1, date: .now, sets: (0..<3).map { log(s1, $0, kg: 12, reps: 15, day: 1) }
                                    + [log(s1, 3, kg: 5, reps: 5, day: 1, kind: .warmup)])
        #expect(Progression.suggestion(lastSession: all15, equipment: [.dumbbell], rule: rule) == .increase(fromKg: 12, toKg: 13))
        #expect(Progression.suggestion(lastSession: all15, equipment: [.machine], rule: rule) == .increase(fromKg: 12, toKg: 14.5))

        let mid = PastPerformance(sessionID: s1, date: .now, sets: [log(s1, 0, kg: 12, reps: 15, day: 1), log(s1, 1, kg: 12, reps: 13, day: 1)])
        #expect(Progression.suggestion(lastSession: mid, equipment: [.machine], rule: rule) == .keep(kg: 12))

        let missed = PastPerformance(sessionID: s1, date: .now, sets: [log(s1, 0, kg: 14, reps: 15, day: 1), log(s1, 1, kg: 14, reps: 9, day: 1)])
        #expect(Progression.suggestion(lastSession: missed, equipment: [.machine], rule: rule) == .keep(kg: 14))

        let skipped = PastPerformance(sessionID: s1, date: .now, sets: [log(s1, 0, kg: 12, reps: 15, day: 1),
                                                                        log(s1, 1, kg: nil, reps: nil, day: 1, status: .skipped)])
        #expect(Progression.suggestion(lastSession: skipped, equipment: [.machine], rule: rule) == .keep(kg: 12))
    }

    @Test func noSuggestionWithoutWeightOrWhenDisabled() {
        let bw = PastPerformance(sessionID: s1, date: .now, sets: [log(s1, 0, kg: nil, reps: 15, day: 1)])
        #expect(Progression.suggestion(lastSession: bw, equipment: [], rule: OverloadRule()) == .none)
        let p = PastPerformance(sessionID: s1, date: .now, sets: [log(s1, 0, kg: 10, reps: 15, day: 1)])
        #expect(Progression.suggestion(lastSession: p, equipment: [], rule: OverloadRule(enabled: false)) == .none)
        let timed = PastPerformance(sessionID: s1, date: .now, sets: [log(s1, 0, kg: 10, reps: nil, target: .duration(.init(seconds: 30)), day: 1)])
        #expect(Progression.suggestion(lastSession: timed, equipment: [], rule: OverloadRule()) == .keep(kg: 10))
    }

    @Test func personalRecords() {
        let history = [log(s1, 0, kg: 12, reps: 12, day: 1), log(s1, 1, kg: 14, reps: 8, day: 1)]
        let best = PersonalRecords.best(history, exerciseID: ex)
        #expect(best[.maxWeight]?.value == 14)
        #expect(best[.bestSetVolume]?.value == 144)
        #expect(abs(best[.estimatedOneRepMax]!.value - 17.733) < 0.01)   // 14 × (1 + 8/30)
        #expect(best[.maxReps]?.value == 12)

        let session = [log(s2, 0, kg: 14, reps: 12, day: 3)]
        let new = PersonalRecords.newRecords(session: session, history: history)
        #expect(Set(new.map(\.kind)) == [.estimatedOneRepMax, .bestSetVolume])   // weight tied, reps tied → not records

        // First ever session is a baseline, not a PR.
        #expect(PersonalRecords.newRecords(session: history, history: []).isEmpty)
    }
}
