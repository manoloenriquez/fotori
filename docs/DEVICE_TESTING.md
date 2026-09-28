# Device test checklist

## First device run (2026-09-28, owner's iPhone, from Xcode)

From the console log the owner shared: the back **Triple Camera** configured and the session ran; two 25-photo shoots finished with **0 failed captures** (`reason=countReached`); exports of 6 and 12 photos all succeeded; backgrounding paused the camera and it resumed on return. Found and fixed: the shoot audio activated its session and started speech on the main thread inside Swift concurrency ("can lead to UI unresponsiveness", "unsafeForcedSync called from Swift Concurrent context") — all audio now runs on its own serial queue, and the session is re-activated after an interruption. Not yet checked: every box below still needs ticking by hand (lens presets, landscape exports, interruptions by call, timings).

The simulator has no camera, so everything below needs a physical iPhone (iOS 18+).
Build & run the `PhotoPilot` scheme on the device from Xcode, then work through the list.
Log lines are under subsystem `com.manoloenriquez.photopilot` (Console → filter by subsystem).

## Camera foundation

- [ ] Fresh install: the camera permission prompt appears once, on the Camera tab. Deny → "Camera access is off" with a working Open Settings link; the Sessions and Settings tabs still work. Grant → live preview within ~1 s of launch.
- [ ] Preview is upright portrait, fills the 4:3 area, no stretching.
- [ ] Flip camera: front preview appears mirrored (like the system Camera). Flip back. No black frame longer than ~0.5 s, no crash.
- [ ] Lens capsule shows only lenses this phone has (e.g. 0.5× 1× 2× 3× on a 15 Pro; 0.5× 1× 5× on a Pro Max; 0.5× 1× on a non-Pro; 1× only on the front). Tap each: the field of view changes accordingly. Record the presets shown: ______
- [ ] Pinch: continuous zoom between the smallest preset and 10×; the capsule label follows (e.g. "2.4×"); presets highlight when landed exactly.
- [ ] Tap on the preview: yellow focus box appears at the tap point and fades after ~1.5 s; focus/exposure visibly adjust. Move the phone a lot: it returns to continuous focus.
- [ ] Long-press: box shows "AE/AF LOCK" and stays; moving the phone does not refocus. Tap once to release.
- [ ] Exposure ± button: slider changes brightness live; Reset returns to 0.
- [ ] Grid toggle overlays thirds; persists across launches (Settings → Grid).
- [ ] Interruption: start a phone call (or trigger Siri) on the Camera tab → yellow status text; on return the preview resumes by itself.
- [ ] Background/foreground: home-swipe and return → preview resumes.
- [ ] Split View / another app using the camera (iPad-style scenarios don't apply; note if seen).

## Capture quality and orientation

- [ ] Shoot 3 photos, export one, open it in Photos: HEIF on a HEVC-capable phone (check "Adjust → Info" or the file extension via Files), ~12 MP (e.g. 4032 × 3024), EXIF date matches capture time.
- [ ] Orientation: with the phone mounted **landscape** on the tripod, shoot; exported photos are landscape and upright. Repeat in portrait, upside-down portrait, and the other landscape.
- [ ] Front camera photo with "Mirror front camera photos" ON is mirrored like the preview; OFF is un-mirrored.
- [ ] Settings → Photo format JPEG: new captures are .jpg. Resolution "Maximum" on a 48 MP phone: photos are 48 MP and the interval is visibly slower (expected).

## Interval engine

- [ ] 3 s delay, 1 s interval, 25 shots: countdown 3-2-1 with ticks and haptics (Settings toggles silence them), then one shutter per second, counter reaches 25 / 25, finished summary shows 25 captured, session auto-opens with 25 photos in order.
- [ ] 0.5 s interval, 100 shots: completes; note whether "Interval limited by device" appears and the wall-clock time for 100 shots: ______ s. Memory in Xcode's gauge stays flat (< ~150 MB) during the shoot: ______ MB peak.
- [ ] Fastest, unlimited: runs until Stop; the counter climbs; Stop finishes within ~1 s and the summary count equals the session's photo count.
- [ ] Stop mid-countdown: no session is created.
- [ ] Phone call mid-shoot: shoot pauses with the reason; after the call, Resume continues from the same count; Stop while paused finishes cleanly.
- [ ] Home-swipe mid-shoot: shoot ends with "app went to the background", every photo captured before that is in the session.
- [ ] Phone stays awake during a long shoot (idle timer disabled on the Camera tab) and locks normally on other tabs.
- [ ] Low storage (< ~300 MB free): Start shows the "not enough free space" alert instead of starting.
- [ ] The system shutter sound plays per shot and cannot be silenced (documented iOS behaviour); confirm no additional per-shot sound from the app.

## Sessions, review, export

- [ ] Session list shows title, count, favorites, date, cover thumbnail; rename and delete work (delete removes the folder — check Settings → Storage used drops).
- [ ] Grid scrolls smoothly through a 200+ photo session; thumbnails load progressively; favorites filter and sort work; Select → Select All → favorite/export/delete.
- [ ] Review: swipe right/left/up match the buttons; undo restores; progress "47 / 163"; leaving mid-review and reopening continues where you left off; end-of-review delete asks for confirmation (unless disabled in Settings) and removes files.
- [ ] Export: first export prompts for add-only Photos access; deny → "Photos access is off" with Settings link; grant → progress, then the photos appear in Photos with correct capture dates. Export the same set again → "Already in Photos · skipped" with "Export again". Tap Export twice quickly → no duplicates.
- [ ] Thermal: after a long fastest shoot, if the phone gets hot the top bar shows "Device is hot"; the shoot continues or ends with a clear reason, never a hang.

## v0.2 — distance shooting, feedback, Continue Shoot

- [ ] **Silent switch on**, voice + sounds on: "Starting in 10 seconds", beeps on 3-2-1, a start tone, a soft tick per photo, "Halfway", "Five left", "Done. 25 photos." are all audible from 3 m.
- [ ] Capture sound: exactly **one** sound per photo. In most regions that is PhotoPilot's tick (the system shutter is suppressed). Where suppression isn't allowed (test with a Japan/Korea device if available) the system shutter plays and no tick is added. Record which one you hear: ______
- [ ] Speaker button → **Silent**: no voice, no beeps, no tick **and no system shutter** (outside JP/KR). Button shows the struck-through speaker in yellow. **Sounds only**: beeps and ticks, no voice.
- [ ] Landscape setup: with the phone sideways on the tripod, the grid / speaker / options / flip icons, the lens numbers and "Start" all read upright; the layout itself doesn't move. Photos come out landscape.
- [ ] Music playing in another app keeps playing (mixed), and speech is still intelligible.
- [ ] No vibration at any point during the countdown or the shoot.
- [ ] Rear camera: the white edge pulse flickers once per photo. Front camera: no pulse; check a dark-room front-camera shoot for any light spill in the photos.
- [ ] Landscape tripod, both directions: countdown numeral and status plate read upright; in landscape the plate sits on the viewfinder.
- [ ] Phone call / Siri mid-shoot with a 5 s interval: PAUSED appears within a second (not after the interval), "Paused." is spoken, "Resuming." after.
- [ ] Storage nearly full (fill the disk): SHOOT STOPPED · Storage full · N saved, spoken, never auto-opens.
- [ ] DONE is readable from 3 m and stays ~4 s before the shoot opens.
- [ ] Continue Shoot after changing zoom to 2× and flipping to the front camera: the camera comes back on the front camera at 2×, with the last delay / interval / shots.
- [ ] Continue Shoot then cancel during the countdown: the shoot is unchanged (same photo count, same settings in Shoot Info).

## Usability scenarios (v0.2)

Run each with someone who hasn't used the app. Record for each: points of confusion, unnecessary taps, whether they understood the shoot state, whether they understood it had finished, whether they knew where the photos went, whether they found Continue Shoot.

- **A — Solo portrait.** Phone ~3 m away on a tripod, rear camera, default settings. Take 25 photos, pick the best three. *Did 10 s feel right, too long, too short?* ______
- **B — Outfit.** Full body, walk ~4 m away, Outfit preset (50 photos). Review them all.
- **C — Continue.** Finish a shoot, review about half, return and add another 25. *Did review start on the new photos?*
- **D — Interruption.** Start a shoot, then pull down Control Center, receive a notification, and briefly background the app. *Did the user understand what happened each time?*
- **E — Outdoor visibility.** Bright daylight, front camera. *Is the plate readable at 2 m and 4 m?*
- **F — Noisy place.** Street or café. *Are the cues audible, and does anyone find them annoying?*

## v0.3 — Photo Intelligence (enable Settings › Developer › Photo Intelligence UI first)

- [ ] Shoot 25 photos, open the shoot: the row under the header goes "Analyzing · n / 25" → "N Moments · M Picks" without the grid ever stalling. Time from DONE to Picks ready: ______ s.
- [ ] Start a second shoot while the first is still analysing: the countdown and interval are unaffected (the row shows "Paused while shooting"), analysis resumes after DONE.
- [ ] Low Power Mode on: row shows "Paused in Low Power Mode"; off: resumes on its own.
- [ ] Picks on a real shoot (walk 3–5 m, several poses, ~50 photos): Moments look like *poses*, not hue changes; no two different places are merged. Record Moments / photos: ______ / ______. If poses that should be one Moment are split, note the feature-print distance scale in Console (`intelligence` category) for calibration of `ClusteringParameters`.
- [ ] A deliberately blurred frame (move during capture) never becomes a Pick when a sharp sibling exists; its Moment still shows it under Alternatives.
- [ ] Close your eyes for one frame: the Moment's reason line says "Eyes open" for the recommended frame (only when the face is large enough; at 4 m expect no eye reading).
- [ ] Favorite / Reject / Choose in a Moment persist after relaunch; "Choose" survives Reanalyze Shoot.
- [ ] Export Picks adds exactly the picks to Photos, once.
- [ ] Settings › Developer › Language model: record the value ______ (expect "Available, images" on an iPhone 15 Pro-class device with Apple Intelligence on iOS 27; otherwise "Available, text" or the reason). With images: after Picks appear, the Moment reason line may change once the model pass finishes; the description shows in search results for words like "walking" / "seated".
- [ ] Search on the Sessions tab: "favorites", "yesterday", "1x", "full body", "both of us", the shoot's title, "walking" (image-capable devices only) each return the expected photos; every result opens its shoot; deleting a photo removes it from the results; renaming a shoot updates title search.
- [ ] Timings and thermal: analyse 25 / 100 / 250 / 500-photo shoots (Continue Shoot to build them) and record wall time ______ / ______ / ______ / ______, peak memory ______, thermal state reached ______ (Console: `thermalState`), battery drop ______ %. The camera must stay smooth while a 500-photo analysis runs.
- [ ] Kill the app mid-analysis: on relaunch the row resumes from the checkpoint (no photo is analysed twice — compare "Analyzing · n / N" with where it stopped).

## Numbers to record

Presets per camera: ______ · 100 shots @ 0.5 s wall time: ______ · peak memory: ______ ·
HEIF size at 12 MP: ______ · first-frame time after launch: ______
