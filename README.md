# Kanagawa

A native SwiftUI YouTube Music client for macOS 26.4+ and iOS 26.4+.

- Built on SwiftUI
- Progressive audio playback, offline downloads, and 10-band EQs
- Synced word/line lyrics
- Sign in with your Youtube Premium account for higher quality!

## Install (macOS)

### Homebrew

```bash
brew install --cask --no-quarantine espeon/tap/kanagawa
```

Note that if you install without `--no-quarantine`, you need to clear the quarantine attribute after installation (tagged GitHub Releases are ad-hoc signed without Apple notarization):

```bash
xattr -dr com.apple.quarantine /Applications/Kanagawa.app
```

### GitHub Releases

Download `Kanagawa-<version>-macOS.dmg` or `Kanagawa-<version>-macOS.zip` from [GitHub Releases](https://github.com/espeon/Kanagawa/releases).

## Build and test from source

Requires **Xcode 26.4+** on macOS 26.4+.

Run the `KanagawaKit` Swift package tests (`KanagawaCore`, `KanagawaAudio`, `KanagawaDesign`):

```bash
swift test --package-path Packages/KanagawaKit
```

Build the app via `xcodebuild`:

```bash
xcodebuild -project Kanagawa.xcodeproj -scheme Kanagawa -destination 'platform=macOS' build
xcodebuild -project Kanagawa.xcodeproj -scheme Kanagawa -destination 'generic/platform=iOS Simulator' build
```

## Releases and Homebrew automation

Tagging a commit (`v*`) triggers [`.github/workflows/release.yml`](.github/workflows/release.yml) to run tests, build a Release `Kanagawa.app`, package `.dmg` + `.zip` + `SHA256SUMS.txt`, and publish a GitHub Release:

```bash
git tag v0.1.0
git push origin v0.1.0
```

To automatically update `Casks/kanagawa.rb` in [`espeon/homebrew-tap`](https://github.com/espeon/homebrew-tap) on each release, add a `HOMEBREW_TAP_TOKEN` repository secret with push access to `espeon/homebrew-tap`.
