# Phase 8 — Native training plans and progress

## Baseline and scope

Started from clean Git commit `66d4cfb` with Phase 7 and 123 passing tests. Personal-Brain
CLI was unavailable; used the explicitly supplied workspace and inspected architecture,
Phase 7 validation, Plan/Home/Progress, RunStore, V1/V2/V3, RunGoal, preparation/completion,
engine/filter/session and tests. No repository-local AGENTS.md was present. No dependencies,
permissions, entitlements, Android or Watch changes. No commit/push or runtime installation.

## Generator version 1

Configuration retains experience, goal, 2–5 training days, 4/6/8/12 weeks, preferred weekdays,
start date and original time-zone identifier. The generator is deterministic; persisted plan
and workout UUIDs are generated once at creation, independently of the schedule algorithm.
Every calendar day has an explicit suggested workout or rest day.

Supported combinations:

| Goal | Beginner | Intermediate | Advanced |
| --- | --- | --- | --- |
| Build consistency | all offered durations/frequencies | same | same |
| Run 5K | 8/12 weeks, 3–5 days | all offered durations/frequencies | same |
| Run 10K | deferred | 8/12 weeks, 3–5 days | 6/8/12 weeks, 3–5 days |
| Improve endurance | 6/8/12 weeks, 3–5 days | same | same |

Preferred-day count must equal frequency with no duplicate/invalid weekdays. At most two
consecutive running days, including across weekly boundaries; five-day schedules allow three.
Invalid selections remain editable and show the reason before Review is enabled.

All targets use **minutes**, not implied fitness, pace or distance attainment. Initial easy
run duration: beginner 15, intermediate 20, advanced 25 minutes. Each week adds at most one
minute to the baseline, capped after eight increments. Every fourth week and the final week
reduce the baseline to 80% (integer minutes, minimum ten). A return from an easier week is a
return to the bounded baseline rather than an additional percentage progression. For goals
other than consistency, the last running day of each training week is Long Run (+5 minutes
beginner, +10 otherwise, cap 50). With four/five days, the second running day is Recovery Run
(baseline minus five, minimum ten); other days are Easy Run. Rest days have no duration target.

These are deliberately small generic schedules, not medically personalized prescriptions,
fitness assessments, race preparation guarantees or predictions. Labels 5K/10K express intent;
the duration schedule does not claim a runner will attain that distance. No intervals, heart
rate zones, pace prescriptions or adaptive workload based on unrelated runs.

## Calendar and statuses

Gregorian calendar, pinned to the original configuration time zone. Training weeks are seven
calendar days anchored on the selected start date, not locale week numbers. `Calendar` adds
days to local start-of-day; elapsed 86,400-second arithmetic is not used for scheduling.
DST tests exercise spring and autumn New York transitions. Travelling or changing the system
time zone does not move historical scheduled dates. Status evaluates today's start-of-day
in the plan zone. UI refreshes on foreground/view entry; Plan and workout details also handle significant-time
notifications. Date labels use the pinned zone too, avoiding preceding-day display after travel. No background scheduler or notifications.

Status precedence: Rest day → valid saved-run association Completed → explicit Skipped →
Missed before today → Available today → Upcoming. Rest does not inflate running completion.
Missed workouts stay on their dates. Pausing the plan freezes eligibility to prepare runs,
not the calendar; elapsed days may become missed. Finishing the schedule is distinct from
completing every workout. Ended schedules display an explicit ended/completed-schedule state
and cannot activate again; archive to free the active-plan slot.

## Lifecycle and storage

Create → Review → Save Draft or Activate. Activation and initial creation share a single
transaction; conflicting activation creates no hidden draft. Repeated creation with the same
ID/configuration is idempotent. Draft editing regenerates schedule only before activation and
only without existing associations/skips. Activated plans keep immutable configuration/dates.
Active → Pause → Resume; End and Archive requires confirmation. Archived plans retain schedule,
configuration and association history and cannot reactivate. Only one active plan may exist;
paused and draft plans may coexist. A corrupt active record still blocks replacement activation.

V4 copies V3 run/content definitions unchanged and adds StoredPlan and StoredWorkout. Original
V1/V2/V3 model definitions are preserved; migration plan/aliases move to V4. Explicit lightweight
V1→V2→V3→V4 chain, no database reset or replacement. Plan stores configuration JSON, generator
version, lifecycle, stable ID and creation date. Workout stores stable ID, plan UUID, day offset,
kind, suggested minutes, optional saved-run UUID and reversible skip flag. Older generator versions
are not reinterpreted silently; unsupported/corrupt metadata remains stored and is reported.
Refresh validates generated schedule metadata before presenting it. No route blobs are decoded
for calendar, Home, adherence or Progress queries.

TrainingStore and RunStore share one ModelContext with autosave disabled. Explicit save succeeds
before UI acknowledges changes. Save errors roll back and expose retryable errors; tests inject
failures before save. Run deletion clears matching workout run IDs in the same transaction as
run/content deletion. Missing or invalid run summaries never count as completed, even if an
orphan association remains after external corruption. Unreadable data is retained, not discarded.

## Actual-run contract

One saved Slorun run may link to **one scheduled running workout across all plans**. This is a
main-actor transaction invariant, checked before mutation; no external/cloud concurrent writer.
Repeated confirmation of the identical pair is idempotent. A different pair using an already
linked run, or replacing an occupied workout without removal, is rejected with an explanation.

Prepare Planned Run only selects the existing Run tab and supplies a duration goal. GPS checks,
countdown, RunSessionModel, RunTracker, local save and optional Health export remain authoritative.
Tapping Prepare does not complete anything. A pending plan context is visible and can be cleared
with Use Free Run Instead. After save, Associate with Planned Workout opens explicit saved-run
confirmation. It does not create/export another run. Existing runs may be selected manually,
including for past workouts; no date/target achievement is inferred. Association measures
participation, not completing the suggested distance/duration. Removing an association preserves
the run and Health data. Skip is explicit/reversible and cannot coexist with a valid association;
linking an actual run clears skip. Rest days cannot link runs.

Pending preparation is in-memory UI intent, not an in-progress workout recording or durable
completion queue. After termination, manually associate the saved run if needed. Unfinished
recordings retain the existing no-crash-recovery limitation.

## Home, Progress and UI

Home replaces the sample plan card with the active plan, next today/upcoming workout and status;
without a plan it links to create/resume. Existing real recent runs/weekly totals remain.
Progress separates plan adherence summaries (total and training-week linked workouts, historical
plans) from actual saved-run distance, active duration and records. Plan detail shows each week's
linked versus planned workouts. No sample plan/run enters production calculations.

Native Form/List/navigation/confirmation dialogs, semantic colors and existing deep-blue tint.
No new animation, so Reduce Motion does not require a custom path. Layouts wrap in native stacks;
VoiceOver receives text labels/statuses rather than color-only distinctions. No text-entry fields
or keyboard interception. Empty, unavailable, validation-error and ended-plan states are explicit.
Local queries are synchronous; startup uses the existing storage-unavailable/retry gate rather
than displaying a fictitious asynchronous loading state. Full hardware accessibility acceptance
is pending.

## Verification evidence

Final native suite: **149 tests in 17 suites passed**, 2.292 seconds test execution.
All **123 existing tests remain unchanged**; **26 new test functions** include parameterized
experience, goal, frequency and DST variants. Coverage includes generation bounds/invalid
combinations, day/rest scheduling and week boundaries, lifecycle/single-active enforcement,
explicit/idempotent/one-to-one links, deletion/missing-run reconciliation, skip/undo, disk
restart, V3 disk migration with goals/routes/splits/Health UUID, corrupted metadata and duplicate
references, failed transaction rollback, draft editing, Home/Progress shared summaries and
unchanged Health checkpoints. Existing on-disk V1 and V2 migration tests now traverse V4.
GPS and Health authorization are not used by unit tests; injected dates/calendars and temporary
stores provide deterministic fixtures.

- Debug build and complete tests: **TEST SUCCEEDED**.
- Release iPhone simulator build: **BUILD SUCCEEDED**.
- Swift 6: no new concurrency diagnostics. The same two existing Phase 5 HealthKit API
  deprecations remain (`addSamples` and exact-duration HKWorkout initializer).
- `git diff --check`: passed.
- SHA-256 comparisons: project.pbxproj, Watch target/scheme, Shared contracts, mirroring and
  Watch tests match their initial bytes. No Watch SDK/runtime inspection or installation.
- V1/V2/V3 model definition blocks match HEAD exactly; only V3 migration-plan/aliases moved.

Logs retained in `/private/tmp/slorun-phase8-tests-final.log`,
`/private/tmp/slorun-phase8-debug.log` and `/private/tmp/slorun-phase8-release.log`.
Debug's final source is verified by the successful test build; the earlier standalone Debug
build also succeeded. These simulator builds include the unchanged embedded Watch dependency;
no physical-device signing/install acceptance is claimed.

### iOS Simulator observations

Device Hub's installed iPhone Duo / iOS 27.1 simulator was used. Existing Phase 7 synthetic
runs survived the V3→V4 production-store upgrade with their original goals/metrics.

1. Home kept two real persisted simulator runs and showed no active-plan entry. Plan's empty
   state offered Create Plan. No sample plan appeared in production.
2. Creation: Beginner, Build consistency, four weeks; changed frequency from three to four.
   Leaving only three weekdays showed `Choose exactly 4 different training days` and disabled
   Review. Selecting Friday corrected the configuration (Mon/Wed/Fri/Sat).
3. Review displayed the generated first-week easy/recovery/rest schedule before activation.
   Activate acknowledged Active, Week 1 of 4, 0/16 workouts linked. Pause showed Paused;
   restart retained it in previous plans, and Resume restored Active without shifting dates.
4. Prepare Planned Run opened existing preparation with Recovery Run / ten-minute duration
   goal, explanatory pending context, and GPS-gated disabled Start. Temporary Allow Once was
   used only for synthetic coordinates. No Health permission was requested.
5. A synthetic three-meter/second CoreSimulator stream passed ordinary GPS readiness/countdown.
   Active UI showed real adapter-accepted distance and elapsed duration. Explicit Pause →
   Finish → Finish Run saved one run: displayed 0.10 km / 0:33 / 5:43 min/km, ten-minute goal
   **not reached**, Not added to Apple Health.
6. The saved-run association required opening the picker, choosing that exact run, and Confirm
   Association. It did not save/export another activity. The plan counted participation while
   the recorded goal remained not reached.
7. Attempting to associate that run with another workout showed `This run is already associated
   with a workout. Remove that association first.` Selecting the older 0.65 km saved run
   manually succeeded after its own confirmation.
8. Final-build reinstall/relaunch preserved Active, 2/16 linked, current week 2/4, and three
   saved runs. Home and Progress agreed; recorded totals were 2.35 km and 12:37 active time.
   These totals use underlying metrics rather than sums of rounded row labels.
9. Weekly schedule showed Wednesday Missed, Thursday Rest day, Friday Completed and Saturday
   Completed. Removing Saturday's association required confirmation, returned Upcoming and
   retained the recorded run. Skip → Skipped and Undo Skip → Upcoming worked. After this
   cleanup, only Friday retains the explicitly confirmed planned-run association. The final
    installed build was relaunched again: Home showed 1/16 linked (week 1/4), Saturday Upcoming,
    and the same three saved runs, confirming unlink persistence as well.
10. Compact and wider Progress layouts were visually inspected. Native labels, validation
    errors, confirmation dialogs and status text were inspected through accessibility output.
    The simulator exposed a next-workout navigation identity issue; the detail now freezes the
    chosen workout ID so a changing next suggestion cannot replace the open detail. Final build
    retained Saturday's identity when its association was removed. Picker VoiceOver hint was
    corrected, and post-save association now has a visible success label.

Synthetic GPS was cleared. Three synthetic local activities and the validation plan remain
in the simulator; no personal sensor data or Health export was used. Full Dynamic Type,
VoiceOver interaction, external keyboard focus, dark appearance and physical GPS/background
acceptance remain unchecked. Simulator results do not establish physical-device acceptance.

### Phase 8 file manifest

Created (7):

- `Slorun/Core/Training/TrainingPlan.swift`
- `Slorun/Features/Plan/TrainingNavigation.swift`
- `Slorun/Features/Plan/TrainingWorkoutDetailView.swift`
- `Slorun/Persistence/Models/RunSchemaV4.swift`
- `Slorun/Persistence/TrainingStore.swift`
- `SlorunTests/Training/TrainingPlanTests.swift`
- `docs/PHASE8_VALIDATION.md`

Modified (9):

- `Slorun/App/AppRootView.swift`
- `Slorun/Features/Home/HomeView.swift`
- `Slorun/Features/Plan/PlanView.swift`
- `Slorun/Features/Progress/ProgressView.swift`
- `Slorun/Features/Run/RunCompletionView.swift`
- `Slorun/Features/Run/RunPreparationView.swift`
- `Slorun/Persistence/Models/RunSchemaV3.swift` (migration plan/aliases moved; models frozen)
- `Slorun/Persistence/RunStore.swift`
- `docs/ARCHITECTURE.md`

RunTracker, LocationService, LocationFilter, RunSessionModel, RunGoal, maps, Health export code,
Watch files and all existing tests are unchanged. Working tree consists only of these Phase 8
changes. No commit or push.

## Physical iPhone acceptance remaining

- [ ] Upgrade a populated device V1/V2/V3 database, inspect goals/routes/Health checkpoints.
- [ ] Create/review/edit/activate/pause/resume/archive and restart through all lifecycle states.
- [ ] Perform a real planned run; verify GPS, manual/auto pause, milestones, local save and
      optional Health export remain unchanged, then explicitly link/unlink.
- [ ] Delete a linked run and verify completion disappears without modifying Apple Health.
- [ ] Test midnight/foreground, travel, DST and system calendar changes.
- [ ] Dynamic Type accessibility sizes, VoiceOver navigation, keyboard focus, dark appearance,
      Reduce Motion, compact/wide layouts and physical background behavior.
- [ ] Review the generic schedule's suitability with actual users; no fitness outcome is promised.

## Known limitations / next phase

No adaptive rescheduling, interval prescription, notifications, recovery of unfinished recordings,
cloud/account sync, coaching or Watch changes. Pinned time zones intentionally do not follow travel.
Corrupt plans are retained/reported; advanced repair tooling is deferred. The local mutation
boundary assumes one app writer, consistent with the current architecture. Large multi-year plan
collections currently load their small schedule rows together, while route payloads remain faulted.
Recommended next phase: physical iPhone acceptance and accessibility/reliability hardening before
expanding training modes. Stop after Phase 8; no next phase started.
