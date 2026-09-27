# Device test checklist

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

## Numbers to record

Presets per camera: ______ · 100 shots @ 0.5 s wall time: ______ · peak memory: ______ ·
HEIF size at 12 MP: ______ · first-frame time after launch: ______
