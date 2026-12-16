# Kanagawa

A native SwiftUI YouTube Music client for macOS 26.4+ and iOS 26.4+.

- Built on SwiftUI
- Progressive audio playback, offline downloads, and 10-band EQs
- Synced word/line lyrics
- Sign in with your Youtube Premium account for higher quality!

## Install (macOS)

### Homebrew

```bash
brew install --cask espeon/tap/kanagawa
```

Note that you also need to clear the quarantine attribute after installation (GitHub releases are *not* signed at the moment):

```bash
xattr -dr com.apple.quarantine /Applications/Kanagawa.app
```

### GitHub Releases

Download `Kanagawa-<version>-macOS.dmg` or `Kanagawa-<version>-macOS.zip` from [GitHub Releases](https://github.com/espeon/Kanagawa/releases).

## Build and test from source

Requires **Xcode 26.4+** on macOS 26.4+.

Fetch the gitignored binary/model assets before building or running tests (`Packages/KanagawaKit/Binaries/`):

```bash
./Scripts/fetch-pockettts.sh
# optional: pre-fetch Beat This! CoreML beat/downbeat model (~9 MB):
./Scripts/fetch-beatthis.sh
# or build PocketTTS locally from source (requires Rust toolchain + Xcode):
./Scripts/fetch-pockettts.sh --build
```

Run the `KanagawaKit` Swift package tests (`KanagawaCore`, `KanagawaAudio`, `KanagawaDesign`):

```bash
swift test --package-path Packages/KanagawaKit
```

Build the app via `xcodebuild`:

```bash
xcodebuild -project Kanagawa.xcodeproj -scheme Kanagawa -destination 'platform=macOS' build
xcodebuild -project Kanagawa.xcodeproj -scheme Kanagawa -destination 'generic/platform=iOS Simulator' build
```
