import KanagawaCore
import SwiftUI

struct ScrobbleSettingsView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(ScrobbleStore.self) private var scrobbleStore

    @State private var verificationMessage: String?
    @State private var verificationSucceeded = false

    var body: some View {
        @Bindable var scrobble = scrobbleStore

        Form {
            Section {
                Toggle("Report to YouTube Music History", isOn: $scrobble.config.youtubeHistoryEnabled)

                if playbackStore.account == nil {
                    Text("Sign in to your Google account in Settings to record plays in your YouTube Music history.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("YouTube Music")
            } footer: {
                Text("Sends play and watch-time beacons when you listen past half the track (or 10s on short tracks) while signed in.")
            }

            Section {
                Toggle("Enable ListenBrainz Scrobbling", isOn: $scrobble.config.listenBrainzEnabled)

                Toggle("Scrobble Music Videos", isOn: $scrobble.config.scrobbleMusicVideos)

                Toggle("Scrobble UGC Videos", isOn: $scrobble.config.scrobbleUGC)

                TextField(
                    "Server URL",
                    text: $scrobble.config.listenBrainzEndpoint,
                    prompt: Text(ListenBrainzClient.defaultEndpoint)
                )
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif

                SecureField("User Token", text: $scrobble.listenBrainzToken)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif

                Button {
                    Task {
                        let result = await scrobbleStore.testListenBrainzConnection()
                        switch result {
                        case let .success(username):
                            verificationSucceeded = true
                            verificationMessage = if let username, !username.isEmpty {
                                "Connected as \(username)."
                            } else {
                                "Token accepted by server."
                            }
                        case let .failure(error):
                            verificationSucceeded = false
                            verificationMessage = error.localizedDescription
                        }
                    }
                } label: {
                    HStack {
                        Text("Test Connection")
                        Spacer()
                        if scrobbleStore.isTestingConnection {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
                .disabled(
                    scrobbleStore.isTestingConnection
                        || scrobbleStore.listenBrainzToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )

                if let verificationMessage {
                    Text(verificationMessage)
                        .font(.caption)
                        .foregroundStyle(verificationSucceeded ? .green : .red)
                } else if let username = scrobbleStore.config.listenBrainzUsername, !username.isEmpty {
                    LabeledContent("Signed in as", value: username)
                }
            } header: {
                Text("ListenBrainz / teal.fm")
            } footer: {
                Text("Defaults to https://api.listenbrainz.org. For teal.fm via Piper (or Maloja / Koito), paste your Piper ListenBrainz-compatible endpoint URL and token.")
            }

            if scrobbleStore.lastScrobbledSummary != nil
                || scrobbleStore.pendingCount > 0
                || scrobbleStore.lastErrorMessage != nil {
                Section("Status") {
                    if let summary = scrobbleStore.lastScrobbledSummary {
                        LabeledContent("Last Scrobbled") {
                            Text(summary)
                                .lineLimit(1)
                        }
                    }

                    if scrobbleStore.pendingCount > 0 {
                        LabeledContent("Queued Offline") {
                            Text("\(scrobbleStore.pendingCount)")
                        }

                        Button("Retry Pending (\(scrobbleStore.pendingCount))") {
                            Task {
                                await scrobbleStore.retryPendingListens()
                            }
                        }
                    }

                    if let error = scrobbleStore.lastErrorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Scrobbling")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
