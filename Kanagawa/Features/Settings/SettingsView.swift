import KanagawaCore
import KanagawaDesign
import SwiftUI

struct SettingsView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(ScrobbleStore.self) private var scrobbleStore
    @Environment(LyricsTranslationStore.self) private var translationStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage("scrubberStyle") private var scrubberStyleRaw: String = ScrubberStyle.apple.rawValue
    @AppStorage("scrubberEasterEggUnlocked") private var scrubberEasterEggUnlocked = false

    @State private var isSignInPresented = false
    @State private var isCookieImportPresented = false
    @State private var accountErrorMessage: String?
    @State private var versionTapCount = 0
    @State private var unlockHapticTrigger = 0
    @State private var cacheBytes: Int64 = 0

    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        @Bindable var store = playbackStore
        @Bindable var downloads = downloadStore

        NavigationStack {
            Form {
                Section("Account") {
                    if playbackStore.isRestoringSession {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Restoring Google session…")
                                .foregroundStyle(.secondary)
                        }
                    } else if let account = playbackStore.account {
                        HStack(spacing: 12) {
                            AsyncImage(url: account.avatarURL) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFill()
                                } else {
                                    Image(systemName: "person.crop.circle.fill")
                                        .resizable()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 44, height: 44)
                            .clipShape(.circle)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.name)
                                    .font(.body.weight(.semibold))
                                if let detail = account.email ?? account.channelHandle {
                                    Text(detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        if playbackStore.availableAccounts.count > 1 {
                            Menu {
                                ForEach(playbackStore.availableAccounts) { channel in
                                    Button {
                                        Task {
                                            accountErrorMessage = nil
                                            do {
                                                try await playbackStore.switchAccount(to: channel)
                                                await libraryStore.syncWithYouTubeMusic()
                                            } catch {
                                                accountErrorMessage = error.localizedDescription
                                            }
                                        }
                                    } label: {
                                        HStack {
                                            Text(channelDisplayTitle(channel))
                                            if channel.isSelected {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                HStack {
                                    Label("Switch Channel", systemImage: "person.2")
                                    Spacer()
                                    if playbackStore.isSwitchingAccount {
                                        ProgressView()
                                            .controlSize(.small)
                                    }
                                }
                            }
                            .disabled(playbackStore.isSwitchingAccount)
                        }

                        if let accountErrorMessage {
                            Text(accountErrorMessage)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        Button("Sign Out", role: .destructive) {
                            accountErrorMessage = nil
                            Task { await playbackStore.signOut() }
                        }
                    } else {
                        Button("Sign in with Google", systemImage: "person.crop.circle.badge.plus") {
                            isSignInPresented = true
                        }

                        Button("Import Browser Cookies", systemImage: "key.horizontal") {
                            isCookieImportPresented = true
                        }
                    }
                }

                Section("Scrobbling") {
                    NavigationLink {
                        ScrobbleSettingsView()
                    } label: {
                        LabeledContent("Scrobbling") {
                            Text(scrobbleSummaryText)
                        }
                    }
                }

                Section("Lyrics") {
                    NavigationLink {
                        LyricsTranslationSettingsView()
                    } label: {
                        LabeledContent("Lyrics Translation") {
                            Text(translationSummaryText)
                        }
                    }
                }

                Section("Audio") {
                    Toggle("Loudness Normalization", isOn: $store.loudnessNormalizationEnabled)

                    NavigationLink {
                        EQSheetView()
                    } label: {
                        LabeledContent("Equalizer") {
                            Text(
                                playbackStore.eqConfiguration.isEnabled
                                    ? playbackStore.eqConfiguration.preset.displayName
                                    : "Off"
                            )
                        }
                    }

                    if let stream = playbackStore.activeStream {
                        LabeledContent("Active Stream") {
                            Text("\(stream.container.displayName) • itag \(stream.itag)")
                        }
                        LabeledContent("Bitrate & Client") {
                            Text("\(stream.bitrate / 1000) kbps • \(stream.clientName)")
                        }
                        if let lufs = stream.loudnessDb {
                            LabeledContent("Track Loudness") {
                                Text("\(String(format: "%.1f", lufs)) LUFS")
                            }
                        }
                    }
                }

                Section("Storage & Downloads") {
                    LabeledContent("Offline Downloads") {
                        Text(ByteCountFormatter.string(fromByteCount: downloadStore.totalDownloadedBytes, countStyle: .file))
                    }

                    Picker("Storage Cap", selection: $downloads.storageCapMB) {
                        Text("512 MB").tag(512)
                        Text("1 GB").tag(1024)
                        Text("2 GB").tag(2048)
                        Text("5 GB").tag(5120)
                        Text("Unlimited").tag(0)
                    }

                    LabeledContent("Stream Cache") {
                        Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                    }

                    Button("Clear Stream Cache") {
                        Task {
                            await downloadStore.clearStreamCache()
                            cacheBytes = await downloadStore.streamCacheBytes()
                        }
                    }

                    Button("Remove All Downloads", role: .destructive) {
                        downloadStore.removeAllDownloads()
                    }
                    .disabled(downloadStore.downloadedTrackIDs.isEmpty)
                }

                if scrubberEasterEggUnlocked {
                    Section("Scrubber") {
                        Picker("Style", selection: $scrubberStyleRaw) {
                            Text("Apple").tag(ScrubberStyle.apple.rawValue)
                            Text("Squiggly (M3)").tag(ScrubberStyle.squiggly.rawValue)
                        }
                    }
                }

                Section("Diagnostics") {
                    NavigationLink {
                        LogsView()
                    } label: {
                        Label("Logs", systemImage: "doc.text.magnifyingglass")
                    }
                }

                Section("About") {
                    LabeledContent("Version", value: appVersionText)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            handleVersionTap()
                        }
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                cacheBytes = await downloadStore.streamCacheBytes()
                if playbackStore.account != nil && playbackStore.availableAccounts.isEmpty {
                    await playbackStore.refreshAvailableAccounts()
                }
            }
            #if canImport(WebKit)
            .sheet(isPresented: $isSignInPresented) {
                GoogleSignInSheet(onSwitchToCookieImport: {
                    isCookieImportPresented = true
                })
            }
            #endif
            .sheet(isPresented: $isCookieImportPresented) {
                CookieImportSheet()
            }
            .sensoryFeedback(.success, trigger: unlockHapticTrigger)
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
    }

    private var scrobbleSummaryText: String {
        let cfg = scrobbleStore.config
        var parts: [String] = []
        if cfg.listenBrainzEnabled {
            if let user = cfg.listenBrainzUsername, !user.isEmpty {
                parts.append("ListenBrainz (\(user))")
            } else {
                parts.append("ListenBrainz")
            }
        }
        if cfg.youtubeHistoryEnabled {
            parts.append("YT Music")
        }
        return parts.isEmpty ? "Off" : parts.joined(separator: " • ")
    }

    private var translationSummaryText: String {
        guard translationStore.config.isEnabled else { return "Off" }
        let lang = translationStore.targetLanguageDisplayName()
        switch translationStore.config.provider {
        case .apple:
            return "Apple (\(lang))"
        case .openAI:
            return "API (\(lang))"
        }
    }

    private func channelDisplayTitle(_ channel: BrandAccount) -> String {
        if let handle = channel.handle, !handle.isEmpty {
            return "\(channel.name) (\(handle))"
        }
        if let byline = channel.byline, !byline.isEmpty {
            return "\(channel.name) (\(byline))"
        }
        return channel.name
    }

    private func handleVersionTap() {
        guard !scrubberEasterEggUnlocked else { return }
        versionTapCount += 1
        if versionTapCount >= 7 {
            scrubberEasterEggUnlocked = true
            scrubberStyleRaw = ScrubberStyle.squiggly.rawValue
            versionTapCount = 0
            unlockHapticTrigger += 1
        }
    }
}
