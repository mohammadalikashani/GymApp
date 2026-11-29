import Foundation
import GymDomain
import GymCore

/// Human-readable prescriptions and results in the current language.
@MainActor
extension AppSettings {
    func repTargetText(_ t: RepTarget) -> String {
        switch t {
        case .exact(let n): return self.t("%@ reps", num(n))
        case .range(let lo, let hi): return self.t("%@–%@ reps", num(lo), num(hi))
        case .failure(let hint):
            if let hint { return self.t("To failure (%@)", durationRangeText(hint)) }
            return self.t("To failure")
        case .duration(let r): return durationRangeText(r)
        case .unspecified: return self.t("By feel")
        }
    }

    func durationRangeText(_ r: DurationRange) -> String {
        if r.isExact { return seconds(r.minSeconds) }
        if r.minSeconds % 60 == 0 && r.maxSeconds % 60 == 0 && r.minSeconds >= 60 {
            return t("%@–%@ min", num(r.minSeconds / 60), num(r.maxSeconds / 60))
        }
        return t("%@–%@ s", num(r.minSeconds), num(r.maxSeconds))
    }

    func seconds(_ s: Int) -> String {
        if s >= 60 && s % 60 == 0 { return t("%@ min", num(s / 60)) }
        return t("%@ s", num(s))
    }

    func restText(_ r: RestPrescription) -> String {
        switch r {
        case .range(let range): return t("Rest %@", durationRangeText(range))
        case .none: return t("No rest")
        case .unspecified: return t("Rest not set")
        }
    }

    func tempoText(_ tempo: Tempo) -> String {
        t("Tempo %@", language == .persian ? PersianText.persianDigits(tempo.description) : tempo.description)
    }

    func weightText(_ kg: Double?) -> String {
        guard let kg else { return "—" }
        return t("%@ kg", dec(kg))
    }

    /// "12 kg × 12" / "۱۲ kg × ۱۲" or "30 s" for timed sets.
    func resultText(_ r: SetResult) -> String {
        var parts: [String] = []
        if let w = r.weightKg, w > 0 { parts.append(t("%@ kg", dec(w))) }
        if let reps = r.reps { parts.append(num(reps)) }
        if parts.isEmpty, let d = r.durationSeconds { return seconds(d) }
        if let d = r.durationSeconds, r.reps == nil { parts.append(seconds(d)) }
        return PersianText.isolated(parts.joined(separator: " × "))
    }

    func setKindText(_ k: SetKind) -> String {
        switch k {
        case .warmup: t("Warm-up")
        case .working: t("Working")
        case .drop: t("Drop set")
        case .failure: t("Failure set")
        }
    }

    func muscleText(_ m: MuscleGroup) -> String { t("muscle." + m.rawValue) }
    func equipmentText(_ e: Equipment) -> String { t("equipment." + e.rawValue) }

    /// The trainer's wording when present, else the library name in the current language.
    func displayName(_ pe: PlannedExercise?, _ ex: Exercise?) -> String {
        if let title = pe?.title, !title.isEmpty { return title }
        return ex?.name.resolved(language) ?? "—"
    }

    /// Short rest for compact cells: "45s" / "45–60s" / "—".
    func restShort(_ r: RestPrescription) -> String {
        switch r {
        case .range(let range):
            return range.isExact ? t("%@ s", num(range.minSeconds)) : t("%@–%@ s", num(range.minSeconds), num(range.maxSeconds))
        case .none: return "0"
        case .unspecified: return "—"
        }
    }

    /// Short target for compact cells: "12–15" / "12" / "30 s" / "Failure" / "?".
    func targetShort(_ t: RepTarget) -> String {
        switch t {
        case .exact(let n): return num(n)
        case .range(let lo, let hi): return "\(num(lo))–\(num(hi))"
        case .duration(let r): return durationRangeText(r)
        case .failure(let hint): return hint.map { durationRangeText($0) } ?? self.t("Failure")
        case .unspecified: return "؟"
        }
    }

    func tempoShort(_ tempo: Tempo?) -> String {
        guard let tempo else { return "—" }
        return language == .persian ? PersianText.persianDigits(tempo.description) : tempo.description
    }

    /// Compact plan summary for a planned exercise: "3 × 12–15 reps".
    func planSummary(_ pe: PlannedExercise) -> String {
        let working = pe.sets.filter { $0.kind != .warmup }
        guard let first = working.first ?? pe.sets.first else { return "" }
        let uniform = working.allSatisfy { $0.target == first.target }
        if uniform { return "\(num(working.count)) × \(repTargetText(first.target))" }
        let reps = working.map { s -> String in
            switch s.target {
            case .exact(let n): num(n)
            default: repTargetText(s.target)
            }
        }
        return "\(num(working.count)) × " + reps.joined(separator: "/")
    }
}

import SwiftUI

extension Binding {
    /// Runs `action` after the value is set (e.g. to resend settings to the watch).
    func onSet(_ action: @escaping () -> Void) -> Binding<Value> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0; action() })
    }
}
