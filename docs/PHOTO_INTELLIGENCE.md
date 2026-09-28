# Photo Intelligence — design record (v0.3)

**Status:** design + phased implementation, 2026-09-27. Read `PRD.md` first.
**Scope:** one shared analysis layer that powers **PhotoPilot Picks** and **Search**, and later Moments-based albums, Smart Capture and framing/pose features.
**Non-goals:** any cloud path, any judgement of people (attractiveness, body, age, ethnicity, gender presentation), any "AI score" UI.

The product stays *your personal photographer*. The intelligence layer exists so that 150 photos feel like 18 moments and 10–15 worth looking at, and so "I remember the photo but not where it is" becomes *type what you remember → see the photo*.

---

## A. Repository audit (integration points)

| Area | What exists | Integration point for intelligence |
|---|---|---|
| `Session` / `SessionPhoto` (`Sessions/Session.swift`) | Value types, `schemaVersion = 1`, synthesized `Codable`; every post-v0.1 field is Optional so old manifests decode. | **No analysis fields go on `SessionPhoto`.** Analysis is derived data with its own versioning and its own file (see D). `SessionPhoto.id` (UUID) is the stable key everywhere. |
| `SessionStore` (actor) | Owns `manifest.json` per session; `load()` runs `reconcile` (adopt orphans, drop missing, regenerate thumbs, quarantine corrupt); emits `SessionStoreEvent.updated/deleted` on a single-subscriber `AsyncStream`; `append`, `setReviewDecision`, `setFavorite`, `setMarkedForDeletion`, `rename`, `deletePhotos`, `deleteSession`, `finishRun`, `abandonRun`. | The store keeps owning session truth. Intelligence subscribes to the **same events** through `SessionLibrary` (main actor) and reacts: `.updated` → diff photo IDs / title / flags → schedule analysis + index updates; `.deleted` → drop analysis file (already inside the session directory) + delete index items by domain. |
| `PhotoFileStore` | `@concurrent` byte I/O; ImageIO thumbnails at 400 px, `photos/` + `thumbs/` under the session directory. | Analysis reads the **photo file** via ImageIO downsampling (never the 400 px thumb for quality signals, never the full 12–48 MP decode). Sidecar lives beside the manifest: `<session>/analysis.json`. `deleteSession` removes the directory, so analysis goes with it for free. |
| `ShootEngine` | Capture-then-sleep loop; `save()` writes photo → thumb → `store.append`; `finishRun` on end; run task never cancelled. | **Not touched.** Analysis is triggered by store events after `append`, never from the capture path. The coordinator pauses itself while `shoot.state.isActive` so a running shoot never competes with analysis for CPU. |
| `SessionLibrary` (main actor cache) | `sessions`, mutations forwarded to the store, `apply(event)`. | Add a second consumer of events by fanning them out from `SessionLibrary` (`onEvent` hook) rather than opening a second store stream (the store supports a single subscriber). |
| `AppEnvironment` | Builds settings, camera, store, library, shoot, `imageLoader`. | Builds `PhotoIntelligence` once, wires `library.onEvent`, `shoot` activity, `settings`; exposes `intelligence` to views. |
| `AppSettings` | `@Observable` over `UserDefaults`. | Adds `picksEnabled`, `analyzeAutomatically`, `photoSearchEnabled` (indexing) + the dev flag `intelligenceUIEnabled` (see G). |
| `SessionDetailView` | Grid + `reviewAction` capsules (Review / Continue Shoot) + Filter menu + `SessionInfoSheet`. | Picks entry: a compact status row under the header ("18 Moments · Picks ready") that opens `PicksView`; menu item "PhotoPilot Picks". Status states in E. |
| `SessionListView` | Day-grouped `SessionCard`s, `NavigationStack(path:)`, `sessionToOpen`. | Search field (`.searchable`) on this screen; results grid pushes into the owning session. Subtle "Picks" mark on cards when ready. |
| `PhotoReviewView` / `ReviewSession` | Full-screen card review; decisions via `setReviewDecision`. | Untouched. Picks actions reuse `library.setFavorite` / `setReviewDecision`; opening a photo from Picks/Search uses the existing grid/review, no new viewer. |
| `ImageLoader` | Bounded decode + `NSCache`. | Reused for every Picks/Search thumbnail; analysis has its own decoder (different pixel sizes, off the UI cache). |
| Simulator | `SimulatedPhotoCapturer` renders labelled colour frames; no faces. | Vision runs on the simulator only with compute pinned to the CPU (`supportedComputeStageDevices` → `.cpu`), known from photo-vault. Faces/bodies won't be found in synthetic frames, so unit tests feed the deterministic layers directly and Vision is exercised through a small fixture set. |
| Tests | Swift Testing, `TemporaryStore`, `FakeCapturer.photo(number:)`, `ManualClock`. | Intelligence tests use the same temp store and synthetic JPEGs. |

**Constraint carried over from the PRD gate:** the physical-device pass (`docs/DEVICE_TESTING.md`) has **not** been done. Everything here is built and unit-tested, the deterministic pipeline and UI run on the simulator, but the **user-visible entry points ship behind a development flag** until the camera loop is signed off on hardware (see G).

---

## B. API verification (installed SDK: Xcode 27.0 / iOS 27.0 SDK / Swift 6.4)

Read from the SDK's `.swiftinterface` and headers, not from memory. Full grep log: scratch `api-verification.md` (session), summarised here.

| Need | Verified API | Availability | Notes / limits |
|---|---|---|---|
| Model availability | `SystemLanguageModel.default.availability` → `.available` / `.unavailable(.deviceNotEligible | .appleIntelligenceNotEnabled | .modelNotReady)` (non-frozen enum) | iOS 26.0 | Exactly three reasons; `supportsLocale(_:)` for language. Region/language shows up as `unsupportedLanguageOrLocale` at generation time, not in availability. |
| Structured generation | `@Generable`, `@Guide`, `LanguageModelSession.respond(to:generating:options:)`, `GenerationOptions(samplingMode: .greedy, temperature:, maximumResponseTokens:)` | iOS 26.0 | `@Generable(name:…)` and `ContextOptions.reasoningLevel` are iOS 27. Errors: `GenerationError` (26, deprecated in 27) → `LanguageModelError` (27). We catch `any Error` and classify by `is` checks under `#available`. |
| Multimodal (image in prompt) | `Attachment(_ cgImage: CGImage, orientation:)`, `.label(_:)`, used inside `@PromptBuilder`; capability check `model.capabilities.contains(.vision)`; error `LanguageModelError.unsupportedCapability` | **iOS 27.0** | No image-accepting model initializer. Whether `.default` reports `.vision` is a runtime fact per device. `ImageReference` (Generable) lets the model answer "which attachment" by **label** — the closed-set mechanism we need. |
| Model variant | `SystemLanguageModel.variant` (`core3`, `coreAdvanced3`) read-only | iOS 27.0 | Recorded into `modelProfile` for versioning; not selectable. |
| Private Cloud Compute | `PrivateCloudComputeLanguageModel` | iOS 27.0 | **Not used.** Documented as a future option only (see §L). |
| Vision: similarity | `GenerateImageFeaturePrintRequest` (revision2), `FeaturePrintObservation.distance(to:)` | iOS 18 | Simulator needs compute pinned to CPU (`setComputeDevice(.cpu…, for: .main)` from `supportedComputeStageDevices`). |
| Vision: faces | `DetectFaceRectanglesRequest` (rev3, rev4 on 27), `DetectFaceLandmarksRequest` (`leftEye`/`rightEye` regions, `roll/yaw/pitch`), `DetectFaceCaptureQualityRequest` → `FaceObservation.captureQuality?.score` | iOS 18 | Capture quality is Apple's own "is this a good capture of this face" score, documented for comparing photos of the *same* subject — exactly the Picks case. Eye openness is a landmark-based heuristic (eye aspect ratio), only trusted when the face is large enough (≥ 6 % of the short edge). |
| Vision: people | `DetectHumanRectanglesRequest` (`upperBodyOnly = false` → full-body boxes), `DetectHumanBodyPoseRequest` (19 joints; ankles/hips/shoulders give a full-body proxy) | iOS 18 | Person count = human rectangles. "Full body visible" = both ankles found with confidence ≥ 0.3 **or** a full-body rectangle whose bottom edge is inside the frame. |
| Vision: scene | `ClassifyImageRequest` (rev2, `supportedIdentifiers`) | iOS 18 | Multi-label taxonomy (beach, outdoor, restaurant, …). Kept as `sceneTags` with a confidence floor of 0.3, capped at 8. |
| Vision: aesthetics | `CalculateImageAestheticsScoresRequest` → `overallScore` (−1…1), `isUtility` | iOS 18 | Secondary signal only, and never shown. |
| Vision: sharpness / exposure | **No Vision request exists** (0 hits). | — | Computed ourselves with `vImage`/CoreGraphics on a ≤ 512 px luminance plane: Laplacian variance (sharpness) inside the subject box when there is one, and a 256-bin histogram (clipped highlights, crushed shadows, mean). |
| Core Spotlight | `CSSearchableIndex(name:protectionClass:)`, `CSUserQuery` + `CSUserQueryContext` (`disableSemanticSearch` iOS 18), `SpotlightSearchTool` (`_CoreSpotlight_FoundationModels` overlay) | iOS 9 / 16 / **27** | **No API or header marks a named index as app-private**; the headers document system-Spotlight tap-through for every indexed item. Only data protection scopes retrieval. `SpotlightSearchTool` searches *all* Spotlight sources, not only ours. → Decision in F. |
| Non-AI search fallback | Own index (see F). `CSUserQuery` semantic search would need items in Spotlight. | — | |

Everything Foundation-Models is compiled behind `#if canImport(FoundationModels)` + `if #available(iOS 26 / 27, *)`; the app's deployment target stays iOS 18.

---

## C. Architecture

```
                 SessionStore events (append / flags / rename / delete)
                                   │  (fan-out via SessionLibrary.onEvent, main actor)
                                   ▼
                       PhotoIntelligence (@MainActor @Observable façade)
                                   │
              ┌────────────────────┼─────────────────────────┐
              ▼                    ▼                         ▼
   AnalysisCoordinator      PhotoSearchIndex           IntelligenceAvailability
   (actor, bounded queue)   (actor, in-memory over        (runtime: model / vision
              │              sidecars, keyword+structured)   capability / settings)
              ▼
   per session, per photo (stages are independent + versioned):
   1. VisionPhotoAnalyzer   → TechnicalSignals, SubjectSignals, sceneTags, featurePrint
      (Vision + vImage, @concurrent, CPU-pinned on the simulator)
   2. MomentClusterer       → [Moment]   (pure, tested on synthetic matrices)
   3. PicksRanker           → deterministic rank + shortlist per Moment   (pure, tested)
   4. SemanticPhotoAnalyzer → semanticTags + shortSearchDescription       (FM, iOS 27 vision, optional)
   5. PicksAssessor         → PickAssessment per Moment                   (FM, iOS 27 vision, optional)
              │
              ▼
   AnalysisStore (per-session sidecar `analysis.json`, atomic, rebuildable)
              │
              ▼
   SwiftUI: SessionDetailView status row → PicksView → MomentDetailView · SessionListView `.searchable` → SearchResultsView
```

Responsibilities, as the brief requires: Vision/vImage = measurable facts; Foundation Models = semantics and comparative reasoning, **advisory only**; the index = retrieval; SwiftUI = presentation; `SessionStore` = the only truth for sessions. Prompts live in one file (`FoundationPrompts.swift`) with `FoundationPromptVersion` constants.

**Concurrency.** `AnalysisCoordinator` is an actor with one worker loop; it pulls photos in priority order (session being viewed → newest session → rest) and runs at most `concurrency` Vision jobs at once (2 by default, 1 under `.serious` thermal state, 0 (= paused) under `.critical`, Low Power Mode, or while `ShootEngine` is active). Foundation Models calls are serialised (one `LanguageModelSession` per task type, reused; a fresh session after `contextSizeExceeded` or every 20 Moments so the transcript never grows). Nothing here can touch the capture path: it observes events *after* `append` and yields whenever the shoot engine is active.

---

## D. Data model (persisted)

**Decision: C — one session-level sidecar `analysis.json`**, never fields on `SessionPhoto`.
Why: (1) `manifest.json` stays exactly as today, so every existing session decodes with no change and the store's crash rules are untouched; (2) Moments are session-scoped, so photo analysis and Moments belong in the same atomic write; (3) a sidecar is deletable and re-runnable (`Reanalyze` = delete file), and `deleteSession` removes it with the directory; (4) size stays sane: ~1.2 KB per photo without the feature print (feature prints, 768 floats × 4 B ≈ 3 KB each, go in a separate binary file `featureprints.bin` keyed by photo id so JSON stays small and the vectors are dropped when the pipeline version changes).

```swift
struct SessionAnalysis: Codable {           // <session>/analysis.json
    var schemaVersion = 1                   // shape of this file
    var pipelineVersion: Int                // bumps invalidate stages (see below)
    var photos: [UUID: PhotoAnalysis]
    var moments: [Moment]
    var momentsVersion: Int?                // clusterer version used
    var picks: SessionPicks?
    var updatedAt: Date
}

struct PhotoAnalysis: Codable {
    let photoID: UUID
    var vision: VisionStage?                // stage 1 (deterministic)
    var semantic: SemanticStage?            // stage 4 (Foundation Models, optional)
    var state: AnalysisState                // .pending / .partial / .complete / .failed(reason, attempts)
}

struct VisionStage: Codable {
    let version: Int; let analyzedAt: Date
    // Technical
    let sharpness: Double            // normalised Laplacian variance 0…1 (subject box if any)
    let likelyBlurred: Bool          // sharpness below the session's 25th percentile AND below an absolute floor
    let meanLuminance: Double        // 0…1
    let clippedHighlightFraction: Double
    let crushedShadowFraction: Double
    let exposureQuality: ExposureQuality   // .good / .under / .over / .flat
    let pixelWidth: Int, pixelHeight: Int
    // Subjects
    let faces: [FaceSignal]          // box, captureQuality?, yaw/roll, eyesOpen? (nil when not trustworthy)
    let personCount: Int
    let personBoxes: [NormalizedBox]
    let primarySubject: NormalizedBox?     // largest person box, else largest face
    let fullBodyLikelyVisible: Bool?       // nil = no person
    let framing: FramingCategory           // .closeUp / .halfBody / .fullBody / .wide / .noPerson
    let edgeClipping: EdgeClipping         // OptionSet: top/bottom/left/right of primary subject touching the frame
    let headroom: Double?                  // top of primary box, 0…1
    // Scene
    let sceneTags: [String]               // ClassifyImageRequest ids ≥ 0.3, ≤ 8
    let aestheticsScore: Double?          // −1…1, Apple's; never displayed
    let isUtilityImage: Bool?
    let hasFeaturePrint: Bool
}

struct SemanticStage: Codable {
    let version: Int; let modelProfile: String; let analyzedAt: Date
    let tags: [String]                    // closed vocabulary (walking, seated, standing, jumping, lookingAtCamera, …)
    let description: String               // ≤ 120 chars, factual
}

struct Moment: Codable, Identifiable {
    let id: UUID
    var photoIDs: [UUID]                  // capture order
    var startedAt: Date, endedAt: Date
    var representativePhotoID: UUID
    var recommendedPhotoIDs: [UUID]       // ordered best-first, after assessment
    var reasonsByPhotoID: [UUID: [PickReason]]
    var assessment: MomentAssessmentRecord? // model verdict, validated; nil = deterministic only
}
// Moment ids change when a session is re-clustered, so the user's "choose this one" is keyed by
// photo id (`SessionAnalysis.userChosenPhotoIDs`), and a Moment's user choice is whichever of its
// members is in that set.

struct SessionPicks: Codable { var version: Int; var pickPhotoIDs: [UUID]; var builtAt: Date }
```

User-facing decisions (favorite, reject, "choose this alternative") are **not** in the sidecar: favorites and reject already live on `SessionPhoto`; "chosen alternative" is stored as `Moment.userChoicePhotoID` in the sidecar but only ever set by the user and preserved across reanalysis by photo id.

**Versioning.** `AnalysisPipeline.version` (Int) is the single knob agents bump. Each stage record carries the stage version it was produced with (`VisionStage.version`, `SemanticStage.version`, `momentsVersion`, `SessionPicks.version`). On load, any stage whose version differs from the current constant is treated as missing and recomputed; other stages are kept. So a prompt change re-runs only the semantic/assessment stages, and a Vision-revision change re-runs only Vision (then clustering and picks, which depend on it). `modelProfile` records `SystemLanguageModel.variant.displayName` + OS version for evaluation, not for invalidation.

---

## E. PhotoPilot Picks

**Pipeline per session.**
1. *Vision stage* for every photo (bounded, incremental, resumable; already-analysed photos are skipped).
2. *Feature prints* (part of the Vision stage) → `MomentClusterer`.
3. *Deterministic rank* → shortlist per Moment.
4. *Optional model assessment* of the shortlist (iOS 27 + `.vision` + setting) → validated verdict.
5. *Picks* = one recommended photo per Moment that has at least one non-rejected, non-blurred candidate, ordered by capture time. A Moment whose photos are all technically poor contributes nothing (the user can still open it from "All Moments").

**Clustering (Q6–Q8).** Sequential single-pass, time-ordered. A photo joins the current Moment when *all* hold: feature-print distance to the Moment's representative ≤ `0.55` **and** to the previous photo ≤ `0.45`, capture gap to the previous photo ≤ `20 s`, same camera position and lens preset. Any failure starts a new Moment. There is no merging step across non-adjacent photos, so two visits to the same spot stay separate ("false split acceptable, false merge bad"). Thresholds live in `ClusteringParameters` and are calibrated on device (see J); the algorithm is tested on synthetic distance matrices so the tests don't depend on the calibration.

*Calibration data (macOS 27, Vision feature print revision 2, 768 elements, synthetic 600×800 frames):* identical 0.00 · 10–40 px subject shift 0.02 · 120 px shift 0.18 · added noise 0.20 · subject 20 % larger 0.06 · hue +0.2 0.13 · **Gaussian blur σ 8 of the same frame 0.61**. A blurred frame of the same scene is farther from its neighbours than a real change of pose, so the clusterer has a **blur-tolerant attach** rule: a photo flagged `likelyBlurred` joins the time-adjacent Moment when the capture gap and lens match, regardless of distance. Without it every motion-blurred frame would become its own single-photo Moment and could surface as a Pick.

**Deterministic ranking (Q9–Q11).** Each signal is normalised within the Moment (0…1) so it says "compared with its siblings", then combined with documented weights:

| Signal | Weight | Why it exists |
|---|---|---|
| sharpness | 0.35 | Blur is the most common failure in interval self-shoots (subject moving between frames). |
| face capture quality (mean over faces) | 0.25 | Apple's cross-frame comparison of the same face; covers blink, occlusion, angle. Only when faces exist. |
| exposure penalty | 0.15 | Clipped or crushed subject is rarely wanted. |
| subject completeness | 0.15 | Edge clipping of the primary subject / full body when the Moment is full-body. |
| aesthetics | 0.10 | Apple's overall score as a tie-breaker; never shown. |

Hard rules before weighting: `likelyBlurred` → excluded from the shortlist when at least one sibling is not blurred; `eyesOpen == false` (only when trusted) → excluded likewise; user-rejected photos never become Picks; user favorites are always Picks (favorites section) but don't displace the Moment's recommendation. Shortlist = top 3 (max 4 when the Moment has ≥ 8 photos), which is what reaches the model.

**Semantic stage bound.** Descriptions and tags are generated only for Moment representatives and Picks (≤ ~30 model calls per session, never one per photo); the other members of a Moment inherit its tags (`inherited = true`) because a Moment is by construction one pose in one place.

**Model assessment (Q12).** Prompt `picksV1`: instructions state the photographic-quality criteria, forbid judging people, and require choosing among labelled attachments. Output:

```swift
@Generable struct PickAssessment {
    @Guide(description: "Label of the strongest photo, exactly one of the given labels") var best: String
    @Guide(description: "Ordered from strongest to weakest, all labels exactly once") var ranking: [String]
    var reasons: [PickReasonEntry]      // { label: String, reason: PickReason (Generable enum) }
}
enum PickReason: String, Generable { case sharper, eyesOpen, cleanerFraming, fullPoseVisible, lessMotionBlur, betterExposure, mostDistinctPose, subjectUnobstructed, moreNaturalMoment }
```
Validation: every label must be one of the ≤ 4 labels we sent (`A`…`D`), `ranking` must be a permutation, reasons must reference sent labels. Any violation → the whole verdict is discarded and the deterministic order stands (`assessment = nil`, logged). **Combination:** the model's `best` wins only if its deterministic rank is within the top 2 and it is not hard-excluded; otherwise deterministic wins and the model's reason text is not shown. Reasons shown to the user are the controlled enum's wording ("Sharper frame", "Eyes open", …), never free text.

**UI.** `SessionDetailView` gets one quiet row under the header: `18 Moments · Picks ready ›` / `Analyzing… 84 / 183` / `Picks paused (Low Power Mode)` / `Picks not available for this shoot` (failed, with Retry in the menu). It opens `PicksView`: title "PhotoPilot Picks", subtitle "12 recommended from 183 photos", a 2-column grid of the picks (photo dominates), then "Favorites" if any. Tapping a pick opens `MomentDetailView`: large photo, the reason line in secondary text, "Alternatives" strip (siblings ordered by rank, "+5" opens all), actions Favorite / Reject / Choose this one / View in shoot. "Export Picks" in the toolbar reuses `ExportSheet(mode: .selected)`. Nothing is ever deleted by Picks.

---

## F. Search

**Index (Q13–Q15).** `PhotoSearchIndex` (actor) holds one `SearchDocument` per photo, built from the manifest (session id/title, date, favorite, rejected, lens, camera side, run count) plus, when present, the sidecar (framing, person count, scene tags, semantic tags, description, moment id, quality category). Documents are derived from the two source files and rebuilt at launch (few hundred µs per photo), so there is no third store to keep consistent: a photo is in the index iff it is in a manifest; a delete or rename just replays the session. Core Spotlight is **not** used for photos in V1 because nothing in the SDK makes a named index invisible to system Spotlight, and PhotoPilot's photos and their descriptions must not appear in the system search of a shared or borrowed phone. A future opt-in "Show shoots in Spotlight" can index *session titles only* through `CSSearchableIndex(name: "sessions", protectionClass: .completeUntilFirstUserAuthentication)`; documented in §L, not built.

**Query (Q16).** Two stages that share one executor:
1. **Intent.** `SearchIntent` (Generable): `sessionTitle: String?`, `dateRange: {from,to}?`, `relativeDay: .today/.yesterday/.thisWeek?`, `favoritesOnly`, `rejectedOnly`, `lens: String?`, `cameraSide?`, `personCount: .one/.two/.several?`, `framing: FramingCategory?`, `tags: [SemanticTag]` (closed vocabulary), `sceneTerms: [String]`, `sharpestFirst: Bool`. On iOS 26+ with the model available: `LanguageModelSession(instructions: searchV1)` translates the text into `SearchIntent` (greedy sampling, ≤ 200 tokens, ~0.3 s). Otherwise `KeywordIntentParser` (pure, tested) fills the same struct from a synonym table ("fav/favourite/favorites/hearted", "rejected/deleted/trash", "yesterday/today/last week/on 12 May", "0.5x/ultra wide/1x/2x/3x/5x", "full body/full-body/head to toe", "both of us/two of us/two people/couple", "selfie/front camera", "walking/seated/standing/jumping/looking at the camera", scene words). The model path is *also* passed the same synonym table in its instructions so both agree on the vocabulary.
2. **Execution.** `SearchExecutor.run(intent, scope)` filters documents (session title match is a case-insensitive token-prefix match, scene terms match `sceneTags` and the description's words, semantic tags exact), ranks by explicit signals (favorite > semantic-tag matches > scene matches > recency), and returns photo ids **that exist in `SessionLibrary` right now**. The model never sees or returns ids.

Officially supported V1 queries: session name · date words · favorites / rejected · lens / front camera · person count (one / two / several) · framing (close-up / half / full body) · scene words that Vision classifies (beach, restaurant, park, indoor/outdoor, …). With the model on an iOS 27 vision-capable device: pose/activity words (walking, seated, standing, jumping, looking at the camera, back to camera). Known unsupported: names of people, emotions, clothing colour, "best"/"prettiest" (mapped to sharpest / picks), free-text relationships.

**UX.** `.searchable` on Sessions ("Search your photos"); empty state shows four example chips; results are a 3-column photo grid with "37 results" and small scope chips *All shoots / This shoot* only when opened from a session. Tapping a result pushes the owning session with that photo highlighted. The field is editable in place for refinement ("favorite walking photos"). No chat UI, no prose answers. Results appear immediately from the keyword parser; when the model is available its interpretation is requested in parallel and can only **refine** the keyword intent: fields the parser recognised stand, the model fills empty ones (typically pose tags), and a refinement that would empty a non-empty result is dropped. Found on the iOS 27 simulator (2026-09-28): the model read "full body photos from today" as *two people, no framing*; letting it replace the parser gave zero results.

---

## G. Availability / fallback matrix

| Case | Picks | Search | UI wording |
|---|---|---|---|
| iOS 27, Apple Intelligence on, model reports `.vision` | Deterministic + model assessment + semantic tags | Model intent → executor; pose/activity words work | none |
| iOS 26/27, Apple Intelligence on, no `.vision` | Deterministic only | Model intent → executor (no pose words) | none |
| iOS 26/27, `.appleIntelligenceNotEnabled` / `.modelNotReady` | Deterministic | Keyword intent → executor | Settings › Photo Intelligence footer: "Search understands session names, dates, favorites, lenses and scenes." |
| iOS 18–25 or `.deviceNotEligible` | Deterministic | Keyword intent → executor | same footer, no nagging |
| Simulator | Deterministic (Vision on CPU) | Keyword or model depending on host | — |
| **Development flag off (default until device sign-off)** | Analysis still runs (opt-in setting, default off), no UI | no search field | — |

`IntelligenceAvailability` is a small main-actor `@Observable` that caches: `languageModel: .available / .unavailable(reason) / .unsupportedOS`, `imageUnderstanding: Bool`, refreshed on launch and on `scenePhase == .active`. `AppSettings.intelligenceUIEnabled` (dev flag, default `false`, toggled in Settings › Developer only in DEBUG builds, plus `--intelligence-ui` launch argument for UI tests) gates the Picks row, the search field and the Photo Intelligence settings section. Flip the default to `true` once `docs/DEVICE_TESTING.md` is signed off.

---

## H. Migration (existing libraries)

- First launch after upgrade: nothing is analysed until `analyzeAutomatically` is on (default **on** once the flag is on; **off** while the dev flag is off). The search index builds from manifests immediately (basic fields: session, date, favorite, rejected, lens) — a few ms for thousands of photos.
- Analysis order: session currently open → sessions from the last 7 days, newest first → the rest. One photo at a time per slot, bounded; the UI never waits.
- Status is per session (row in the grid) and a single line at the top of Sessions while the library is being processed: "Making your library searchable · 312 / 1 840". No modal.
- Continue Shoot / appended photos: only the new photos run Vision; clustering re-runs for the session (it is O(n) and pure), Picks and index entries are rebuilt from cached stages. Nothing already analysed is re-analysed.
- Reanalyze library (Settings): deletes every `analysis.json` + `featureprints.bin` and re-queues.

---

## I. Performance strategy

- Decode once per photo with ImageIO at 1024 px long edge (Vision requests are fed that `CGImage`; feature print, classification, faces, humans, pose, aesthetics run from a single `ImageRequestHandler.performAll`). Sharpness/exposure use a 512 px luminance plane derived from the same decode. Expected ≈ 150–300 ms per photo on A17-class hardware, ~4 MB transient memory per slot.
- Concurrency: 2 slots; 1 at `ProcessInfo.thermalState == .serious`; paused at `.critical`, Low Power Mode, and while a shoot is active (countdown included). Resumes automatically.
- Foundation Models: attachments at 768 px long edge JPEG-decoded `CGImage`; ≤ 4 per prompt; one Moment per request; sessions reused; `respond` serialised; `maximumResponseTokens: 300`; measured per call and logged.
- Background: work continues only inside `beginBackgroundTask` for ≤ 25 s to finish the in-flight photo and write the sidecar; the queue is re-derived from files on next launch (stage records are the checkpoint), so nothing needs a persisted queue.
- Memory pressure: `didReceiveMemoryWarning` pauses the coordinator for 10 s and drops decoded images.

---

## J. Test plan

Unit (Swift Testing, no Vision needed): `AnalysisStore` round-trip / stage invalidation by version / corrupt sidecar quarantined / sessions without sidecar untouched; `MomentClusterer` on synthetic matrices (obvious cluster, boundary, false-merge prevention, time gap, lens change, empty, single); `PicksRanker` (sharp+exposed beats blurred+overexposed, blurred excluded when a sibling is sharp, eyes-closed excluded only when trusted, weights normalised per Moment, favorites always included, rejected never picked); `PickAssessmentValidator` (unknown label, duplicate ranking, missing reason → discarded; conflict rule); `KeywordIntentParser` + `SearchExecutor` (every supported query family, stale ids dropped, rename/favorite/delete replay); `IntelligenceAvailability` state mapping; `AnalysisCoordinator` on fakes (bounded slots, pause on thermal/shoot/low power, resume, retry with backoff, incremental append). Vision integration: one test with generated fixtures (a sharp and a blurred version of the same synthetic image) asserting sharpness ordering and feature-print self-distance ≈ 0, CPU-pinned so it runs on the simulator. Model quality: `IntelligenceEval` (DEBUG-only harness under Settings › Developer) that runs Picks over an eval folder of Moments with a `preferred.json` and prints top-1 / top-3 agreement, invalid-output rate, latency; and runs the search eval set (`queries.json` with expected ids) printing precision/recall. Device: additions to `docs/DEVICE_TESTING.md` (timings for 25/100/250/500 photos, thermal, memory, whether `.vision` is reported, threshold calibration).

---

## K. Answers to the 25 questions

1. **PhotoAnalysis V1 signals:** the `VisionStage` fields in D (sharpness, blur flag, luminance/clipping/exposure class, faces with capture quality + yaw/roll + trusted eye state, person count/boxes, primary subject, full-body flag, framing, edge clipping, headroom, scene tags, aesthetics, feature print) + optional `SemanticStage` (closed tags, ≤ 120-char description).
2. **Vision produces reliably:** feature prints, face boxes/angles, face capture quality, landmarks (eye state only for large faces), human boxes, body joints, scene classification, aesthetics. **Not** sharpness/exposure (we compute), not "walking"/"seated" (semantic).
3. **Foundation Models produces:** semantic tags from a closed vocabulary, the short description, and the comparative Moment verdict. Nothing numeric.
4. **Location:** session-level sidecar `analysis.json` (+ `featureprints.bin`). Reasons in D.
5. **Versioning:** per-stage version constants in `AnalysisPipeline`; mismatched stages recomputed, others kept.
6. **Moment representation:** `Moment` in D, inside the sidecar, rebuildable.
7. **Clustering:** sequential single-pass in capture order with representative + neighbour distance, time gap, lens continuity.
8. **Thresholds:** two distances (0.55 to representative, 0.45 to neighbour), 20 s gap, identical lens/side; conservative and calibrated on device; no cross-Moment merging.
9. **Per Moment to the model:** 3 (4 for Moments ≥ 8 photos), after hard exclusions.
10. **Combination:** model verdict accepted only if its choice is in the deterministic top 2 and not hard-excluded.
11. **Conflict:** deterministic wins; verdict discarded and logged; reason shown is deterministic ("Sharper frame").
12. **Structured output:** `PickAssessment { best, ranking, reasons[label, PickReason] }` over labels A–D.
13. **Indexed metadata:** `SearchDocument` fields in F (session title/id, date, favorite, rejected, lens, side, framing, person count, scene tags, semantic tags, description, moment id, quality class). No pixels, no model prose beyond the ≤ 120-char description.
14. **Spotlight:** not for photos in V1 (no app-private index exists). Future opt-in for session titles only, named index, `.completeUntilFirstUserAuthentication`.
15. **Privacy implication:** Spotlight would expose descriptions to system search and to anyone holding the unlocked phone; the local index never leaves the app container.
16. **Search V1 queries:** see F list.
17. **Unsupported devices:** same field, keyword intent, same executor; supported families unchanged except pose/activity words.
18. **Existing libraries:** index instantly from manifests; analysis progressively by priority; one status line, no modal.
19. **Automatic analysis:** on, triggered by `finishRun` (session end) and by launch/idle, never per photo during a shoot.
20. **Thermal / power:** 2 → 1 → paused (`.serious` → `.critical`), paused in Low Power Mode and during any shoot; resumes on its own.
21. **UI changes:** Picks status row + `PicksView` + `MomentDetailView`; `.searchable` on Sessions + `SearchResultsView`; Settings › Photo Intelligence (3 rows) + privacy line; DEBUG developer section (flag, eval harness).
22. **Physical device:** Vision GPU/ANE paths and timings, thermal behaviour, `.vision` capability presence, threshold calibration, eye-state trust floor, memory over 500 photos, battery.
23. **iOS 27-only:** image attachments, `LanguageModelCapabilities.vision`, `LanguageModelError`, `SystemLanguageModel.variant`, `SpotlightSearchTool`, `ContextOptions`, `PrivateCloudComputeLanguageModel`, Vision face/human `revision4/3`.
24. **Beta risk:** the SDK is a release SDK (27.0), but the multimodal API shipped this cycle; `GenerationError` is already deprecated after one release, so error handling is isolated in one adapter (`FoundationModelAdapter`) and asserted by tests through a protocol.
25. **Flags/gates:** `intelligenceUIEnabled` (dev flag), `picksEnabled`, `analyzeAutomatically`, `photoSearchEnabled`, `#available(iOS 26/27)`, `canImport(FoundationModels)`, `capabilities.contains(.vision)`, simulator CPU pinning.

---

## iOS 27 simulator run (2026-09-28, iPhone 18 Pro)

- All 172 unit tests and 4 UI tests pass on iOS 27.0.
- `SystemLanguageModel` reports available **with image understanding** (profile "AFM 3 Core"), so the multimodal path runs on the simulator.
- A 10-photo shoot: 2 model calls (one verdict, one description), 0 failures. The verdict passed validation; its choice was the deterministic #3, so it was recorded and not applied, as designed. Description: "A green circle on a purple background with text." — accurate for the synthetic frame; tag `indoors` is a guess the synthetic frame can't confirm.
- Search: see the refinement rule above.

## Review record

Codex plan review (2026-09-28) ran to completion but produced no findings after inspecting the codebase, so the plan was self-reviewed against the risk list in the brief; the three changes above (photo-keyed user choice, semantic stage bounded to representatives, keyword-first search) came from that pass. The code reviews per phase are recorded in the git history.

## L. Future (documented, not built)

- **Private Cloud Compute** (`PrivateCloudComputeLanguageModel`, iOS 27): could assess more candidates per Moment with a larger model. It would change the privacy statement ("processed by Apple's Private Cloud Compute"); requires an explicit opt-in switch and a new statement before use.
- **Spotlight for session titles** (opt-in), **Smart albums** (saved `SearchIntent`s), **Smart Capture** (live feature-print distance to skip near-duplicates during a shoot), **framing guidance** (from `VisionStage.edgeClipping`/`headroom` computed on preview frames).
