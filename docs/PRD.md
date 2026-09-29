# Fotori — Product Requirements Document

**Status:** v0.4 — v0.3 plus a native onboarding walkthrough and first-use hints (`docs/ONBOARDING.md`). v0.3 — v0.2 plus the Photo Intelligence layer (Picks, Moments, Search) built and unit-tested behind a development flag (see `docs/PHOTO_INTELLIGENCE.md`). Real-camera paths not yet run on hardware.
**Last updated:** 2026-09-27
**Audience:** coding agents and contributors. Read this, then `AGENTS.md` and `docs/ARCHITECTURE.md`, before changing anything.

> Naming: the product is **Fotori** (renamed from PhotoPilot on 2026-09-28; a design brief once called it "Posely"). Everything user-facing says Fotori: display name, in-app text, spoken cues, permission prompts, privacy policy. **Internal identifiers keep the old name on purpose:** the Xcode project, targets, scheme and module (`PhotoPilot`), the source folders, the log subsystem, and the bundle id `com.manoloenriquez.photopilot` (changing it would create a new App Store Connect app, orphan the TestFlight history, and drop existing users' shoots, which live in the bundle's container). Do not rename those without being asked.

---

## 1. Product

**One line:** your personal photographer. Put the iPhone down, walk into frame, and Fotori takes many good photos of you; then it helps you find the few worth keeping.

**Problem.** Solo travellers, couples, outfit and lifestyle creators want lots of photos of themselves without asking a stranger. The system Camera's timer takes one shot (or a burst) and dumps everything into the Photos library, where reviewing 150 near-identical frames is slow.

**Solution.** A camera built around a *photoshoot*: countdown, automatic capture at an interval, photos kept in an app-owned session, and a fast swipe review that ends with only the keepers exported to Photos.

**Inspiration, not a clone.** Functionally like Lens Buddy. Visually closer to Apple Camera, Halide, Kino and Darkroom. Must not look like Lens Buddy.

### Users
- Solo travellers and everyday users taking photos of themselves.
- Couples and small groups (future modes).
- Fashion / outfit / lifestyle creators who shoot dozens of variations.

Not a pro manual-camera app. Advanced controls stay secondary.

### Principles (in priority order)
1. Camera reliability  2. Capture speed  3. Correct orientation  4. Image quality  5. Low UI latency  6. Battery and memory efficiency  7. Clean architecture  8. Pleasant UX.

When in tension: fewer controls over more; familiar iOS patterns over novel ones; the photograph over metadata.

### Hard constraints
- Native iOS only: Swift, SwiftUI, AVFoundation, PhotoKit, ImageIO (Vision later). No React Native / Flutter / web.
- No backend, no accounts, no third-party packages. All photos and metadata stay on device.
- Nothing is written to the user's Photos library except when the user explicitly exports.
- No core camera, session, review or export feature may ever sit behind a paywall.

---

## 2. Core workflows

The two signature interactions, which get the most design care:

1. **Starting and managing a shoot from a distance.** Launch → camera is the default screen → pick a preset or adjust Delay / Interval / Shots → Start → walk into frame during the countdown → automatic captures → DONE → the shoot opens. The user is usually 2–5 m away and, with the rear camera, **the screen faces away from them** — so what they *hear* matters as much as what the screen shows.
2. **Reviewing a large shoot fast.** Open session → Review → swipe or tap Reject / Favorite / Keep per photo, undo freely → completion summary → export favorites, delete rejects.
3. **Taking another set.** From the shoot or the review summary → Continue Shoot → camera with the last settings and framing restored → new photos join the same shoot → review picks up at the first new photo.

---

## 3. What is built (v0.1)

Legend: ✅ built and verified on simulator · 🔶 built, needs physical iPhone · ⏳ not built

### 3.1 Camera
| Requirement | Status | Notes |
|---|---|---|
| Launch straight into camera | ✅ | Camera is the default tab. |
| Live full-screen rear preview | 🔶 | `CameraEngine` actor + `CameraPreviewView`. Simulator shows an explicit "needs a physical iPhone" state. |
| Front/rear switch without losing app state | 🔶 | Input swap inside one session; rolls back the old input on failure. |
| Lens selector (0.5×/1×/2×/3×/5×), only lenses that exist | 🔶 | Computed from `virtualDeviceSwitchOverVideoZoomFactors`, `secondaryNativeResolutionZoomFactors`, `displayVideoZoomFactorMultiplier`. No device-model tables. Logic unit-tested. |
| Pinch zoom (capped at 10×) | 🔶 | |
| Tap to focus/expose, long-press AE/AF lock, indicator | 🔶 | Mirrors Apple Camera behaviour. |
| Exposure compensation | 🔶 | In the camera options sheet. |
| Grid | ✅ | Toggle on the viewfinder, persisted. |
| HEIF / JPEG, 12 MP-class default | 🔶 | HEIF when HEVC is available, else JPEG. Resolution tiers Standard / High / Maximum. Selection logic unit-tested. |
| Orientation follows the device (landscape tripod → landscape photo) | 🔶 | `RotationCoordinator` read per capture. UI is portrait-locked. |
| Mirror front photos (setting) | 🔶 | |
| Interruption / runtime error / disconnect handling | 🔶 | Events surface as status text; media-services reset restarts the session. |
| Camera permission primer before system prompt | ✅ | `CameraModel.Status.permissionNeeded`. |
| Flash | ⏳ | Deliberately deferred: disables zero-shutter-lag and can't be verified without hardware. |
| Level / horizon indicator | ⏳ | Deferred to after device sign-off. |
| 24/48 MP, RAW, ProRAW, Live, Portrait | ⏳ | Architecture allows it (`ResolutionTier`, `CameraConfiguration`). Only tiers exist today. |

### 3.2 Shoot engine
| Requirement | Status | Notes |
|---|---|---|
| Delay: Off / 3 / 5 / 10 s / custom 1–60 s | ✅ | |
| Interval: Fast / 0.5 / 1 / 2 / 3 / 5 s / custom 0.5–60 s | ✅ | Start-to-start; capture latency is subtracted from the wait. |
| Shots: 10 / 25 / 50 / 100 / Unlimited / custom 1–1000 | ✅ | Fresh-install default **10 s · 1 s · 25** (v0.2: 3 s was too short to put the phone down, walk 3–5 m and pose). Existing users keep their saved values. Unlimited is listed last; its footnote says it runs until Stop. |
| Presets Quick / Outfit / Travel / Custom | ✅ | Quick 3 s·0.5 s·25 (arm's length); Outfit 10 s·1 s·50; Travel 10 s·2 s·25. Editing any value shows Custom. |
| Explicit state machine | ✅ | `idle → countdown → shooting ⇄ paused → finishing → finished`. |
| Impossible to run two shoots at once | ✅ | One task slot; `start()` throws `.busy`. |
| Stop lets the in-flight capture finish and save | ✅ | Run task is never cancelled; only the sleep is. |
| Never an unbounded capture queue | ✅ | Capture-then-sleep; saves capped at 3 in flight; "Interval limited by device" hint when camera or disk can't keep up. |
| Interruption → pause → resume/stop | ✅ | Failures during an interruption don't count toward abort. |
| Backgrounding ends the shoot and drains saves | ✅ | Inside a background task. `.inactive` (banners, Control Center) is ignored. |
| Abort after 3 consecutive capture or save failures; disk-full; session deleted mid-shoot | ✅ | Each ends with a clear reason. |
| Storage check before start | ✅ | Needs the estimate plus 200 MB headroom. |
| Shoot feedback (see 3.7) | ✅ | No haptics during countdown or capture — the phone is on a tripod. |
| Screen stays awake on the camera | ✅ | |

### 3.3 Sessions and storage
| Requirement | Status | Notes |
|---|---|---|
| Each shoot becomes a session; nothing auto-exported | ✅ | |
| Library of sessions, grouped by day, with cover photo | ✅ | Default titles use the time of day ("Photoshoot — 9:42 PM"); the day grouping already shows the date. Continue Shoot never renames. |
| Rename, delete, shoot info (counts, duration, storage, settings used) | ✅ | |
| Photos as files in the app container, metadata in JSON | ✅ | `Application Support/Sessions/<uuid>/{manifest.json, photos/, thumbs/}`. |
| Crash-safe persistence | ✅ | Write photo → thumb → manifest; delete files → manifest; `reconcile` on load adopts orphans, drops missing, regenerates/prunes thumbnails, quarantines corrupt manifests. |
| Storage used, manage and delete sessions | ✅ | Settings → Storage. |

### 3.4 Grid and review
| Requirement | Status | Notes |
|---|---|---|
| Grid smooth at 500+ photos | ✅ | 400 px JPEG thumbnails, lazy grid, bounded `ImageLoader`, never full-res decodes. Not yet profiled on device. |
| Multi-select, select all, favorite, export, delete | ✅ | Material selection bar. |
| Favorites filter, sort by capture time | ✅ | |
| Full-screen swipe review: left Reject, right Keep, up Favorite, plus buttons | ✅ | Full-screen cover so iOS swipe-back can't steal right swipes. |
| Momentum-based decisions, subtle tilt, calm exits, haptics | ✅ | Apple's projection function on release velocity. |
| Undo without confirmation dialogs | ✅ | Toast "Photo rejected · Undo". Decisions persist immediately and in order. |
| Progress "47 / 163" + thin progress line | ✅ | |
| Resume a half-finished review | ✅ | Every decision is persisted (`reviewedAt`, including Keep). Review visits undecided photos only, wherever they are, so after Continue Shoot it starts on the first new photo. Position reads "decided + 1 / total". |
| Completion summary: favorites / kept / rejected, then View favorites, Export favorites, Delete rejected, Return | ✅ | Only permanent deletion asks for confirmation (setting). |

### 3.5 Export
| Requirement | Status | Notes |
|---|---|---|
| Export one / selected / favorites / all | ✅ | "All" and "favorites" skip rejected photos. |
| Add-only Photos permission, asked only on export | ✅ | Shooting works with Photos denied. |
| Progress, success and partial-failure reporting with Retry | ✅ | Batches of 20; stops at the first failed batch. |
| No duplicates on double-tap or re-export | ✅ | Asset identifiers stored per batch; re-export shows "Already in Photos · Export again". Known limit: a crash between a batch succeeding and saving its ids can duplicate at most 20. |

### 3.6 Settings and onboarding
| Requirement | Status |
|---|---|
| Camera: default camera, remember last lens, format, resolution, grid, mirror front | ✅ |
| Shoot feedback: Voice guidance, Shoot sounds (two toggles, both on by default) | ✅ |
| General: Haptics (UI only) | ✅ |
| Gallery: open session after shoot, confirm deletion | ✅ |
| Storage: used, manage, delete all | ✅ |
| About: version, privacy statement | ✅ |
| Onboarding, no account (see 3.10) | ✅ |

### 3.7 Distance shooting and feedback (v0.2)
| Requirement | Status | Notes |
|---|---|---|
| No "Tripod Mode": the active shoot *is* the distance view | ✅ | Tab bar, presets, values, lens selector and top controls disappear on Start. |
| Countdown: huge numeral + GET READY on the viewfinder; plate below with shots and pace | ✅ | |
| Shooting: status word, ~100 pt count / target, time left, Stop with progress ring | ✅ | Unlimited: "Tap Stop to finish". |
| States colour-coded: countdown accent, shooting red, paused amber, done green, stopped red | ✅ | |
| Landscape photos: mount the phone sideways and the photos come out landscape and upright | 🔶 | Capture orientation follows the device (`RotationCoordinator`); the UI stays portrait-locked like Apple Camera. |
| Landscape setup reads upright: camera glyphs, lens labels, the shoot button's contents, the countdown and the status plate all turn with the mount | 🔶 | `MountOrientation` → `\.mountRotation` environment; layout doesn't move, glyphs do. In landscape the plate sits on the viewfinder. Needs a device to rotate. |
| Capture pulse: soft edge ring after each photo, **rear camera only**, never a flash | ✅ | Front camera would light the subject and shift exposure. |
| Completion: DONE · N photos ("N more · M in this shoot" after Continue) held 4 s, then opens the shoot if the setting is on | ✅ | "Done" or "View shoot" act immediately. |
| Shoot-ending failure: SHOOT STOPPED · plain reason · N saved; never auto-opens | ✅ | Storage full / Camera stopped working / The shoot was deleted. |
| Interruption: PAUSED immediately (the interval sleep is cancelled), spoken, Resume / Stop | ✅ | Pause is not a user control; it only appears when the system pauses the camera. |
| Voice: "Starting in N seconds" (delay ≥ 5 s), "Halfway" (≥ 20 shots), "Five left" (≥ 15), every 25 for Unlimited, "Done. N photos." / "Stopped. N photos." / "Shoot stopped. <reason>." / "Paused." / "Resuming." | ✅ | Pure rules in `ShootCues`, unit-tested. |
| Sounds: beeps on 3-2-1, start tone, done / stopped tones | ✅ | Generated in memory; no bundled assets. |
| Audible with the ringer switch off | ✅ | Playback audio session mixed with other audio. The user started a hands-free shoot and cannot see the phone. |
| Turn audio off from the camera | ✅ | Speaker button on the viewfinder: **Voice & sounds** (default) · **Sounds only** · **Silent**. Maps onto the two Settings toggles, which stay for fine control. The button turns accent when Silent. |
| Silent really is silent | 🔶 | In **Silent**, Fotori asks iOS to suppress its shutter where the law allows. With sounds on, the tick replaces the shutter. Voice-only (a Settings combination) keeps iOS's shutter so every photo still has a cue. Where suppression is not allowed (e.g. Japan, Korea) iOS's shutter always plays. |
| Capture tick **replaces** the system shutter where iOS allows suppression; where it doesn't (e.g. Japan, Korea) the system shutter plays and nothing is added | 🔶 | `isShutterSoundSuppressionSupported` check per capture; never two sounds per photo. Needs a device. |
| First-shoot hint on the viewfinder ("After you tap Start you'll have 10 s…") until the first shoot saves photos | ✅ | |

### 3.8 Continue Shoot (v0.2)
| Requirement | Status | Notes |
|---|---|---|
| Continue from the shoot's grid and from the review summary | ✅ | Grid: [Continue Shoot] + [Review N new] while photos are undecided; [Summary] + [Continue Shoot] once all are reviewed. |
| Camera restores the last run's delay / interval / shots (editable) | ✅ | |
| Camera restores side and exact zoom of the last photo | 🔶 | Numeric `lensDisplayFactor` per photo. Not exposure or focus. |
| "Adding to <shoot>" pill with ✕ to start a new shoot instead | ✅ | |
| New photos append to the same shoot, numbered after the highest sequence on disk; earlier photos and decisions untouched | ✅ | |
| A continued run that saves nothing leaves the shoot exactly as it was | ✅ | `abandonRun` restores configuration and run count. |
| The target shoot cannot be deleted while a shoot is writing to it, including during the countdown | ✅ | |
| Duration = time spent shooting across runs, not the gap between them | ✅ | |
| No separate "run" model | ✅ | Decision: two optional scalars on `Session` solve duration and settings; add a run record only when a feature needs per-run data. |

---

## 4. Design system

Defined in `PhotoPilot/DesignSystem/`. Use tokens; never literal colours or arbitrary paddings.

- **Colour:** black / near-black surfaces everywhere (the camera is always dark). Off-white text at three emphasis levels. One accent, butter yellow `#F2D77A` (`Theme.brandAccent`), used sparingly: active states, selected preset, progress, primary buttons. State colours: destructive red, favorite pink, keep green.
- **Spacing:** 4 · 8 · 12 · 16 · 24 · 32 (`Theme.Space`). **Radius:** 8 · 14 · 22 (`Theme.Radius`). Minimum touch target 44 pt.
- **Type:** system fonts only. Camera values use rounded, semibold, monospaced digits so the number outweighs its label.
- **Materials:** translucent only for floating controls over content (viewfinder buttons, lens selector, toast, bars). No nested glass, no decorative blur.
- **Motion:** springs only. `settle` (no bounce) by default, `quick` for small changes, `flick` (slight bounce) only after a gesture that carried momentum. Reduce Motion swaps springs, tilt and numeric rolls for cross-fades.
- **Haptics hierarchy** (`Haptics`): selection for choosing a value or lens, medium impact on Start, rigid on Stop, light on review decisions, success on completion. Never on every tap.
- **Components:** `CameraControlButton`, `ShootParameterControl`, `LensSelector`, `ShootButton`, `ShootProgressView`, `SessionCard`, `PhotoThumbnail`, `ReviewActionButton`, `BottomActionBar`, `Toast`, `EmptyState`, `ThinProgressBar`, `PressableButtonStyle`.

**Avoid:** gradients, glowing or neon controls, dashboard cards, text inside every icon button, fake metrics, "AI powered" labels, oversized headers, dozens of chips.

---

## 5. Architecture summary

Full detail in `docs/ARCHITECTURE.md` and `AGENTS.md`.

- `CameraEngine` (actor) owns `AVCaptureSession`; SwiftUI only sees `CameraModel`.
- `PhotoCapturing` is the seam between the shoot loop and the camera. `SimulatedPhotoCapturer` (DEBUG + simulator only) makes the full loop testable without hardware.
- `ShootEngine` (main-actor, `@Observable`) is the single owner of shoot state. Any future trigger (Watch remote, voice) must call its `start` / `stop`.
- `SessionStore` (actor) owns manifests; `PhotoFileStore` does byte I/O off the main actor; `SessionLibrary` is the UI cache fed by store events.
- Data model: `Session { id, title, createdAt, endedAt, configuration (latest run), photos, schemaVersion, shootingSeconds?, runCount?, activeRunStartedAt? }` and `SessionPhoto { id, sequence, capturedAt, fileName, thumbnailFileName, pixelWidth, pixelHeight, cameraPosition, lensLabel, lensDisplayFactor?, isFavorite, isMarkedForDeletion, exportedAssetIdentifier?, reviewedAt? }`. New fields must be **Optional** (synthesized `Codable` only tolerates missing keys for optionals) so old manifests still decode; `schemaVersion` stays 1.
- Feedback: `ShootEngine` reports events to a `ShootFeedback`; `ShootCues` (pure) decides what is said or played; `ShootAnnouncer` plays it. Any future trigger (Watch, voice, Bluetooth remote) goes through `ShootEngine.start(_:continuing:…)` / `stop()`.
- Scale (measured on the simulator, 1 000-photo session): manifest ≈ 270 KB, append ≈ 4 ms each, load 27 ms, deleting 500 photos 0.15 s.
- Swift 6, strict concurrency, main-actor-by-default app target. iOS 18+, iPhone only, portrait UI.

---

## 6. Quality bar and verification

- **Tests:** 174 Swift Testing unit tests (shoot engine on a manual clock, session store crash safety, review logic, export selection, lens presets, format selection; v0.3: sidecar store, image signals, clustering on synthetic matrices, ranking, verdict validation, keyword parser, search executor, coordinator on fakes, one real-Vision fixture test) and 4 XCUITests (whole loop, Continue Shoot, Picks flow with the development flag).
- **Commands:** see `README.md`. Validate with the full `xcodebuild … test` before every commit.
- **Reviews:** each phase went through an independent Codex review with accept/reject triage (owner's standing rule; max two rounds).
- **Physical device:** `docs/DEVICE_TESTING.md` is the required checklist. Nothing in 3.1 marked 🔶 counts as done until it passes there.
- A screen is not done when it merely works: check spacing, safe areas, empty/error/loading states, long titles, large counts, interruptions and Reduce Motion.

---

### 3.9 Photo Intelligence (v0.3, behind a development flag)
Design record: `docs/PHOTO_INTELLIGENCE.md` (API verification, data model, ranking weights, availability matrix, answers to the 25 design questions). Everything below is built and unit-tested; the **user-visible entry points stay behind `AppSettings.intelligenceUIEnabled` (default off) until `docs/DEVICE_TESTING.md` is signed off**, because the PRD gate on AI features still stands and Vision timings, thermal behaviour and the Foundation Models vision capability can only be measured on hardware.

| Requirement | Status | Notes |
|---|---|---|
| One analysis per photo, reused by Picks, Moments, Search and future features | ✅ | `VisionPhotoAnalyzer` (Vision + vImage) → `VisionStage`; optional `SemanticStage` from Foundation Models. Stored in a per-session sidecar `analysis.json` (+ `featureprints.bin`), never in `manifest.json`. |
| Analysis never blocks or slows capture | ✅ | Triggered by store events after a photo is appended; the coordinator pauses while any shoot is active, in Low Power Mode and under critical thermal state; bounded to 2 concurrent Vision jobs. |
| Derived data is versioned and rebuildable | ✅ | Per-stage version constants; a mismatched stage is recomputed, others kept. "Reanalyze library" deletes the sidecars. |
| Moments: near-identical sequential frames grouped conservatively | ✅ | Sequential single pass; feature-print distance + time gap + lens continuity; blur-tolerant attach; never merges across non-adjacent photos. |
| Fotori Picks without Apple Intelligence | ✅ | Deterministic rank per Moment (sharpness, Apple face capture quality, exposure, subject completeness, aesthetics tie-break); hard exclusions for blur and trusted closed eyes; favorites always included; rejected never picked. |
| Picks with Apple Intelligence (iOS 27, image-capable model) | 🔶 | `ModelEnhancer` → `SystemLanguageModelClient`: structured verdict over ≤ 4 labelled frames of one Moment, validated by `PickAssessmentValidator`, applied only when it agrees with the deterministic top 2; descriptions + tags for Moment representatives only. Ran on the iOS 27 simulator (2026-09-28): the model reports image understanding, verdicts and descriptions came back valid with no failures. Still unmeasured on hardware: latency, thermal, battery. |
| Picks UI: status row → Picks grid → Moment detail with alternatives, favorite / reject / choose / export | ✅ | Reasons use a fixed vocabulary ("Sharper frame", "Eyes open", …). Nothing is ever deleted by Picks. |
| Search by natural language, results are photos | ✅ | `SearchIntent` from the keyword parser instantly, replaced by the model's interpretation (iOS 26+) only when it differs; one local executor over the `SearchDocument` index; the results grid resolves every id against the library at render time. The model can only refine the keyword intent, never override it (an iOS 27 simulator run caught it misreading "full body" as "two people"). |
| Search without Apple Intelligence | ✅ | Same field, same executor, keyword intent: session names, dates, favorites, rejected, lens, front camera, person count, framing, scene words. |
| Core Spotlight | ⏳ | **Deliberately not used for photos**: iOS has no app-private Spotlight index and every indexed item is surfaced by system search. A future opt-in may index session titles only. |
| Privacy statement | ✅ | "Photo Intelligence runs on this iPhone using Apple's on-device frameworks. Your photos and their descriptions never leave the device." Accurate for V1: no Private Cloud Compute path exists in the app. |
| No judgement of people | ✅ | Prompts forbid it; outputs are closed enums; no numeric score is ever shown. |

### 3.10 Onboarding (v0.4)
Design record: `docs/ONBOARDING.md`. Goal: a new user understands *set a timer and a number of shots → Fotori takes them → keep the ones you like* in about 15 s, then reaches the real camera.

| Requirement | Status | Notes |
|---|---|---|
| Three-page native walkthrough: **Set your shoot** · **Fotori takes the photos** · **Keep the best** | ✅ | Each page is an animated picture of the real UI (the camera's own `ShootParameterControl`, the countdown and counter, the review stamps) plus one line. No video, no stock imagery: abstract sample frames. Animations loop silently; pages never advance on their own. |
| Skippable; relaunch mid-intro restarts it | ✅ | Skip on pages 1–2; only Skip or **Open Camera** marks it done. |
| Permission after understanding | ✅ | Open Camera → the camera's existing permission primer → system prompt. Photos access stays deferred to export. |
| First-shoot hint on the camera | ✅ | Existing, data-driven ("…you'll have 10 s… Fotori then takes 25 photos"), until the first shoot saves photos. |
| One-time review hint | ✅ | First review ever: ← Reject · Keep → · ↑ Favorite, "Favorites are the ones you export", Got it. Never blocks a swipe; gone on the first decision. |
| Replay | ✅ | Settings › About › **How Fotori Works**; never changes first-run state. |
| Existing users not forced through it | ✅ | They already have the completion flag; a library with shoots also counts as existing. The review hint is skipped for anyone who has decided a photo before. |
| Accessibility | ✅ | VoiceOver reads each demo as one described image; Reduce Motion and VoiceOver show still final frames with cross-fades; text scales and scrolls at accessibility sizes while the demo keeps a fixed size. |
| Localization-ready copy | ✅ | All strings in `OnboardingCopy` → `Localizable.xcstrings`. |
| Product-event seam | ✅ | `ProductEvents` logs onboarding started/skipped/completed/replayed, review hint shown, first shoot started/completed. No analytics SDK. |

Findings the onboarding work exposed in the core product (not changed here): the tab says **Sessions** while every other surface says **shoot**; **Interval** isn't self-explanatory on the camera (a "Time between photos" subtitle in its sheet would help); **Keep vs Favorite** is teachable in one line today, but if testers still ask what Keep does, consider a two-way review (Reject / Favorite) with keep as the default.

## 7. Roadmap

Gate: **no user-visible AI features until the full loop is signed off on a physical iPhone** (v0.3 ships them behind a development flag; flip `intelligenceUIEnabled`'s default after the device pass).

| Next | Item |
|---|---|
| 1 | Device pass of `docs/DEVICE_TESTING.md`; fix what hardware reveals (orientation, lens presets, interval sustainability, memory over 200 shots). |
| 2 | **Stop and start from a distance:** `AVCaptureEventInteraction` (iOS 17.2+) so a cheap Bluetooth camera remote (it sends volume-up) or the volume buttons can start and stop a shoot through `ShootEngine`. Official API; needs device verification. |
| 3 | Flash and level indicator. Dynamic Type at accessibility sizes and a VoiceOver walkthrough. |
| 4 | Device pass of Photo Intelligence: Vision timings for 25/100/250/500 photos, thermal, memory, whether the model reports image understanding, clustering threshold calibration on real shoots; then enable the flag. |
| 5 | Picks / search evaluation sets (20–50 Moments with human-preferred frames; query set with expected ids) run through the DEBUG eval harness before each prompt change. |
| 6 | Smart albums (saved searches), Smart Capture (skip near-duplicates live), framing guidance from `VisionStage` on preview frames. |
| Later | Smart framing guidance ("Move left", "Step back", "Perfect framing"), pose coach cards ("Pose 2/6 · Turn left") with speech, couples and group modes, Apple Watch remote, StoreKit 2 `FeatureGate` for Pro features. |

**Ethics rule for all intelligence features:** score technical quality only. Never score attractiveness, body shape, beauty, ethnicity or gender presentation. Guidance reads like a photographer, not a model (no "AI score 84", no confidence percentages).

---

## 8. Open questions

- A real app icon for the Fotori brand (the current one is a placeholder mark).
- Which features become Pro, and the pricing model.
- Whether "Unlimited" should become the default shot count (the owner briefly preferred run-until-Stop, then restored Shots). v0.2 keeps 25: Unlimited always needs a walk back to stop until a remote exists.
- Whether 10 s is the right first-time delay — validate with Scenarios A and B in `docs/DEVICE_TESTING.md`.
- iPad support (currently iPhone only).
- GitHub remote and TestFlight timing.
