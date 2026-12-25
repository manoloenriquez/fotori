# Fotori — Agent Guide

## Naming
The product is **Fotori**. Code identifiers (project, targets, scheme, module `PhotoPilot`, folders, bundle id `com.manoloenriquez.photopilot`, log subsystem) intentionally keep the old name; user-facing text always says Fotori. See `docs/PRD.md`.

## Purpose
Tripod self-photography app: countdown → automatic interval capture into app-owned
sessions → fast review → explicit export to Apple Photos. Local-only, no accounts. The
camera layer must survive later additions (smart framing, pose coach, voice, duplicate
clustering, best-shot ranking, Apple Watch remote) without a rewrite.

## Read first
`docs/PRD.md` (what the product is, what is built, what is next and what must never be built), then `docs/ARCHITECTURE.md`.

## Stack
Swift 6 (strict + approachable concurrency, `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` on
the app target), SwiftUI, AVFoundation, PhotoKit, ImageIO. iOS 18+, iPhone, portrait UI.
XcodeGen generates the project. Swift Testing for unit tests, XCTest for UI tests. No
third-party packages.

## Structure
- `PhotoPilot/Camera` — `CameraEngine` actor owns `AVCaptureSession`; UI only sees `CameraModel`. `PhotoCapturing` is the seam between the shoot loop and AVFoundation (`SimulatedPhotoCapturer` on the simulator).
- `PhotoPilot/Shooting` — `ShootEngine` (`@MainActor @Observable`) is the single owner of shoot state; one task slot, capture-then-sleep loop, bounded save group. Anything that starts or stops a shoot (UI, future Watch, voice) calls it.
- `PhotoPilot/Sessions` — value-type `Session`/`SessionPhoto`; `SessionStore` actor owns the per-session `manifest.json` and files under Application Support; `SessionLibrary` is the main-actor cache fed by store events.
- `PhotoPilot/Gallery`, `Export`, `Settings` — SwiftUI features over those three models.
- `PhotoPilot/DesignSystem` — `Theme` (semantic colours, `Space`/`Radius` scales, fonts, `Haptics` hierarchy, `settle`/`quick`/`flick` springs, `PressableButtonStyle`, `FlowLayout`, `Momentum`) and shared components. Use tokens, never literal colours or arbitrary paddings, in views.
- Shoot presets (`ShootPreset`) only fill delay/interval/shots; `ShootButton` renders the shoot state machine; parameter sheets are per-value (`ShootParameterSheet`).
- Distance view: `ShootStatusContent` (pure wording, tested) → `ShootStatusPlate`, `ShootOverlay`, `CapturePulse`, rotated by `MountOrientation`. Feedback: `ShootEngine` → `ShootFeedback` → `ShootCues` (pure, tested) → `ShootAnnouncer`.
- Continue Shoot: `AppEnvironment.beginContinue(_:)` → `ShootEngine.start(_:continuing:)` → `SessionStore.nextSequence` / `beginRun` / `finishRun` / `abandonRun`. v0.2 reasoning lives in `docs/V0.2_TRIPOD_DESIGN.md`.

- `PhotoPilot/Intelligence` — Photo Intelligence (v0.3): `AnalysisStore` sidecars, `AnalysisCoordinator`, `VisionPhotoAnalyzer`, `MomentClusterer`, `PicksRanker`, `ModelEnhancer` + `SystemLanguageModelClient` (Foundation Models, iOS 26/27, `#if canImport`), `Search/` (intent, keyword parser, executor, `PhotoSearch`), `UI/` (Picks row, Picks grid, Moment detail, search results). Design record: `docs/PHOTO_INTELLIGENCE.md`.

- `PhotoPilot/Onboarding` — first-run intro (`OnboardingView`, stages in `OnboardingDemos` driven by the pure `DemoTimeline`), `FirstRun` policy + `FirstShootTracker` + `ProductEvents`, `ReviewHintOverlay`, all copy in `OnboardingCopy` → `Resources/Localizable.xcstrings`. Design record: `docs/ONBOARDING.md`.

## Commands
- TestFlight: `asc workflow run check` (unsigned archive, safe) · `asc workflow run testflight` (**uploads**; ask the owner first). Details: `docs/TESTFLIGHT.md`.
- Regenerate project after adding/removing files: `xcodegen generate`
- Validate: `xcodebuild -project PhotoPilot.xcodeproj -scheme PhotoPilot -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test`
- Build only: same command with `build`

## Cautions
- Main-actor-by-default: any type touched from an AVFoundation, file, or test-clock queue must be declared `nonisolated` (or be an actor / `@concurrent`). A missing `nonisolated` compiles and traps at runtime.
- Never cancel `ShootEngine`'s run task; `stop()` cancels only the sleep so in-flight captures and saves finish.
- Photo bytes never go into the manifest; write order is photo → thumb → manifest, delete order is files → manifest. `reconcile` on load relies on this.
- Nothing is deleted from a session until the user confirms; nothing is written to Photos except through `PhotoExportService`.
- Simulator has no camera and no HEVC encoder; do not fake production camera logic to make it look alive — the synthetic capturer is DEBUG + simulator only.
- Use `url.path(percentEncoded: false)` with `FileManager`; the default `path()` percent-encodes "Application Support" and silently lists nothing (this once dropped every photo on reload).
- Photo files are the source of truth: `SessionStore.load()` rebuilds manifests from files and deletes derived thumbnails nobody references.
- UI tests launch with `--ui-testing` for a throwaway sessions root and a private UserDefaults suite (onboarding pre-completed); accessibility identifiers are namespaced (`shoot.*`, `camera.*`, `grid.*`, `review.*`, `export.*`, `toast.action`). Custom controls that use `accessibilityElement(children: .ignore)` must re-add `.isButton` or XCUITest cannot find them.
- No haptics during a countdown or capture (the phone is on a tripod); shoot audio uses a playback session so it is heard with the ringer off. Never add a per-photo sound where the system shutter already plays (`CapturedPhoto.shutterSoundSuppressed`).
- A continued run must never create, rename or delete the target session; a run that saves nothing calls `abandonRun`.
- Camera permission is never requested at launch: `CameraModel` shows a primer (`.permissionNeeded`) and prompts only from its button.
- Photo Intelligence is derived data: never write analysis into `manifest.json`; bump the matching `AnalysisPipeline` version when a stage's algorithm or prompt changes. The model never sees photo ids and its outputs are validated against a closed set. Keep the user-visible entry points behind `intelligenceUIEnabled` until the device checklist passes. Run the intelligence UI test with `-only-testing:PhotoPilotUITests/PhotoPilotIntelligenceUITests`.
- Vision on the simulator: every request is pinned to the CPU (`VisionPhotoAnalyzer.pinToCPUIfNeeded`); requests with no CPU stage there (face capture quality, body pose on some runtimes) fail individually and just blank their signals.
- Onboarding copy lives in `OnboardingCopy` (keys in `Localizable.xcstrings`), never inline in views. First-run flags are written only by Skip / Open Camera (intro), the first review (review hint) and `FirstShootTracker` (first shoot). UI tests that need a brand-new user launch with `--fresh-install`.
- Env: none.
