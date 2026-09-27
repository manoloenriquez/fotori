# PhotoPilot — Agent Guide

## Purpose
Tripod self-photography app: countdown → automatic interval capture into app-owned
sessions → fast review → explicit export to Apple Photos. Local-only, no accounts. The
camera layer must survive later additions (smart framing, pose coach, voice, duplicate
clustering, best-shot ranking, Apple Watch remote) without a rewrite.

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

## Commands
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
- UI tests launch with `--ui-testing` for a throwaway sessions root; accessibility identifiers are namespaced (`shoot.*`, `grid.*`, `review.*`, `export.*`).
- Env: none.
