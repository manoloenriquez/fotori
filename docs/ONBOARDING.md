# Onboarding — design record (v0.4)

**Status:** implemented 2026-09-29 (plan reviewed by Codex first; findings triaged below). **Goal:** a new user understands, in about 15 seconds and without help, *I set a timer and a number of photos → Fotori takes them for me → I keep the ones I like*, then reaches the real camera and starts a first shoot with confidence.

---

## A. Current onboarding audit

| Piece | Where | What it does |
|---|---|---|
| Intro | `App/OnboardingView.swift`, shown as a `fullScreenCover` from `RootTabView` while `AppSettings.hasCompletedOnboarding` is false | One static screen: "Take photos without asking someone else." + three icon lines ("Set your phone down.", "Fotori automatically takes your photos.", "Pick your favorites…") + Continue. |
| Camera permission | `CameraPermissionPrimer` on the camera tab (`CameraModel.Status.permissionNeeded`) | Explains the camera before the system prompt; the prompt only comes from its button. Photos permission is deferred to export. **Keep as is.** |
| First-shoot hint | `CameraView.lensSelectorAndHint`, until `hasCompletedFirstShoot` | Data-driven sentence on the viewfinder: "After you tap Start you'll have 10 s to get into position. Fotori then takes 25 photos." Hidden during a shoot. **Keep** — it's the best contextual teaching in the app already. |
| Review teaching | none | Buttons are labelled (Reject · Favorite · Keep) and swipes show stamps while dragging, but nothing says the swipes exist or what Favorite is *for*. |
| Replay | none | |
| Persistence | `UserDefaults` via `AppSettings` (`onboarding.completed`, `onboarding.firstShootDone`) | Simple and adequate; reuse it. |

**What it teaches:** that the phone goes down and Fotori shoots. **What it fails to explain:** the three values the user must choose (Delay / Interval / Shots) and what they mean; that one tap produces *many* photos; that the photos stay in Fotori until reviewed; the review gestures; what Favorite means versus Keep. It is also text-only: nothing on it looks like the product.

## B. Comprehension gaps (likely first-tester confusion)

1. **"Is this just a camera?"** The camera screen looks like Apple Camera with a big Start button; nothing says *series*.
2. **Interval.** "1s / Interval" is the least familiar word. Delay is familiar from the system timer; Shots is obvious once you know it takes many.
3. **Where did my photos go?** They are not in Photos until exported. The auto-opened shoot mostly answers this; onboarding should say it once.
4. **Review gestures.** Discoverable only by dragging.
5. **Keep vs Favorite.** Both mean "not rejected". The only behavioural difference is that *Favorites are what you export* ("Export Favorites" is the review summary's primary action). That is teachable in one line, so the model stays; see §K12.

## C. Recommended experience

**Native animated walkthrough (3 short pages) → the existing permission primer → the real camera with its existing first-shoot hint → a one-time review hint on the first review.** (Option B for the intro, Option D for the in-product coaching; no video, no interactive fake shoot.)

Why not a video: it would show the 0.3 UI forever, can't follow Dynamic Type or localization, needs a caption track for VoiceOver, adds megabytes, and would need real photography of people. Why not the interactive demo: a fake shoot is a second, worse camera; the real camera is one tap away and the first real shoot *is* the interactive demo. Why not only contextual hints: the "many photos, then pick" idea has to land before the user sees a camera that looks like every other camera.

First launch:
1. **Set your shoot** (animated controls) — Continue
2. **Fotori takes the photos** (animated countdown + counter + filling strip) — Continue
3. **Keep the best** (animated swipes) — **Open Camera**
4. Camera tab → existing permission primer → system prompt → live camera with the first-shoot hint.
5. First review → one-time swipe hint overlay, gone on "Got it" or the first decision.

Skip is always visible on pages 1–2 (page 3's button already leaves). Skip counts as completed. Relaunching mid-intro restarts it (the flag is only written on Skip/Open Camera) — acceptable for a 15-second intro.

## D. Storyboard

Each page = a demo stage (the product is the visual) + a title + one line. Animations autoplay silently, loop, and never advance the page; the user controls pace.

| Page | Stage (loop) | Title | Line |
|---|---|---|---|
| 1 | 0.0–1.2 s: **Delay** highlighted, value steps 3s → 10s · 1.2–2.2 s: **Interval** highlighted (1s) · 2.2–3.2 s: **Shots** highlighted (25) · 3.2–4.6 s: **Start** pulses once · 4.6–5.5 s: hold | Set your shoot | Pick a delay to get into position, how often to shoot, and how many shots. |
| 2 | 0.0–2.4 s: countdown 3 · 2 · 1 on an abstract viewfinder · 2.4–5.6 s: counter 1/25 → 9/25, one frame drops into the strip per step, soft edge pulse per capture · 5.6–6.4 s: hold | Fotori takes the photos | Set your phone down and pose. Fotori counts you in and keeps shooting. |
| 3 | 0.0–1.6 s: top card slides right with **Keep** stamp · 1.6–3.2 s: next slides left with **Reject** · 3.2–4.8 s: next lifts up with **Favorite** heart · 4.8–5.8 s: hold on "3 favorites" | Keep the best | Swipe through your shoot. Favorites are the ones you export to Photos. |

Buttons: **Continue**, **Continue**, **Open Camera**; replay from Settings ends with **Done**. The short variant ("Set it. / Shoot. / Pick.") was considered and rejected: it relies on English terseness and doesn't name Delay/Interval/Shots, which are the actual things to learn.

Review hint (first review only): three labels around the photo — "← Reject", "Keep →", "↑ Favorite" — plus "Favorites are the ones you export." and **Got it**.

"Photos" sample content: abstract flat colour frames (no people, no stock, no bundled assets), the same visual language as the simulator's synthetic frames.

## E. UI specification

- Background `Theme.backgroundPrimary`; stage `Theme.backgroundElevated`, `Radius.large`, fills the flexible space (min 180 pt, shrinks first at large Dynamic Type); text block below it, left-aligned: title `.title.bold`, line `.body` `textSecondary`; page dots (accent for current); primary button full-width 50 pt, accent fill, `onAccent` text; Skip top-trailing as a plain text button (44 pt target).
- Stage 1 reuses `ShootParameterControl` (the real component) with hit-testing off, plus a simplified Start circle in the real accent; the highlighted control gets an accent underline.
- Stage 2: dark viewfinder rectangle, big rounded countdown numeral (`Font.countdown` scaled), counter in `cameraValue`, strip of small frames.
- Stage 3: stacked frames with the review screen's stamps (same symbols/colours: `Theme.keep`, `.destructive`, `.favorite`).
- Transitions between pages: `TabView(.page)` swipe; Reduce Motion → no slides inside stages; each stage renders its composed final frame (all values set + Start / "9 / 25" with a full strip / three small cards already stamped), page change cross-fades.
- Haptics: selection on page change; none on autoplay.

## F. Architecture

- `PhotoPilot/Onboarding/` (new folder; the old `App/OnboardingView.swift` moves here and is replaced):
  - `OnboardingView.swift` — pages, buttons, `Mode { firstRun, replay }`, reports `.completed/.skipped`.
  - `OnboardingDemos.swift` — the three stages, driven by `TimelineView(.animation)` + `DemoTimeline`.
  - `DemoTimeline.swift` — pure: elapsed time → frame state per page; `reduceMotion` → final frame. Unit-tested.
  - `OnboardingCopy.swift` — every string as `LocalizedStringResource` with a stable key (`onboarding.*`), backed by `Resources/Localizable.xcstrings`.
  - `ReviewHintOverlay.swift` — the one-time review hint.
  - `FirstRun.swift` — pure policy: `showsIntro`, `showsReviewHint(settings:, sessions:)`.
  - `ProductEvents.swift` — `ProductEvent` enum (onboardingStarted/Skipped/Completed, firstShootStarted/Completed) and a logger-backed recorder; the seam for future analytics, no SDK.
- `AppSettings`: add `hasSeenReviewHint` (key `onboarding.reviewHintSeen`). Existing `hasCompletedOnboarding` and `hasCompletedFirstShoot` are reused. **No `onboardingVersion` now**: a future materially-new intro can add its own key; adding a version field today buys nothing.
- `RootTabView`: presentation only (`fullScreenCover` bound to `FirstRun.showsIntro`); replay presented from Settings with its own local state, never touching the flag.
- `SettingsView` › About: **How Fotori Works** row.
- `PhotoReviewView`: overlay when `FirstRun.showsReviewHint`, dismissed by Got it or the first decision.
- `CameraView`: emits firstShootStarted / firstShootCompleted events (existing `hasCompletedFirstShoot` write site).
- `AppEnvironment`: `--ui-testing` also marks the review hint seen; new `--fresh-install` (DEBUG) keeps onboarding and hints unseen for onboarding UI tests.

## G. Existing-user migration

`hasCompletedOnboarding` is already `true` for everyone who opened 0.1–0.3 (TestFlight builds 2–3), so they never see the new intro; they can replay it from Settings. The review hint is shown only if `hasSeenReviewHint` is false **and** no photo in the library has ever been decided — so anyone who has already reviewed doesn't get it, without a migration step. The camera hint keeps its existing rule (`hasCompletedFirstShoot`).

## H. Accessibility

- Each page is one VoiceOver element group: title, then line; the stage is a single element with a static description of the whole demo ("Delay 10 seconds, interval 1 second, 25 shots, then Start") and `.updatesFrequently` off, so frames are never announced.
- VoiceOver running → stages render the final frame (same as Reduce Motion): animation adds nothing to a listener.
- Dynamic Type: text never truncates; the stage gives up height first; at accessibility sizes the page scrolls.
- Buttons ≥ 44 pt; Skip/Continue/Open Camera are real buttons with identifiers (`onboarding.skip`, `onboarding.next`, `onboarding.finish`).
- Contrast: white/secondary on near-black as elsewhere; accent only on fills with black text.

## I. Testing plan

Unit: `FirstRun` (fresh → intro; completed → none; review hint only when unseen and nothing decided; existing user with decisions → no hint), settings persistence of the new key across `AppSettings` instances on a private `UserDefaults` suite (completed/skip survive "relaunch"), `DemoTimeline` (frames at key times, loop wrap, Reduce Motion → final frame for any time).
UI (`--fresh-install`): onboarding appears; Continue ×2 → Open Camera → camera tab; Skip → camera; Settings › How Fotori Works → replay → Done → back in Settings; first review shows the hint, Got it hides it, reopening review does not show it again. Existing UI tests keep `--ui-testing` (onboarding and hint pre-seen).
Manual (device): small and large iPhone, Dynamic Type XXXL, VoiceOver order, Reduce Motion, first launch with camera undetermined → primer → prompt, camera denied, replay, TestFlight update from build 3 (no forced intro), fresh install.

## J. PRD changes

A new §3.10 "Onboarding (v0.4)" table (intro, permission sequencing, camera hint, review hint, replay, migration, accessibility) and the open questions below.

## Plan review triage (Codex, 2026-09-29)

| # | Finding | Verdict |
|---|---|---|
| 1 | The cover binding's setter marked onboarding done on any dismissal | **Accept** — setter is a no-op; only Skip / Open Camera write the flag. |
| 2 | `--ui-testing` pre-completes onboarding, so a fresh-install test can't exist | **Accept** — `--fresh-install` wins; relaunch persistence is unit-tested on a private defaults suite. |
| 3 | "Nothing decided" isn't durable (grid favorites don't set `reviewedAt`) | **Accept** — the hint decision is made once on the first review and persisted either way, so it can never reappear. |
| 4 | Review stamps are private to the review screen | **Accept** — extracted `ReviewDecisionStyle` / `DecisionStamp`, used by review, demo and hint. |
| 5 | New files need `xcodegen generate` | **Accept** (process). |
| 6 | Existing-user flag assumed, not verified | **Accept** — the flag has been written since the first build; plus a library with shoots now also counts as an existing user. |
| 7 | First-shoot events in `CameraView` miss future non-UI triggers | **Accept** — `FirstShootTracker` wraps `ShootFeedback`, which every trigger goes through; it also owns the `hasCompletedFirstShoot` write. |
| 8 | PRD still describes the old onboarding | **Accept** — PRD §3.10. |

## Code review triage (2026-09-29)

Codex timed out; the reviewer did a manual pass. (1) "`SpyFeedback` undefined" — **reject**: it lives in `PhotoPilotTests/Support/FakeCapturer.swift` and the test compiles and passes. (2) "Timeline restarts when Reduce Motion is toggled mid-intro" — **reject**: switching to still mode shows the final frame by design; switching back restarts a 6-second loop, which is invisible. (3) "Review-hint `.onAppear` guard is fragile" — noted, correct today.

## Verified on the simulator (2026-09-29)

All three pages animate as storyboarded; Reduce Motion shows still final frames (page 3 lays out Keep / Reject / Favorite side by side); at the largest accessibility text size the page text scales and scrolls while the demo keeps a fixed size; Skip lands on the camera with the first-shoot hint; the first review shows the swipe hint clear of the action buttons. 177 unit + 7 UI tests pass on iOS 27.

## K. Answers

1. **Format:** native SwiftUI walkthrough + contextual coaching. No video, no interactive fake shoot.
2. **Screens:** 3.
3. **Sequence:** intro (3 pages) → camera tab → existing permission primer → system prompt → camera with first-shoot hint; first review → review hint.
4. **Copy:** §D.
5. **Autoplay:** stage animations autoplay (silent, looping); pages never auto-advance.
6. **Skippable:** yes, Skip on pages 1–2, counts as completed.
7. **Replay:** Settings › About › How Fotori Works.
8. **Camera coachmark:** keep the existing first-shoot hint (it already names the delay and the count); no new coachmark.
9. **Review coachmark:** yes, one-time, non-modal overlay.
10. **Existing users:** not shown the intro; review hint suppressed if they've ever decided a photo.
11. **Onboarding version:** not now.
12. **Keep vs Favorite:** teachable in one line ("Favorites are the ones you export"), so no model change. **Flag:** Keep is effectively "reviewed, not rejected"; if testers still ask what Keep does, consider making review two-way (Reject / Favorite) with Keep as the implicit default.
13. **Core-product issues exposed:** (a) the tab is called **Sessions** while every other surface says **shoot** — rename the tab to "Shoots" in a follow-up; (b) **Interval** isn't self-explanatory on the camera; the parameter sheet should carry a one-line subtitle ("Time between photos") — cheap follow-up; (c) nothing on the camera itself says "series" — the first-shoot hint covers first use, which is acceptable.
