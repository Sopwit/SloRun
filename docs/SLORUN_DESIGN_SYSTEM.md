# Slorun design system

## Identity

Minimal while running. Detailed after running. Slorun is calm before a run, legible
during it, and informative afterward. Retain the
established ink blue (#244A73 light / #8DB4DC dark), rounded hero numerals and generous
breathing room. Use real activity, never invented streaks, people or achievements.
Native tab bars, navigation stacks, lists, forms, pickers and dialogs are part of the
identity and preserve familiar iOS interaction, keyboard and accessibility behavior.

## Implementation

- `SlorunTheme`: accent, grouped background, surface, primary/secondary text, separator,
  success, warning and error roles. Semantic UIKit colors adapt to system appearance.
  Status colors supplement a symbol and meaningful text; never encode state by hue alone.
- `SlorunTypography`: rounded large-title hero, semibold title2 section, headline action,
  subheadline support. Use system Dynamic Type styles; no maximum text-size cap.
- `SlorunSpacing`: 4 / 8 / 12 / 16 / 24 / 32 points. Radius: 12 for controls, 16 for cards.
  Scroll screens center a maximum 680-point reading column. Lists keep native margins.
- `SlorunCard`: flexible vertical content, semantic surface and separator outline. No
  fixed height, shadow or interactive nesting. Navigation belongs to its enclosing link.
- `SlorunSectionHeading`: consistent typography and VoiceOver heading trait.
  Use `SlorunSection` for a divided group in a scroll view and native `Section` in lists
  and forms. Apply `slorunReadingColumn` to center and pad long-form scroll content.
- `SlorunPrimaryButtonStyle`: full-width primary action, minimum 64-point height; supports
  disabled and pressed states. Use one primary action for the current state.
- `SlorunSecondaryButtonStyle`: bordered surface, minimum 44-point target, pressed and
  disabled feedback. Full-width recording controls use the shared 64-point minimum.
  Native destructive controls retain their destructive role.
- `SlorunTextInput`: persistent label and native text field; feature owns validation,
  keyboard, focus, submission and storage. Do not truncate or normalize domain values here.
- `SlorunFeedback`: information/loading/success/warning/error with text and symbol or spinner.
  Feature owns retries and error lifetime. Empty screens use native ContentUnavailableView
  with an explanation and a nearby real next action. Never show success before persistence.

## Dialogs, navigation and feedback

Use native confirmationDialog for choices and destructive confirmation, alerts for blocking
errors, sheets for bounded editing and NavigationLink for detail. Provide Cancel and a
specific action verb. Preserve focus restoration and native dismissal. Do not create a
second custom modal system. Full-screen recording retains its existing cancellation,
finish confirmation, save retry and completion contracts. No design-system component owns
navigation, GPS, persistence, HealthKit or training state.

Keep labels visible, target sizes at least 44 points (64 during recording), decorative
symbols hidden from VoiceOver, metric labels/values/units combined, and headings discoverable.
Prefer vertical reflow to shrinking text. Charts retain textual data and accessibility-size
fallbacks. No new animation is introduced; the existing countdown respects Reduce Motion.
Use native focus rings and keyboard navigation; do not draw focus solely with color.

## Extensibility without feature implementation

Future city achievements and collectible badges can use cards with a symbol, title,
explicit earned/locked label and detail link. Events and weather recommendations can use
section headings and feedback cards with provenance/time and an explicit action. Social
profiles can reuse portrait and optional identity patterns; feeds can use ordered cards
and native detail navigation. Messaging should use a separate feature-owned list, composer
and delivery/error states. Define authentic data contracts and privacy boundaries before
building any of these. No placeholder tabs, fake counts or speculative models are added.

## Previews and acceptance

SlorunComponents.swift includes light, dark, accessibility5 galleries and
large active-metric previews. Named demo data feeds previews and fixture tests; its
source files are members of the app target. Existing feature previews remain.
Review on a narrow iPhone, both appearances, all Dynamic Type sizes, increased contrast,
VoiceOver, keyboard/Switch Control and Reduce Motion. Exercise empty history, GPS blocked,
photo loading/error, save failure/retry and plan creation/cancel. Compile success does not
establish physical-device usability; see UI_UX_AUDIT.md for this delivery's evidence.

`SlorunLayout` centralizes the 680-point reading width and minimum 44-point touch target.
Active recording uses the full screen with bottom safe-area controls. Elapsed time and
distance share a row at standard text sizes and stack at accessibility sizes. Current
pace has the strongest numerical hierarchy and average pace uses the tracker’s current
metrics. Display updates use monospaced digits. The live map retains its text summary.
See SLR_A001_VALIDATION.md for the iPhone 13 validation checklist and branding inventory.
