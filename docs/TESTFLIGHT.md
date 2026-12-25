# TestFlight release — Fotori 0.3.0

## Rename in App Store Connect (after the Fotori rebrand)

The existing App Store Connect app keeps its bundle ID; only the name changes. **App Store Connect → Fotori's app → App Information → Name → "Fotori"** (the name must be free on the store; fallback *Fotori Camera* or *Fotori: Self Timer*). The TestFlight build name updates with the next upload (build 3, display name Fotori).

## One-time setup in App Store Connect (owner)

1. **My Apps → + → New App**: platform iOS, name *Fotori* (must be unique on the store; have a fallback like *Fotori Camera*), primary language English, bundle ID `com.manoloenriquez.photopilot` (already registered by Xcode's automatic signing), SKU `photopilot`.
2. **App Privacy → Data Types: "Data Not Collected".** True for this build: no analytics, no network calls, photos and analysis stay on the device.
3. **TestFlight → Test Information**: paste the Beta App Description, feedback email and What to Test below. External testers additionally need a **privacy policy URL** (text in `docs/PRIVACY.md`; host it anywhere public) and pass Beta App Review; internal testers (up to 100 on your team) don't.
4. Export compliance is answered in the build (`ITSAppUsesNonExemptEncryption = NO`), so builds won't wait on the encryption question.

## Build and upload

Releases run through the [`asc`](https://github.com/rorkai/App-Store-Connect-CLI) CLI (`brew install asc`), defined in
`.asc/workflow.json`. Run from the repo root.

```bash
asc workflow run check
```

`check` makes an unsigned Release archive: no Apple account, no upload.

```bash
asc workflow run testflight GROUP:"Internal" NOTES:"What changed"
```

`testflight` signs, uploads, waits for processing, then sets the notes and adds the build to that **internal** group
(both optional). It never submits for review and refuses external groups. It uploads for real: agents ask the owner first.

- Once per Mac: `asc auth login` with an App Manager team key, and Xcode signed in to the team (it does the signing).
- Once per app: create the app record on the App Store Connect website.
- It stops on uncommitted changes. `ALLOW_DIRTY:1` overrides that; agents need the owner's OK to use it.
- The build number is set for the archive automatically (highest build in App Store Connect + 1). The version comes from `MARKETING_VERSION`.
- If a run fails, fix the cause and add `--resume RUN_ID` (printed on failure). It won't upload the same build twice.
  A fresh run makes a new build. After changing code, start fresh.

### By hand

```bash
xcodegen generate
xcodebuild -project PhotoPilot.xcodeproj -scheme PhotoPilot -configuration Release -destination 'generic/platform=iOS' -archivePath build/PhotoPilot.xcarchive -allowProvisioningUpdates archive
xcodebuild -exportArchive -archivePath build/PhotoPilot.xcarchive -exportPath build/export -exportOptionsPlist scripts/ExportOptions.plist -allowProvisioningUpdates
```

`scripts/ExportOptions.plist` exports an App Store Connect IPA to `build/export/`. Upload it with Xcode → Organizer → Distribute App, with Transporter, or by changing `destination` to `upload` in a copy of the plist. **When uploading by hand, first set `CURRENT_PROJECT_VERSION` in `project.yml` above the latest uploaded build**; App Store Connect rejects a repeated build number.

## Upload history

| Build | Version | Uploaded | Contents |
|---|---|---|---|
| 1 | 0.3.0 | — | Rejected by validation (90474: universal build, portrait only). Never processed. |
| 2 | 0.3.0 | 2026-09-28 | First TestFlight build (named PhotoPilot). |
| 3 | 0.3.0 | — | Rebrand only; superseded before upload. |
| 4 | 0.3.0 | 2026-09-29 | Fotori name, new onboarding + review hint, off-main shoot audio, Picks & Search in Settings › Beta. |
| 78 | 0.3.0 | 2026-12-25 | Same code as build 4 (commit `73361a0`), renewed because build 4 expires 2026-12-28. Internal and external testers. Numbers 5–77 were never uploaded: a signed test export registered 77. |

## What's new in build 4 (paste into "What to Test")

- The app is now called **Fotori**.
- New first-launch introduction: three short animated steps, then the camera. Replay it any time from Settings › About › How Fotori Works. (Existing testers won't see it automatically; please try the replay and tell us whether it made the app clearer.)
- The first time you review a shoot, a one-time hint shows the swipes.

## Beta App Description

Fotori is your personal photographer. Put your iPhone on a tripod or lean it against something, pick a delay, an interval and how many photos, tap Start and walk into frame. Fotori counts you in out loud and takes a series of photos automatically while you pose. Every shoot stays inside the app until you've swiped through it: keep, favorite or reject each photo, then export only the ones you want to your Photos library. No account, nothing uploaded.

## What to Test (build 1)

- Take a few shoots with the phone 2–5 m away: is the countdown easy to hear and follow? Is 10 seconds the right default delay?
- Try the Outfit and Travel presets, the front and back cameras, and the lens buttons (0.5×, 1×, 2×, 3×/5× where your phone has them).
- Mount the phone sideways: do the photos come out landscape and the countdown read upright?
- Review a shoot with swipes, undo a few decisions, then export favorites to Photos. Export the same photos again: you should see "Already in Photos".
- Use Continue Shoot to add more photos to an earlier shoot.
- Take a phone call or open another app mid-shoot: does Fotori pause or stop sensibly and tell you why?
- **Beta: Fotori Picks & Search** (Settings → Beta). After a shoot, the shoot shows "N Moments · M Picks": one recommended photo per group of similar frames. Did it pick the photo you would have picked? Also try the search field on the Sessions tab ("favorites", "yesterday", "full body", the name of a shoot).

Known: Flash and a level indicator aren't in this build. Picks are experimental and never delete anything.

## Feedback email

manolo.l.enriquez@gmail.com (change in App Store Connect if you prefer another address).
