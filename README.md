# Kanagawa

A native SwiftUI YouTube Music client for macOS 26.4+ and iOS 26.4+.

- Built on SwiftUI Liquid Glass (`NavigationSplitView` sidebar + floating capsule player bar on macOS, adaptive tab bar + expandable Now Playing sheet on iOS)
- Direct audio playback pipeline in `KanagawaAudio` with progressive range caching, offline downloads, and 10-band EQ
- Synced word/line lyrics via PetitLyrics, YouTube Music, and LRCLIB with Metal shader karaoke sweep
- Google account sign-in via WebKit session cookies for synced likes, albums, playlists, listening history, song mixes, and playlist editing

## Install (macOS)

### Homebrew

```bash
brew install --cask --no-quarantine espeon/tap/kanagawa
```

If you install without `--no-quarantine`, clear the quarantine attribute after installation (tagged GitHub Releases are ad-hoc signed without Apple notarization):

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
