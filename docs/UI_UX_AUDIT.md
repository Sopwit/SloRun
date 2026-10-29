# Slorun UI/UX audit

Audited 2026-10-29. Scope: native iPhone Home, Plan, Run, Progress and Profile.
Architecture reference: ARCHITECTURE.md. Personal-Brain executable was unavailable;
the user-supplied workspace and local architecture resolved the repository. No engine,
persistence, HealthKit, training algorithm, Android, Watch or shared transport changes.

## Findings and incremental changes

| Screen | Before | After |
| --- | --- | --- |
| Home | Plain weekly summary, inline activity links/dividers, text-only CTA | Outlined weekly/activity cards, rounded hero, running-symbol CTA, shared headings and history action |
| Plan | Native list with plain error text and short Create Plan row | Symbol/text error feedback, 44-point labeled create action, shared spacing in summaries/workout rows |
| Run preparation | Repeated card decoration, mixed bordered action treatment | Shared surface cards and secondary actions, consistent rounded hero and bounded reading column |
| Active Run | Pace-first metrics, large pause/resume/finish, explicit interruptions | Preserved deliberately; added large-metric preview. No added dashboard clutter |
| Progress | Plain activity links, some section titles lacked heading traits | Shared accessible headings, activity cards, rounded totals and bounded reading column |
| Profile | Plain retry errors, placeholder-only name, standalone loading spinner | Consistent error/loading feedback and persistent name label; native photo/editor/save flow retained |

The original system already provided independent tab NavigationStacks, semantic backgrounds,
localization-compatible text, explicit no-data states, accessible combined run metrics,
large run controls, chart alternatives, native forms/dialogs and Reduce Motion countdown.
These are retained. The changes consolidate presentation without creating a parallel
navigation or state framework. Existing navy/light-blue brand is refined through rounded
hero typography, quiet outlined surfaces and restrained SF Symbols rather than replaced.

## Interaction-state review

- Empty: Home/Progress distinguish absent real runs; Plan distinguishes no active plan;
  Profile makes name/photo optional. Never manufacture production activity.
- Loading: photo preparation now uses shared textual loading feedback. GPS readiness
  retains its own model-specific explanation and explicit permission/check action.
- Error: profile and plan errors retain retry handlers; profile editor preserves unsaved
  input. Run save/recovery and storage retry remain feature-owned and unchanged.
- Success: shared success presentation exists in previews; actual save acknowledgment
  remains driven by existing feature contracts, not cosmetic state.
- Navigation: native five tabs and per-tab history remain. Home Free Run opens preparation,
  never recording. Plan-to-run intent and full-screen recording contracts remain intact.
- Focus: native field, nickname content type, word capitalization, Done submission,
  keyboard toolbar and cancellation retained. Physical keyboard/VoiceOver needs runtime QA.
- Responsive: flexible cards and 680-point reading columns; no fixed card heights or
  text-size cap. Native Lists/Forms retained for settings and training workflows.

## Remaining issues / acceptance limits

This is an incremental foundation, not a complete migration of every secondary screen.
Some detail/settings views still use local spacing and status styling. Training summaries
are text-dense and would benefit from task-based testing before information is removed.
Progress uses a menu period picker at accessibility sizes to avoid crowded segments; the
chart retains its textual fallback. Run preparation still exposes substantial
permission/recovery information, intentionally retained to preserve safety and contracts.

Real outdoor GPS, locked-device readability, physical VoiceOver, Switch Control, external
keyboard focus, increased-contrast visual review and all accessibility text sizes require
manual acceptance. Preview definitions are compile-checked, not proof of rendered layouts.
Simulator availability and validation results are recorded below after execution.

## Executed validation

- Final Debug simulator build: **passed** (`slorun-ui-debug-final.log`).
- Release generic iOS Simulator build: **passed** (`slorun-ui-release.log`).
- Existing hosted Swift Testing suite: **174 tests / 19 suites passed** on iOS 27.1
  iPhone Duo (`slorun-ui-tests.log`). No test regressions reported.
- `git diff --check`: passed. No separate lint configuration or package typecheck task
  exists; Xcode builds perform Swift type checking. Existing HealthKit deprecated API
  warnings remain in untouched HealthKitAdapter.swift.
- Initial compile caught a read-only Reduce Motion environment override in a new preview;
  removed the override and rebuilt successfully. No production animation was added.
- Runtime UI automation blocked: Computer Use reports `Sky Computer Use native pipe
  startup failed` and exposes no native apps. Simulator boot/install/launch succeeded,
  but available iPhone Duo display captures were black or transition-only, so they do
  not verify app layout. No rendered-screen or interactive-flow acceptance is claimed.
- Build/test logs are in `/private/tmp/` under the names above. Builds used
  `CODE_SIGNING_ALLOWED=NO`; device signing and iOS 17 runtime are not validated.

No commit or push. No dependency, project configuration, Android, Watch or shared source
edits. Future feature patterns are documentation only. Before release, run the manual
acceptance matrix in SLORUN_DESIGN_SYSTEM.md, especially Profile keyboard submission and
cancel, Plan create/review/cancel, Home-to-preparation, GPS denied/acquiring/ready, and
active pause/resume/finish/save retry in both appearances and accessibility sizes.
