# Gym Companion: Architecture & Roadmap (Phase 1)

Status: **draft, waiting for your approval**. Nothing has been implemented yet.
Date: 2026-11-28

Items marked **[verify]** are platform behaviours I couldn't check on this machine (see §1). They get confirmed on a real device or simulator before any code depends on them.

---

## 1. Current repository analysis

| Finding | Detail | Consequence |
|---|---|---|
| Repository content | A default PyCharm Python scaffold: `main.py` (the "Hi, PyCharm" sample), `.venv/` (Python 3.14), `.idea/`, `.mcp.json` (PyCharm MCP). | No existing iOS code, Xcode project, or assets. Everything starts from scratch. |
| Version control | Not a git repository. | I'll run `git init` before Phase 2. |
| Xcode | **Not installed.** Only the Command Line Tools are present (`/Library/Developer/CommandLineTools`). | You can't build iOS or watchOS apps, run simulators, or deploy to devices. **This blocks Phase 2.** |
| Swift toolchain | The CLT compiler (Swift 6.3.3, CLT 26.6) can't build against the default SDK (MacOSX 27.0, built with Swift 6.4). Even a plain `swiftc` file fails. | Even the pure-Swift packages can't be compiled until Xcode is installed (or the CLT reinstalled). |
| Host | macOS 27.2.1, Apple Silicon, 118 GB free. | Enough room for Xcode plus iOS and watchOS simulator runtimes (~40 GB). |

**What you need to do:** install the current Xcode from the Mac App Store, open it once to install the iOS and watchOS platforms, then run `sudo xcode-select -s /Applications/Xcode.app`.
*Update 2026-11-28: Xcode is downloading.*

**Repo cleanup (done):** removed the Python scaffold and initialised git. `local/` holds private material such as the trainer PDF. It is git-ignored and never committed.

### 1.1 Target hardware and deployment targets (confirmed)

| Device | OS | What it means for the app |
|---|---|---|
| iPhone 13 | iOS 27.2.1 | **No Dynamic Island**: Live Activity shows on the Lock Screen and in banners only. **No Apple Intelligence**: the on-device Foundation Models option for PDF parsing is dropped. |
| Apple Watch SE (2nd gen) 44 mm | watchOS 26.6.1 (latest it receives: no watchOS 27 for this model) | **No Always-On display**, so there's no wrist-down rendering path to design for. Heart rate is available. Haptics are fine. |

**Deployment targets: iOS 26.0, watchOS 26.0.** Every API this plan uses is available at those versions. If you'd rather set iOS 27, nothing changes.

### 1.2 Signing without a paid developer account (confirmed: free Apple ID)

- Apps installed with a free Apple ID **expire after 7 days**. You reconnect to Xcode and press Run once a week, for both the phone and the watch app.
  - An optional alternative is a sideloading refresher such as SideStore/AltStore, which is third-party.
  - The clean fix later is the $99/yr programme. No code would change.
- **iCloud/CloudKit isn't available**, so CloudKit sync is out. See §15 for the replacement.
- **[verify]** whether these capabilities work on a free team: App Groups (widgets), Time-Sensitive notifications, HealthKit, and the number of app IDs allowed (phone app + watch app + widget extension = 3). If App Groups isn't allowed, Live Activities still work because the app pushes their content. Home-screen widgets would wait until Phase 5 / a paid account.

---

## 2. Recommended architecture

### 2.1 Overview

```
┌──────────────────────────── iPhone app (SwiftUI) ───────────────────────────┐
│ Features: Dashboard · Plans · Library · ActiveWorkout · History · Progress │
│ · Settings · PDFImport                                                      │
└───────────────┬─────────────────────────────────────────────┬──────────────┘
                │                                             │
┌───────────────▼──────────┐  ┌────────────────────┐  ┌───────▼────────────────┐
│ Widget / Live Activity   │  │ Watch app (SwiftUI)│  │ (later) CloudKit sync  │
│ extension                │  │ Workout · Rest ·   │  │ optional, never blocks │
│                          │  │ Plan list          │  │                        │
└───────────────┬──────────┘  └─────────┬──────────┘  └───────▲────────────────┘
                │                       │                     │
════════════════╪═══════ GymKit (local Swift package, shared) ╪═════════════════
  GymDomain        pure value types, IDs, enums, units. Foundation only.
  GymCore          workout session reducer, timer math, progression, PRs, stats,
                   calendar/number formatting, plan-text parser. No UI, no I/O.
  GymPersistence   SwiftData schema + repositories, MediaStore (files),
                   SettingsStore (App Group defaults)
  GymSync          WatchConnectivity transport, event envelope, merge, outbox
  GymPDFImport     PDFKit + Vision extraction → GymCore parser (iOS only)
  GymDesign        design tokens, typography, shared SwiftUI components
```

### 2.2 Layering rules (enforced by package target dependencies)

| Layer | Target | May depend on | Must not |
|---|---|---|---|
| Domain | `GymDomain` | Foundation | import SwiftUI, SwiftData, or any networking |
| Application / business logic | `GymCore` | GymDomain | perform I/O, read clocks directly (it takes a `Clock` protocol), import SwiftData |
| Data / persistence | `GymPersistence` | GymDomain, SwiftData | contain business rules |
| Sync | `GymSync` | GymDomain, GymCore, WatchConnectivity | be required for any local operation |
| Presentation (iPhone) | iOS app target | everything above | contain business rules beyond view state |
| Presentation (watch) | watch app target | Domain, Core, Persistence, Sync, Design | link PDFImport |

**Why a shared package:** both the phone and the watch need the same session logic, so a set completed on the watch produces exactly the same state as one completed on the phone. `GymDomain` and `GymCore` have no Apple-framework dependencies, so their tests run quickly as plain `swift test`, without a simulator.

### 2.3 Presentation pattern

- Each feature uses an `@Observable` model (a "feature store") that talks to repositories and `GymCore`. SwiftUI views stay thin.
- No third-party architecture framework. TCA and similar would add weight without a clear benefit for one developer and one user.
- Dependency injection uses a small `AppEnvironment` container. Tests and previews swap in in-memory repositories and a fake clock.

### 2.4 Domain models vs. persistence models

The domain uses plain `struct`s (`Sendable`, `Codable`). SwiftData `@Model` classes live only in `GymPersistence`, and repositories map between the two. This costs some mapping code, and it buys three things:

1. The same structs go over WatchConnectivity and into JSON backups.
2. Business logic is testable without SwiftData.
3. If SwiftData ever becomes a problem, the store can be swapped (Core Data, or SQLite via GRDB) behind the repository protocols without touching the UI.

### 2.5 Third-party dependencies

Runtime dependencies: **none.**

Dev-time tools:
- **XcodeGen** generates the `.xcodeproj` from a readable `project.yml`. The project file is never hand-edited, and diffs stay reviewable.
- The **Vazirmatn** font (SIL Open Font License) is bundled for Persian typography. That's a font file, not a code dependency, and it's optional (see §9).

---

## 3. Proposed folder structure

```
GymApp/
├── project.yml                     # XcodeGen spec → GymApp.xcodeproj (generated, git-ignored)
├── Packages/
│   └── GymKit/
│       ├── Package.swift           # platforms: iOS 26, watchOS 26, macOS 26 (macOS for fast tests)
│       ├── Sources/
│       │   ├── GymDomain/          # Exercise, Plan, Session, SetLog, Units, IDs …
│       │   ├── GymCore/
│       │   │   ├── Session/        # SessionEvent, SessionReducer, SessionState
│       │   │   ├── Timing/         # WorkoutClock, durations, rest math
│       │   │   ├── Progression/    # overload rules, PR detection
│       │   │   ├── Stats/          # weekly/monthly aggregates, consistency
│       │   │   ├── Calendar/       # AppCalendar (Jalali/Gregorian), formatters, digit normalisation
│       │   │   └── PlanParsing/    # text → DraftPlan (+ confidence/missing flags)
│       │   ├── GymPersistence/
│       │   │   ├── Schema/         # VersionedSchema V1…, migration plan
│       │   │   ├── Repositories/
│       │   │   ├── Media/          # MediaStore, transcoder, thumbnailer, integrity checker
│       │   │   └── Settings/
│       │   ├── GymSync/
│       │   │   ├── Watch/          # WCSession wrapper, transfer policies
│       │   │   ├── Outbox/         # durable outgoing queue
│       │   │   └── CloudKit/       # Phase 5
│       │   ├── GymPDFImport/       # PDFKit text layer, Vision OCR, layout reconstruction
│       │   └── GymDesign/          # colors, type scale, BigButton, Stepper, TimerRing …
│       └── Tests/
│           ├── GymDomainTests/  GymCoreTests/  GymPersistenceTests/
│           ├── GymSyncTests/    GymPDFImportTests/
│           └── Fixtures/           # sample PDFs (text + scanned), golden JSON
├── Apps/
│   ├── iOS/
│   │   ├── App/                    # GymApp.swift, AppEnvironment, RootView, deep links
│   │   ├── Features/
│   │   │   ├── Dashboard/  Plans/  PlanEditor/  PDFImport/  Library/
│   │   │   ├── ActiveWorkout/  History/  Progress/  Settings/  Storage/
│   │   ├── Resources/              # Localizable.xcstrings, Assets.xcassets, Fonts/
│   │   └── GymApp.entitlements
│   ├── Watch/
│   │   ├── App/  Features/ (PlanPicker, Workout, Rest, SetEntry, Summary)
│   │   └── Resources/
│   └── Widgets/                    # WidgetKit + ActivityKit (Live Activity) extension
├── UITests/                        # XCUITest incl. scripted offline scenario
└── docs/
    ├── ARCHITECTURE.md             # this file
    ├── PLATFORM-LIMITS.md          # created in Phase 2: verified OS behaviours
    └── TEST-PLAN.md                # acceptance criteria per phase
```

---

## 4. Domain models and database schema

### 4.1 Conventions (so CloudKit can be added later without a rewrite)

- Every entity has `id: UUID`, `createdAt`, `updatedAt`, and a soft-delete `deletedAt: Date?` (a tombstone).
- SwiftData models avoid what CloudKit mirroring forbids. There are no `@Attribute(.unique)` constraints. Every property is optional or has a default. Every relationship is optional and has an inverse. No `.deny` delete rules. Uniqueness is enforced in repositories instead.
- Absolute times are stored as `Date` (UTC instants). Calendar fields such as "day of the workout" are never stored. They are computed for display using whichever calendar is active (§9).
- Weight is stored as `Double` kilograms. Display units (kg, or lb later) are a formatting concern.
- Large binary data (media, photos, PDFs) never goes in the database. Files live on disk, and the database stores a reference plus a hash.
- From day 1, the schema uses `VersionedSchema` and a `SchemaMigrationPlan`.

### 4.2 Core types (domain)

```swift
// Prescription — what the trainer wrote. Never modified by the app.
enum RepTarget: Codable, Hashable {
    case exact(Int)               // 12
    case range(Int, Int)          // 8–12
    case amrap                    // to failure
    case duration(seconds: Int)   // 45 s plank
    case unspecified              // PDF didn't say → the UI shows "—" and asks; we never guess
}
enum SetKind: String, Codable { case warmup, working, drop, failure }
enum BlockKind: String, Codable { case single, superset, circuit }
```

| Entity | Key fields | Notes |
|---|---|---|
| **Exercise** | nameEN, nameFA, aliases[], primaryMuscles[], secondaryMuscles[], equipment, instructionsEN/FA, commonMistakesEN/FA, defaultSets?, defaultReps: RepTarget?, defaultRest?, mediaIDs[], isCustom, archivedAt? | Search covers both languages, with normalisation (ي→ی, ك→ک, digits). |
| **MediaAsset** | kind (video/image/animatedImage), fileName, sha256, byteSize, durationSec?, pixelSize, thumbFileName, watchFileName?, source (imported/url/bundled), sourceURL?, state (missing/downloading/ready/corrupt) | Files are content-addressed, which also deduplicates them. |
| **WorkoutPlan** | title, trainerName?, startDate?, endDate?, status (draft/active/archived), sourcePDF: MediaAsset?, notes | You can't hard-delete a plan that has history; you archive it. |
| **PlanDay** | plan, order, name ("Day A – Chest/Triceps"), scheduledWeekdays? | |
| **ExerciseBlock** | day, order, kind: BlockKind, rounds?, restAfterBlock? | A "single" block holds one exercise. Supersets and circuits hold 2 or more. |
| **PlannedExercise** | block, order, exercise, sets: [PlannedSet], restBetweenSets?, notes, substitutes: [Exercise] | |
| **PlannedSet** (value, stored as JSON) | index, kind, target: RepTarget, targetWeightKg?, restAfter? | |
| **WorkoutSession** | plan?, planDay?, **planSnapshot (JSON of the day as it was prescribed)**, startedAt, endedAt?, status (active/finished/abandoned), originDevice, notes | The snapshot means later plan edits never rewrite history. |
| **SessionEvent** | sessionID, eventID (UUID), deviceID, lamport: Int, wallTime: Date, bootID + uptime, type, payload (JSON) | An append-only log. It is the source of truth for an active workout (§5, §8). |
| **SetLog** (projection) | session, plannedExerciseID, exercise, setIndex, kind, targetReps: RepTarget, actualReps?, durationSec?, weightKg?, status (completed/skipped), completedAt, notes?, rpe? | Built from events. Used for history, charts, "last 2 performances", and PRs. |
| **BodyWeightEntry** | measuredAt, kg, note | |
| **ProgressPhoto** | capturedAt, pose (front/side/back), fileName, groupID, note | Stored in a **separate, local-only store** (§6.4). |
| **PersonalRecord** (cache, rebuildable) | exercise, kind (maxWeight, est1RM, maxRepsAtWeight, maxVolume), value, setLogID, achievedAt | |
| **Settings** (App Group `UserDefaults`, not the DB) | language, units, autoStartRest, restPresets[], weightIncrements per equipment, overload rule params, haptics, syncEnabled, photoSyncEnabled, appLock | Widgets and the watch can read these. |

### 4.2.1 Model changes after reading the real trainer plan

The sample plan (5 days, rotated, plan duration "30–45 days") includes things the first draft didn't model:

| Seen in the PDF | Model change |
|---|---|
| A TUT column like `1-0-2`, `1-2-1`, `1-1-3` | `PlannedExercise.tempo: Tempo?` (eccentric–pause–concentric seconds). Shown on the active screen. |
| Rest given as a range, e.g. `45–60` s | `RestPrescription = exact(s) \| range(min, max) \| none \| unspecified`. The timer uses the **max** by default (your choice). A setting can switch it to min or midpoint. The trainer's range is always displayed. |
| Different reps per set, e.g. `12/15/15/20` or `8/12/15 (increasing)` | Each `PlannedSet` has its own `RepTarget`. A plan-level reps text is only a template for the editor. |
| "Relative failure (30–40 s)", "failure", "30 seconds", "10–15 s hold" | `RepTarget` gains `.failure(hint: DurationRange?)`. `.duration` becomes a `DurationRange`. |
| `؟` in the reps column, plus a note ("lighter weight, more reps, near failure") | `.unspecified` with a note. Shown as "set by feel" rather than an error, because the trainer deliberately left it open. |
| Warm-up and cool-down rows (10 min elliptical, mobility "like the Telegram video", 1 warm-up set of X, stretching) | A new `PlanItem` kind, **`activity`**: free text, optional duration, optional linked exercise, and optional warm-up sets of a real exercise (`SetKind.warmup`). |
| Rows with two exercises ("Plank + Bird-dog", "Superset: cable wrist curl + reverse wrist curl") | `ExerciseBlock(kind: .superset)` with two `PlannedExercise`s and rest after the round. |
| Notes at plan level, day level, and row level (injury cautions for knees/ankles, general guidance on page 6) | `notes` on `WorkoutPlan`, `PlanDay`, and `PlannedExercise`. Day cautions are shown on the workout start screen. |
| Days have names ("Day 2: Legs 1") but no weekdays | **Rotation scheduling**: "today's workout" is the next day after the last completed one, with an optional manual pick or fixed weekdays. |
| A merged rest cell shared by two rows | The parser marks the second row `rest = .unspecified (ambiguous: merged cell)`. You confirm it in review. |

These are kept in separate places by design:
- `PlannedSet` holds the trainer's values. It is read-only during a workout.
- `SetLog` holds what you actually did.
- **Suggestions** (e.g. "try 14 kg") are computed at display time by `GymCore.Progression`. They are never written into the plan. In the UI, a suggestion looks visibly different from both the trainer's target and your logged values.

---

## 5. iPhone ↔ Apple Watch communication

### 5.1 Principles

- **Each device keeps a full local copy** of the data it needs: SwiftData on both. The watch never asks the phone for anything mid-workout.
- **Event-based workout state.** Every action is an immutable `SessionEvent`: `setCompleted`, `setEdited`, `restStarted`, `restExtended(+15)`, `restSkipped`, `exerciseSkipped`, `paused`, `resumed`, `finished`, and so on. Current state is computed by a pure reducer: `state = events.sorted().reduce(initial, apply)`.
  - Persisting each event as it happens gives crash and reboot recovery for free.
  - Syncing is just exchanging events. Duplicates are ignored by `eventID`.
  - Ordering uses (Lamport clock, wallTime, deviceID), so both devices converge to the same result.
  - If both devices log the same set differently, the event that sorts last wins. The other one is kept in history and shown as "edited on Watch".

### 5.2 Transport (WatchConnectivity)

| Data | Direction | API | Why |
|---|---|---|---|
| Plan bundle (active plans, the exercises they use, settings) as JSON | Phone → Watch | `transferFile` (falling back to `transferUserInfo` if small) | Queued, delivered in the background, survives app restarts. No size issues. |
| Exercise thumbnails and optional tiny loop videos for the watch | Phone → Watch | `transferFile` | Only for exercises in active plans. Only sent when the content hash changes. |
| "Current plan version / last sync" | Both | `updateApplicationContext` | Holds only the latest value, so it's cheap for staleness checks. |
| Session events during a workout (both reachable) | Both | HealthKit mirrored workout session channel, or `sendMessage` | Low latency. Lets the phone screen mirror the watch live. |
| Session events (not reachable) | Both | Durable **outbox** → `transferUserInfo` | Delivery is guaranteed and in order once the devices reconnect. The outbox clears entries only when the other side acknowledges them. |

**Readiness check:** before a workout, the phone shows "Watch ready: plan v12, 18/18 thumbnails". The watch shows the same thing from its own side. "Required information before the workout starts" is a check you can see, not an assumption.

### 5.3 HealthKit workout session on the watch

A normal watch app is suspended soon after you lower your wrist. Then the rest-timer haptic fires late or not at all. The supported way to keep a gym app running is an **`HKWorkoutSession`** (activity type `.traditionalStrengthTraining`). It also provides heart rate and calories, and supports mirroring to the iPhone (watchOS 10 / iOS 17 and later).

**Recommendation:** use a workout session on the watch for every watch workout, so it works properly. Saving the finished workout to Apple Health is a **separate setting** you can turn off. **[verify]** whether discarding the builder still requires HealthKit authorisation. (Starting a session needs it, so you'll see one permission prompt.)

Fallback if you decline HealthKit entirely: `WKExtendedRuntimeSession`. It has a shorter, limited runtime, and I'll document how it behaves.

---

## 6. Offline storage strategy

### 6.1 Rules

1. Nothing in the workout path imports or calls networking. URLSession is only reachable from "Download media from URL" and the (later) sync module. A unit test fails if `GymCore`, `ActiveWorkout`, or the watch app reference networking APIs.
2. Media playback accepts **only `file://` URLs**. There's an assertion for this in debug builds.
3. The database (SwiftData/SQLite) lives in the App Group container: `Application Support/Store/main.store` and `local-only.store`.

### 6.2 Media pipeline

- **Import sources:** Files, Photos, share sheet (Telegram, browser, …), or "download from URL" while online at home.
- **Normalisation:** a GIF is transcoded to an **H.264/HEVC MP4 loop** with `AVAssetWriter`. That's typically 5–10× smaller than a GIF, uses hardware decoding, and is easier on the battery. Each file also gets a poster frame (HEIC/JPEG, 320 px). The original GIF is optionally kept.
- **Watch variant:** a small thumbnail by default, plus an optional low-resolution loop of about 240 px and a few seconds.
- **Layout:** `Media/<sha256>.<ext>`, so identical files are deduplicated.
- **Integrity checker:** verifies every asset needed by active plans (the file exists, its size and hash match, AVAsset can load it). This drives the "Ready for offline" badge on each plan and day.
- **Storage screen:** total usage by category (exercise media, PDFs, photos, database), plus per-asset replace and delete, and "remove media not used by any plan".

### 6.3 Storage locations

| Data | Store | iCloud *Backup* | File protection |
|---|---|---|---|
| Plans, exercises, sessions, body weight | `main.store` | Included (it's your history) | `completeUntilFirstUserAuthentication`, so widgets and Live Activities work while the phone is locked |
| Exercise media | `Media/` | Excluded (re-importable; saves iCloud space). **Your call.** | same as above |
| Progress photos | `local-only.store` + `Photos/` | **Excluded by default** | `.complete` (unreadable while the phone is locked) |

### 6.4 Privacy for progress photos

- **iCloud device backup counts as an upload.** iCloud Backup normally includes app data. To meet your "no upload without consent" rule, photo files get `isExcludedFromBackup` set by default.
- The trade-off: if you lose your phone, the photos are gone unless you've made an **encrypted export** (§15). Settings will spell this out.
- The photos section can be locked with Face ID or your passcode (LocalAuthentication). There's also an "obscure in app switcher" option.
- Data Protection `.complete` already encrypts photos at rest with a key tied to your passcode. Adding a CryptoKit layer is optional and goes in Phase 4 if you want it.

---

## 7. PDF extraction and OCR strategy

All of this runs on the device, with no cloud API.

```
PDF ──► PDFKit: per-page text layer + character positions ─┐
   │        │ empty or garbage? (heuristic per page)        ├─► Layout reconstruction (rows/columns)
   │        ▼                                               │
   └──► render page @ 2–3× → Vision OCR ────────────────────┘
                                  │
                                  ▼
            Normalisation (NFKC, Arabic presentation forms → base letters,
            visual→logical RTL order fix, ي/ك → ی/ک, Persian/Arabic digits → ASCII)
                                  ▼
            GymCore.PlanParser → DraftPlan
              (each field: value | missing | lowConfidence + source text span)
                                  ▼
            Review UI: side-by-side PDF page ↔ parsed rows, missing values
            highlighted red, exercise-name matching to library (fuzzy, both languages),
            edit → preview whole plan → save
```

- **Parsing rules:** the parser recognises common patterns (`3×12`, `4 × 8-10`, `۳ ست ۱۲ تکرار`, `rest 90s`, `استراحت ۶۰ ثانیه`, superset markers). Any missing set, rep, or rest value becomes `.unspecified`. The plan can't be saved until each one is filled in or explicitly marked "none". **Nothing is guessed.**
- **Scanned PDFs:** Vision's `RecognizeTextRequest`, plus `RecognizeDocumentsRequest` (iOS 26), which detects table structure. That's very useful for workout tables.
- **Risk: Persian OCR. [verify]** I'm not confident that Vision's text recognition supports **Persian (fa)**. It supports Arabic script for Arabic, but Persian-specific letters (پ چ ژ گ) and Persian digits may fail. I couldn't probe the supported languages here because of the broken toolchain; it's the first thing I'll check once Xcode is installed.
  - If Persian OCR isn't supported, the fallback for scanned PDFs is OCR of the Latin/English parts (exercise names are often in English) and numbers. Persian-only cells go to manual entry, with the cropped image shown beside the field.
- **Optional enhancement:** Apple's on-device Foundation Models (iOS 26, Apple Intelligence devices only) could structure messy text into a `DraftPlan`. It still goes through the same review screen, with no silent filling. This depends on your iPhone model and on Persian language support, so it's not part of the MVP.
### 7.1 What the real PDF showed (local/GYM.pdf, 7 pages, never committed)

- **It has a text layer.** Persian words extract mostly correctly, with two problems:
  - **Lam-alef ligatures come out broken.** "بالاتنه" extracts as `باالتنه` and "فلای" as `فالی`. The normaliser has to rebuild them (`اال`→`الا`, `ال`→`لا` in context), checked against the exercise dictionary.
  - **Numbers in the text layer are corrupted, not just reversed.** "۱۲ تا ۱۵" extracts as `01 تا 01`, "۴۵" as `51`, "۱۲۰" as `011`, and "۴" (sets) as `5`. The font's character map is wrong, so **text-layer digits can't be trusted at all.**
- **Strategy for this kind of PDF:**
  1. **Table structure comes from the page image.** Vision `RecognizeDocumentsRequest` finds the table, its rows and columns, and merged cells. The PDF draws real ruled lines, which helps.
  2. **Words come from the text layer** inside each detected cell, normalised.
  3. **Numbers come from OCR** of each numeric cell's image. The numeric columns (sets, reps, TUT, rest) are small and clean. TUT is already Latin (`1-0-2`), and the rest are Persian digits.
  4. If OCR can't read a Persian-digit cell, the field becomes `.unspecified`, and the review screen shows the **cropped cell image** beside the input. You type the number in 2 seconds. Nothing is guessed.
- **Golden test:** I'll write a hand-verified JSON of the plan in `local/` (git-ignored). The PDF test suite runs against it when the file is present and is skipped otherwise, so your plan never reaches the public repo.
- The 5-day plan will also be entered as the first real plan for the Phase 2a dogfooding. It's stored only in the app's local database, never in git.

---

## 8. Timer architecture and platform limitations

### 8.1 Model: timers are derived from timestamps, never counted

```
WorkoutClock (protocol)  → now(): Instant  (wall Date + bootID + continuous uptime)
SessionState (from events) holds:
   startedAt, pauses: [(start, end?)], rests: [(start, plannedEnd, actualEnd?)],
   extensions applied to current rest
Derived (pure functions, tested with a fake clock):
   total      = now − startedAt − Σ pauses
   rest       = Σ (rest.actualEnd ?? min(now, …)) − rest.start   (pause-aware)
   work       = total − rest
   restRemaining = currentRest.plannedEnd + extensions − now
```

The UI uses `TimelineView` and `Text(timerInterval:)` for rendering. Nothing ticks in the model.

**Clock robustness:**
- Each event records a wall time, a boot identifier (`kern.boottime`), and a continuous uptime (`mach_continuous_time`, which keeps counting while the device sleeps).
- If the boot ID is unchanged, elapsed time comes from the monotonic uptime, so it's immune to manual clock changes.
- After a reboot, it falls back to the wall-clock difference. That's the only option, and it's fine in Airplane Mode, where there's no network time correction anyway.

### 8.2 iPhone: what is and isn't possible

| Need | Mechanism | Limitation |
|---|---|---|
| Countdown visible while locked or in another app | **Live Activity** (Lock Screen + Dynamic Island) using `Text(timerInterval:)`. The system animates it with no app code running. | The app can't update its contents while suspended. It just counts to 0:00. Started and updated locally, with no push server. |
| Alert when rest ends while backgrounded | Local `UNNotification` scheduled for `plannedEnd`, `interruptionLevel = .timeSensitive`. It's rescheduled on +15/+30/skip. | Sound follows the silent switch. Time-sensitive needs the entitlement and your Focus settings. |
| Stronger "alarm-like" rest alert (optional) | **AlarmKit** (iOS 26) countdown alarms, which break through silent mode and appear on the Lock Screen. **[verify]** how they behave on a paired watch. | Probably too intrusive for 60-second rests. Offered as an opt-in setting. |
| Continuous background execution | **Not available.** iOS suspends the app. I'm deliberately not using silent-audio or location hacks: they drain the battery and are fragile. | All logic must tolerate being suspended at any moment. Timestamps already handle that. |
| Phone-side workout session | iOS 26 allows `HKWorkoutSession` on iPhone. **[verify]** whether it gives meaningful background runtime for strength workouts. | If it does, it's a bonus. The design doesn't depend on it. |
| App killed or phone rebooted | Events are persisted immediately. On launch, the app looks for a `status == active` session, rebuilds its state, and shows "Resume workout (42:10 elapsed)". | Stale sessions older than 6 hours ask before resuming. |

### 8.3 Apple Watch

- While the `HKWorkoutSession` is running, the app keeps running in the background. A real timer can fire the rest-end haptic (`WKInterfaceDevice.play(.notification)`), with a local notification as a backup.
- The display uses `TimelineView(.periodic)` and `Text(timerInterval:)`, so it stays correct on the Always-On (wrist-down) display.
- A disconnected watch doesn't change any of this. Its events go to its own store and outbox.

All of these limitations will be recorded in `docs/PLATFORM-LIMITS.md` once verified on device.

---

## 9. Localization and calendar strategy

### 9.1 Language switching inside the app (independent of device language)

- Strings live in **String Catalogs** (`Localizable.xcstrings`), with English and Persian.
- The root view injects `.environment(\.locale, Locale(identifier: lang))` and `.environment(\.layoutDirection, lang == "fa" ? .rightToLeft : .leftToRight)`. SwiftUI `Text` resolves localized keys using the environment locale, so switching is instant with no restart. **[verify]** this on iOS 26.
- Strings created outside views use a `L10n` helper that looks them up in the selected `.lproj` bundle. That covers notifications, Live Activity, widgets, the watch, and view-model text. The selected language is shared through App Group settings and the plan bundle sent to the watch.
- The fallback is iOS's per-app language setting (Settings → GymApp → Language), which also covers system UI such as photo pickers and share sheets.

### 9.2 Calendars

- Storage is always absolute `Date` values (§4.1).
- `AppCalendar` wraps `Calendar(identifier: .persian)` (ICU's arithmetic Jalali calendar, which matches the official Iranian calendar across any realistic range) or `.gregorian`. The `locale`, `firstWeekday` (Saturday for Persian), and time zone are set **explicitly**, never taken from the device. A Persian interface on a Gregorian-configured phone still shows Jalali dates.
- Month and year navigation, "this week/month" stats, and the history calendar all use `AppCalendar`. That way, week and month boundaries follow the calendar on screen: a Jalali month starts on the 1st of Farvardin, not March 1.
- **Planned tests:**
  - Nowruz boundaries for 1403→1404 and 1404→1405, including Esfand 29 vs. 30 in leap years.
  - Leap year 1403.
  - Weekly buckets that cross the year boundary.
  - A workout around local midnight or a time-zone change.
  - Round-trip conversion over ±50 years.
  - Device set to Gregorian/English while the app is in Persian, and the reverse.

### 9.3 Numbers and typography

- In Persian mode, numbers display in Persian digits (۰–۹) via `NumberFormatter` / `FormatStyle` with the `fa` locale, using the Persian decimal separator (٫).
- Input accepts Persian, Arabic-Indic, and Latin digits and normalises them. A custom numeric keypad is used for weight and reps entry.
- Mixed-direction strings like "۱۲ kg × ۱۲" use Unicode isolates, so the order doesn't jumble.
- Fonts: SF / SF Arabic (the system default, which handles Persian well) or bundled **Vazirmatn** for a more polished Persian look. Both work offline. I'll show you both in Phase 2.
- Swift Charts axes get checked in RTL.

---

## 10. MVP scope and development roadmap

I recommend splitting the large Phase 2 into **2a** and **2b**. That gets you a usable workout app in the gym sooner, and PDF import depends on your sample PDFs anyway.

| Phase | Scope | Acceptance criteria (summary) |
|---|---|---|
| **0. Setup** (½ day, after Xcode) | git init, XcodeGen project, package skeleton, CI-style `make test`, design tokens, verify all **[verify]** items | `swift test` and `xcodebuild test` are green. Platform-limits doc is written. |
| **2a. iPhone core** | Navigation, EN/FA + RTL + Jalali, SwiftData schema v1, manual plan editor (days, blocks, supersets/circuits, warm-ups, timed sets, reorder, archive), exercise library with local media import and transcoding, offline readiness, **active workout screen**, set/rep/weight logging, last-2 performances, rest/work/total timers, notifications + Live Activity, crash/reboot recovery, history (calendar, day detail, weekly/monthly), storage screen | The **offline scenario (§12)** passes in Airplane Mode on device. Kill the app or reboot mid-rest, and it resumes with correct times (±1 s). Every reducer and timer path has unit tests. The whole UI is checked in both directions. |
| **2b. PDF import** | PDFKit + OCR pipeline, normaliser, parser, review/correction UI, fuzzy library matching | Your sample PDFs parse into the golden JSON (after any expected manual fixes). Missing values are flagged and never filled. |
| **3. Watch** | Watch app, plan bundle transfer and readiness check, HK workout session, standalone workout, set entry (Digital Crown), rest haptics, outbox/merge, live mirroring | Watch-only workout with the phone switched off. Reconnect: both devices converge to identical history. Duplicate and out-of-order delivery tests pass. |
| **4. Progress** | Body weight and charts, progress photos (local-only, Face ID, comparisons), PR detection, configurable overload suggestions, progression charts | Photos never appear in an iCloud backup unless you opt in. PRs are correct on fixture histories. |
| **5. Advanced** | HealthKit export and heart rate, widgets, Google Drive folder backup (§15; photos separately opt-in, encrypted), export and import (CloudKit only if you later get a paid account), reminders, substitutions | Sync on/off never blocks local use. Interrupted-sync and conflict tests pass. Restoring from an export reproduces all data exactly. |

**Proposed priority for §16 extras:**
- **Must-have:** rest presets, supersets/circuits, warm-ups, PRs, notes, storage management, data export. Most are already in 2a/4.
- **High:** Live Activity (2a, because it's how the rest timer is visible), heart rate via the watch (3), widgets (5).
- **Medium:** Apple Health export, reminders, substitutions.
- **Later:** encrypted backup UI polish, CloudKit sync.

---

## 11. Testing approach

| Layer | Tooling | Examples |
|---|---|---|
| Domain/Core | Swift Testing, `swift test` (macOS, fast) | Reducer for every event type. Idempotent replay. Out-of-order merge. Timer math with a fake clock across pause, extend, reboot, and clock change. Progression rules. PRs. Jalali cases (§9.2). Digit normalisation. Parser golden files. |
| Persistence | Swift Testing + in-memory `ModelContainer` | Round-trip mapping, migrations V1→V2, soft delete, snapshot isolation (editing a plan doesn't change past sessions). |
| Media | Unit tests + fixtures | GIF→MP4 transcode, hash dedupe, integrity checker detects missing or corrupt files. |
| PDF/OCR | Fixture PDFs (text, scanned, RTL) | Extraction → normalised text → DraftPlan, compared against golden JSON. |
| Sync | Fake transport (in-memory, lossy, reordering, duplicating) | Convergence property tests: random event interleavings produce identical final state. |
| UI | XCUITest, both languages | Scripted workout flow. Launch argument `-simulateOffline` plus a real Airplane Mode device run. |
| Device | Manual checklist in `TEST-PLAN.md` | Lock screen and Live Activity, notification timing, watch wrist-down haptics, reboot recovery. |

---

## 12. Offline acceptance scenario

This is your scenario from §18 turned into a checklist, run on device at the end of Phase 2a and again on the watch in Phase 3:

1. Create or import a plan with at least 2 days, a superset, warm-ups, and a timed exercise.
2. Import media for every exercise. The plan shows "Ready offline ✓".
3. Turn on Airplane Mode (and turn off Wi-Fi and Bluetooth for the phone-only run).
4. Start the workout. Check the demo video plays, the last-2 performances show, and the trainer's targets are visible.
5. Complete at least 6 sets with different weights and reps, including one missed target.
6. Rest timer: start, +15, +30, skip. Let one rest expire while the phone is locked: the notification appears and the Live Activity counts down.
7. Skip an exercise. Navigate back and forth.
8. Force-quit the app mid-rest, then reopen: same exercise, same set, correct remaining rest.
9. Reboot the phone mid-workout, then reopen: the workout resumes and total time is correct.
10. Finish the workout. Check the summary's total, work, and rest durations.
11. Check history: every set, weight, skipped exercise, and note is there, with Persian and Gregorian dates correct.

---

## 13. Technical risks

| # | Risk | Impact | Mitigation |
|---|---|---|---|
| R1 | Xcode isn't installed and the CLT toolchain is broken | Blocks all work | Install Xcode (§1) |
| R2 | Persian OCR support in Vision, and messy Persian text layers in PDFs | PDF import quality | Early probe with your PDFs. Normaliser. Review UI is mandatory anyway. Manual-entry fallback. |
| R3 | Signing: with a free Apple ID, installed apps expire after **7 days** and iCloud/CloudKit isn't available (some other capabilities may be limited too **[verify]**) | Daily-use friction. No Phase 5 sync. | **Confirmed: free account.** Weekly re-install. Google Drive folder backup instead of CloudKit (§15). Schema stays CloudKit-compatible in case you upgrade. |
| R4 | iOS suspends apps, so there are no background timers | Late or missing rest alerts | Timestamp model + notifications + Live Activity (+ AlarmKit opt-in), documented |
| R5 | Watch suspended without a workout session | Missed haptics | HKWorkoutSession (§5.3) |
| R6 | Both devices writing to the same session | Inconsistent history | Event log + deterministic merge + property tests |
| R7 | SwiftData bugs or migration pain | Data loss risk | Versioned schema from V1, repositories behind protocols, migration tests, export as safety net |
| R8 | In-app language override doesn't reach system UI | Mixed-language screens | `L10n` helper + per-app language fallback |
| R9 | Exercise demo content: no backend, and the licensing of commonly copied GIF libraries is unclear | Empty library at start | Your own files plus URL download. Optionally seed names/instructions from an openly licensed dataset (e.g. *free-exercise-db*, Unlicense; license to be confirmed). |
| R10 | Scope | Never "done" | Strict phase gates. 2a delivers a usable gym app first. |

---

## 14. Decisions log

| Question | Answer (2026-11-28) | Effect |
|---|---|---|
| Devices | iPhone 13 (iOS 27.2.1), Watch SE 2nd gen (watchOS 26.6.1) | Targets iOS 26 / watchOS 26. No Dynamic Island, Always-On, or Apple Intelligence (§1.1). |
| Paid developer account | No | 7-day re-install. No CloudKit. Google Drive backup instead (§15). |
| Trainer PDF | Provided in `local/` (private, git-ignored) | Hybrid text-layer + OCR strategy (§7.1). |
| Exercise media | Seed from the public-domain *free-exercise-db* (Unlicense: two photos per exercise, played as a start↔end loop). You replace them with your own GIFs/videos over time. | Library is pre-filled for the plan's exercises. Media is committed only if public domain. |
| Repo | Python scaffold removed, git initialised, public GitHub repo | `local/`, IDE, and MCP config are git-ignored. Commits use the GitHub no-reply email. |

---

## 15. Sync without iCloud: Google Drive (replaces CloudKit)

You have one iPhone. The Watch syncs directly with it (§5) and never needs the internet. So what "sync" really needs to give you is **an off-device copy you can restore from**, plus a path to a second device later.

**Recommended: the app writes backups into a Google Drive folder through the Files app.**
- How it works:
  - You install the Google Drive app and, once, pick a folder (e.g. `Google Drive/GymApp Backups`) in a standard folder picker.
  - The app remembers access to it with a security-scoped bookmark.
  - After each finished workout, and at most daily, the app writes a **versioned backup archive** there: JSON for all records, the event log, and optionally media.
  - The Google Drive app uploads it whenever there's internet.
- Advantages:
  - **No Google sign-in code, no Google Cloud project, and no networking code in our app at all.** The app stays 100% offline, and the Drive app handles connectivity.
  - It works the same with any Files provider (Google Drive, Dropbox, OneDrive, a USB drive).
- Restore means picking an archive and importing it. Import is idempotent: everything is keyed by UUID and events are append-only, so restoring twice or merging two archives never duplicates anything.
- Progress photos are **excluded unless you turn them on**. When included, the archive is **encrypted with a password you choose** (AES-GCM, key derived with PBKDF2 via CommonCrypto). Google only ever stores ciphertext.
- **[verify]** that the Google Drive File Provider supports persistent folder bookmarks and writes. Fallback: a manual "Export backup → share sheet → Drive", which definitely works.

**Alternative, if we want true sync later:** call the Drive REST API directly with Google OAuth.
- It uses the hidden `appDataFolder` and has no SDK dependency.
- It needs a free Google Cloud OAuth client. Google can expire refresh tokens for apps in "testing" status after 7 days **[verify]**.
- More code and more moving parts, so I'd only do it if the folder approach turns out to be insufficient.

## 16. Resolved questions

1. **"H دستگاه"** is the **Hammer Strength row machine**. The library has "Hammer Strength Row (horizontal grip)" and "(vertical/neutral grip)" variants. The parser's alias table maps `H دستگاه` to it.
2. **Rest ranges** like `45–60` s: the timer defaults to the **maximum** of the range. It stays configurable in Settings (min / mid / max), and the trainer's range is always displayed.
