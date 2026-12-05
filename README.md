# MiniNote

Offline-first notes client for iOS 17+ and macOS 14+, built as a single SwiftUI target. Bundle ID: `link.orlangur.MiniNote`.

## Features

- Email/password authentication against a configurable MiniNote backend
- Notes with categories, statuses, starring, links/mentions, markdown editing, and offline-first local storage
- Outbox synchronization: local writes are queued and pushed when connectivity returns
- Adaptive compact/regular layout for iPhone, iPad, and macOS
- Profile, settings, two-factor authentication setup, server selection, and feedback screen

## Requirements

- Xcode 27.x (CI uses the `xcode-27` GitHub Actions runner image)
- Node.js 22+ only when rebuilding the web editor bundle in `Packages/SwiftMilkdown`
- For the full live UI-test suite: a MiniNote backend reachable at `http://localhost:9077`

## Building

```bash
xcodebuild build \
  -project MiniNote.xcodeproj \
  -scheme MiniNote \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO
```

macOS build:

```bash
xcodebuild build \
  -project MiniNote.xcodeproj \
  -scheme MiniNote \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO
```

## Testing

Unit tests only (this is what CI runs; no backend required):

```bash
xcodebuild test \
  -project MiniNote.xcodeproj \
  -scheme MiniNote \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:MiniNoteTests \
  -parallel-testing-enabled NO
```

Do not add `CODE_SIGNING_ALLOWED=NO` to the iOS test command: several unit tests exercise Keychain-backed token storage, and Xcode 27 simulator test hosts lose Keychain access when signing is forcibly disabled.

Full local suite, including UI tests:

```bash
xcodebuild test \
  -project MiniNote.xcodeproj \
  -scheme MiniNote \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO
```

The live UI tests expect the backend health endpoint at `localhost:9077` and create fresh test accounts at runtime. They are intentionally not part of the default GitHub Actions CI job, mirroring the Android project where instrumented/device tests are separate from CI unit tests.

## Editor package

`Packages/SwiftMilkdown` is a vendored Swift Package. Its generated web bundle is committed under `Sources/SwiftMilkdown/Resources/Editor`, so ordinary Xcode builds do not need Node.js.

After changing TypeScript/CSS sources, regenerate and commit the bundle:

```bash
cd Packages/SwiftMilkdown
corepack enable
pnpm install --frozen-lockfile
pnpm typecheck
pnpm build
```

Locally this can also be done through Docker with `./scripts/build-editor.sh`. CI verifies both the TypeScript build and that the generated bundle is in sync with the committed files.

## CI/CD

- `.github/workflows/ci.yml` runs on pushes and pull requests: editor typecheck/build, generated-bundle freshness check, iOS Simulator unit tests, and a macOS build.
- `.github/workflows/release.yml` runs on tags `v*` and produces a signed iOS `.ipa` plus `.xcarchive.zip` as GitHub release assets.

The release tag must exactly match `MARKETING_VERSION` in `MiniNote.xcodeproj/project.pbxproj` prefixed with `v` (for example, `v1.0.0` for `MARKETING_VERSION = 1.0.0`).

### Release secrets

The release workflow uses Xcode cloud-managed signing through an App Store Connect API key; no `.p12` certificate or `.mobileprovision` file is stored in CI. Configure these repository secrets before tagging a release:

- `ASC_KEY_P8` — full raw contents of the App Store Connect API key `.p8` file
- `ASC_KEY_ID` — App Store Connect API key ID
- `ASC_ISSUER_ID` — App Store Connect issuer ID
- `APPLE_TEAM_ID` — Apple Developer Team ID

The exported IPA uses the `app-store-connect` distribution method. It is an App Store distribution artifact, not an ad-hoc build for direct installation on arbitrary devices.

## Repository layout

- `MiniNote/` — application source, assets, localization, entitlements
- `MiniNoteTests/` — unit and repository/sync tests
- `MiniNoteUITests/` — XCTest UI tests, including live-backend scenarios
- `Packages/SwiftMilkdown/` — vendored markdown editor package
- `.github/workflows/` — CI and release automation

User-specific Xcode state, design source packs, agent notes, signing material, and local build artifacts are intentionally excluded through `.gitignore`.
