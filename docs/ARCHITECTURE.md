# Architecture

## Layers
```
SwiftUI views ── CameraModel ── CameraEngine (actor, AVCaptureSession)
      │                              │ PhotoCapturing
      ├─────── ShootEngine ──────────┘ (capture-then-sleep loop, bounded saves)
      │              │
      ├─────── SessionLibrary ── SessionStore (actor, manifests) ── PhotoFileStore (files, thumbs)
      └─────── PhotoExportService (PhotoKit, add-only)
```

- **CameraEngine** never imports SwiftUI. It emits `CameraEvent`s on an `AsyncStream`;
  `CameraModel` (main actor, `@Observable`) turns them into view state.
- **ShootEngine** depends only on `PhotoCapturing`, `SessionStore`, `any Clock<Duration>`
  and `CountdownFeedback`, so it is unit-tested on a manual clock and can be driven by a
  future Apple Watch extension or voice coach through the same `start`/`stop` API.
- **Sessions** are value types in a per-session `manifest.json`
  (`Application Support/Sessions/<uuid>/{manifest.json, photos/, thumbs/}`), with a
  `schemaVersion` so later analysis scores and cluster ids are additive fields.

## Concurrency model
The app target is main-actor by default. Off-main work is explicit:
- `actor CameraEngine`, `actor SessionStore` — state that must live off the main actor.
- `nonisolated` + `@concurrent` — file writes, ImageIO thumbnail generation, image decoding.
- `nonisolated final class PhotoCaptureProcessor` — AVFoundation delegate, called on its queue.

## Shoot loop invariants
1. `start()` succeeds only from `.idle` or `.finished`; there is one run task.
2. The run task is never cancelled. `stop()` sets a flag and cancels the current sleep only.
3. Saves run in a task group with at most 3 in flight; the loop waits for a slot before capturing again.
4. `sequence` is assigned at capture time on the main actor, so manifest order is capture order. A continued run starts from `SessionStore.nextSequence`, which also looks at files on disk; `append` rejects duplicates.
5. Every run is bracketed by `beginRun` (persists configuration, run count, `activeRunStartedAt`) and `finishRun` or, if nothing was saved, `abandonRun`. A crash in between is repaired by `reconcile`.
6. `targetSessionID` is set from `start()` until the run ends; the UI refuses to delete that session.

## Photo Intelligence (v0.3, `PhotoPilot/Intelligence`)
```
SessionLibrary.onEvent ── PhotoIntelligence (main actor façade: progress, analyses, search)
                               │
                               ├── AnalysisCoordinator (actor) ── VisionPhotoAnalyzer (@concurrent, Vision + ImageSignals)
                               │        │                          MomentClusterer · PicksRanker (pure)
                               │        └── ModelEnhancer ── LanguageModelClient (SystemLanguageModelClient, iOS 26/27)
                               ├── AnalysisStore (actor) ── <session>/analysis.json + featureprints.bin
                               └── PhotoSearch ── SearchDocument · KeywordIntentParser · SearchExecutor
```
- Derived data only: the sidecar never touches `manifest.json`; deleting it is always safe. Stage versions in `AnalysisPipeline` drive recomputation.
- Never on the capture path: the coordinator reacts to store events after `finishRun`, pauses while `ShootEngine` is active, in Low Power Mode, under critical thermal state and for 10 s after a memory warning; at most two Vision jobs run at once.
- The model is advisory: `PickAssessmentValidator` rejects any verdict that names a label we did not send, and `PicksAssessmentPolicy` applies it only when it agrees with the deterministic top 2.
- Search never asks the model for ids: it produces a `SearchIntent`, the executor runs it locally, and the results grid resolves every id against the library at render time.
- Everything user-visible is behind `AppSettings.intelligenceUIEnabled` until the device pass (see `docs/PHOTO_INTELLIGENCE.md`).

## Reserved extension points (not built)
- Feature gating: premium features will check a single `FeatureGate` backed by StoreKit 2; no core camera, session, review or export path may sit behind it.
- Watch remote: a `WatchConnectivity` bridge that calls `ShootEngine.start/stop` and mirrors `ShootState`.
