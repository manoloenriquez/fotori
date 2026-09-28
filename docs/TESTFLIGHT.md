# TestFlight release — PhotoPilot 0.3.0 (build 1)

## One-time setup in App Store Connect (owner)

1. **My Apps → + → New App**: platform iOS, name *PhotoPilot* (must be unique on the store; have a fallback like *PhotoPilot Camera*), primary language English, bundle ID `com.manoloenriquez.photopilot` (already registered by Xcode's automatic signing), SKU `photopilot`.
2. **App Privacy → Data Types: "Data Not Collected".** True for this build: no analytics, no network calls, photos and analysis stay on the device.
3. **TestFlight → Test Information**: paste the Beta App Description, feedback email and What to Test below. External testers additionally need a **privacy policy URL** (text in `docs/PRIVACY.md`; host it anywhere public) and pass Beta App Review; internal testers (up to 100 on your team) don't.
4. Export compliance is answered in the build (`ITSAppUsesNonExemptEncryption = NO`), so builds won't wait on the encryption question.

## Build and upload

```bash
xcodegen generate
xcodebuild -project PhotoPilot.xcodeproj -scheme PhotoPilot -configuration Release -destination 'generic/platform=iOS' -archivePath build/PhotoPilot.xcarchive -allowProvisioningUpdates archive
xcodebuild -exportArchive -archivePath build/PhotoPilot.xcarchive -exportPath build/export -exportOptionsPlist scripts/ExportOptions.plist -allowProvisioningUpdates
```

`scripts/ExportOptions.plist` exports an App Store Connect IPA to `build/export/`. Upload it with Xcode → Organizer → Distribute App, with Transporter, or by changing `destination` to `upload` in a copy of the plist. **Bump `CURRENT_PROJECT_VERSION` in `project.yml` before every upload**; App Store Connect rejects a repeated build number.

## Beta App Description

PhotoPilot is your personal photographer. Put your iPhone on a tripod or lean it against something, pick a delay, an interval and how many photos, tap Start and walk into frame. PhotoPilot counts you in out loud and takes a series of photos automatically while you pose. Every shoot stays inside the app until you've swiped through it: keep, favorite or reject each photo, then export only the ones you want to your Photos library. No account, nothing uploaded.

## What to Test (build 1)

- Take a few shoots with the phone 2–5 m away: is the countdown easy to hear and follow? Is 10 seconds the right default delay?
- Try the Outfit and Travel presets, the front and back cameras, and the lens buttons (0.5×, 1×, 2×, 3×/5× where your phone has them).
- Mount the phone sideways: do the photos come out landscape and the countdown read upright?
- Review a shoot with swipes, undo a few decisions, then export favorites to Photos. Export the same photos again: you should see "Already in Photos".
- Use Continue Shoot to add more photos to an earlier shoot.
- Take a phone call or open another app mid-shoot: does PhotoPilot pause or stop sensibly and tell you why?
- **Beta: PhotoPilot Picks & Search** (Settings → Beta). After a shoot, the shoot shows "N Moments · M Picks": one recommended photo per group of similar frames. Did it pick the photo you would have picked? Also try the search field on the Sessions tab ("favorites", "yesterday", "full body", the name of a shoot).

Known: Flash and a level indicator aren't in this build. Picks are experimental and never delete anything.

## Feedback email

manolo.l.enriquez@gmail.com (change in App Store Connect if you prefer another address).
