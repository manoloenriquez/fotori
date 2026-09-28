# PhotoPilot

Native iOS camera app for shooting yourself without a photographer: put the iPhone on a
tripod, pick a countdown, an interval and a shot count, press Start, and PhotoPilot keeps
taking photos into a photoshoot session. Review hundreds of shots fast, keep the good
ones, and export only those to Apple Photos. Everything stays on the device.

Product requirements and roadmap: [`docs/PRD.md`](docs/PRD.md).

## Stack
- Runtime: iOS 18.0+, iPhone only, portrait UI (capture orientation follows the device)
- Language: Swift 6 language mode, strict concurrency, approachable concurrency, main-actor-by-default app module
- Frameworks: SwiftUI, AVFoundation, PhotoKit, ImageIO, os.Logger. No third-party packages, no backend, no accounts.
- Project generation: [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.46 (`brew install xcodegen`); built with Xcode 27.0
- Tests: Swift Testing (unit), XCTest (UI)

## Quick Start
```bash
xcodegen generate
open PhotoPilot.xcodeproj
```
`PhotoPilot.xcodeproj` and `PhotoPilot/Info.plist` are generated and gitignored. Edit
`project.yml`, not the project. Signing is automatic for team `L8Y7B5Z7EQ`; change the
team and the `com.manoloenriquez.*` bundle ids in `project.yml` if yours differ.

## Commands
- Regenerate after adding/removing files: `xcodegen generate`
- Build: `xcodebuild -project PhotoPilot.xcodeproj -scheme PhotoPilot -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build`
- Validate (unit + UI tests): `xcodebuild -project PhotoPilot.xcodeproj -scheme PhotoPilot -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test`
- Unit tests only: add `-only-testing:PhotoPilotTests`
- If `xcodebuild` cannot resolve the simulator by name (it happens right after Xcode installs a new runtime), pass its id instead: `xcrun simctl list devices available | grep "iPhone 17 Pro"` → `-destination 'platform=iOS Simulator,id=<UDID>'`

## What works where
| Area | Simulator | Physical iPhone |
| --- | --- | --- |
| Live preview, lenses, focus/exposure, flip | shows an explicit "needs a physical iPhone" state | yes |
| Countdown, interval shooting, sessions | yes, with synthetic JPEG frames (DEBUG only) | yes, real HEIF/JPEG |
| Grid, review cards, favorites, delete | yes | yes |
| Export to Photos | yes (simulator Photos library) | yes |

## Structure
```text
photo-pilot/
├── project.yml                 # XcodeGen spec (targets, settings, Info.plist keys)
├── PhotoPilot/
│   ├── App/                    # entry point, root tabs, onboarding, environment wiring
│   ├── DesignSystem/           # semantic tokens, spacing, typography, haptics, motion, shared components
│   ├── Camera/                 # AVFoundation engine, devices, capture, preview, camera screen
│   ├── Shooting/               # ShootEngine state machine, presets, shoot button, parameter sheets
│   ├── Sessions/               # models, on-disk store, thumbnails, image loading
│   ├── Gallery/                # session list, grid, review
│   ├── Export/                 # PhotoKit export
│   ├── Settings/               # app settings
│   ├── Support/                # logging, haptics, formatters
│   └── Resources/              # asset catalog, privacy manifest
├── PhotoPilotTests/            # Swift Testing
├── PhotoPilotUITests/          # XCTest UI smoke tests (simulator)
└── docs/                       # ARCHITECTURE.md, DEVICE_TESTING.md
```

## Design
Dark, photo-first chrome with one butter-yellow accent (`Theme.brandAccent`) used only for
active states, favorites, selected presets and progress. Tokens, the spacing/radius scale,
the haptic hierarchy and the two springs live in `PhotoPilot/DesignSystem/Theme.swift`;
shared controls (camera buttons, parameter controls, toast, empty state, bottom bar) in
`Components.swift`. Every custom control gives touch-down feedback (`PressableButtonStyle`)
and respects Reduce Motion.

## Simulator vs. device
The simulator has no camera. In DEBUG simulator builds the shoot loop uses a synthetic
capturer that renders labelled JPEG frames, so countdown → capture → session → review →
export can be exercised end to end and by the UI tests. The live preview, lens switching,
focus/exposure, real capture, orientation and interruption handling need a physical
iPhone: see `docs/DEVICE_TESTING.md`.

## Environment
None. No secrets, no network.

## License / Usage
Personal project; not licensed for external distribution.


## Photo Intelligence (v0.3)

Picks, Moments and Search are built and tested but hidden behind Settings › Developer › *Photo Intelligence UI* (debug builds) or the `--intelligence-ui` launch argument until the camera loop passes `docs/DEVICE_TESTING.md`. Design record and answers to the design questions: `docs/PHOTO_INTELLIGENCE.md`.


## TestFlight

Release steps, tester notes and the privacy text: `docs/TESTFLIGHT.md`, `docs/PRIVACY.md`.
