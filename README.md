# PhotoPilot

Native iOS camera app for shooting yourself without a photographer: put the iPhone on a
tripod, pick a countdown, an interval and a shot count, press Start, and PhotoPilot keeps
taking photos into a photoshoot session. Review hundreds of shots fast, keep the good
ones, and export only those to Apple Photos. Everything stays on the device.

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

## Structure
```text
photo-pilot/
├── project.yml                 # XcodeGen spec (targets, settings, Info.plist keys)
├── PhotoPilot/
│   ├── App/                    # entry point, root tabs, environment wiring
│   ├── Camera/                 # AVFoundation engine, devices, capture, preview, camera UI
│   ├── Shooting/               # ShootEngine state machine + controls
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
