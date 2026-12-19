#if os(macOS)
import KanagawaCore
import KanagawaDesign
import SwiftUI

struct MacDJInspectorView: View {
    @Environment(DJStore.self) private var djStore
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var onViewQueue: (() -> Void)? = nil

    @FocusState private var isComposerFocused: Bool
    @State private var draftMessage = ""
    @State private var expandedReceiptIDs: Set<UUID> = []
    @State private var voiceInput = DJVoiceInputController()
    @State private var voiceAutoSendTask: Task<Void, Never>?
    @State private var isPendingVoiceAutoSend = false
    @State private var suppressNextVoiceEditCancel = false
    @State private var trackAccentColor: Color = .accentColor

    private static let quickSteerActions: [(label: String, prompt: String)] = [
        ("Chill", "Make the upcoming set more chill and relaxed."),
        ("Energy", "Bring up the energy for the next few tracks."),
        ("Switch", "Switch the upcoming set to a fresh adjacent vibe.")
    ]

    private static let starterPrompts: [(label: String, prompt: String)] = [
        ("More chill", "Start a chill, laid-back set matched to my taste."),
        ("Higher energy", "Start an upbeat, higher-energy set matched to my taste."),
        ("Deep cuts", "Start a set leaning on deeper album cuts and less obvious picks.")
    ]

    private var markMode: KanagawaDJMarkMode {
        if djStore.isSpeaking || djStore.isTestingVoice || voiceInput.isListening {
            return .speaking
        }
        if djStore.isWorking || djStore.isChatBusy || djStore.isPrefetchingNextSet {
            return .thinking
        }
        return .silent
    }

    private var isBusy: Bool {
        djStore.isWorking || djStore.isChatBusy || djStore.isPrefetchingNextSet
    }

    private var sessionTitle: String {
        let theme = djStore.currentTheme.trimmingCharacters(in: .whitespacesAndNewlines)
        if !theme.isEmpty {
            return theme
        }
        return djStore.isActive ? "Kanagawa DJ" : "DJ Off"
    }

    private var statusText: String {
        if isBusy {
            let status = djStore.workingStatusText.trimmingCharacters(in: .whitespacesAndNewlines)
            return status.isEmpty ? "Working…" : status
        }
        if djStore.isSpeaking {
            return "Speaking"
        }
        return djStore.isActive ? "Live" : "Idle"
    }

    private var statusColor: Color {
        if isBusy {
            return .orange
        }
        if djStore.isActive {
            return .green
        }
        return .secondary
    }

    var body: some View {
        VStack(spacing: 0) {
            sessionHeader

            Divider()

            sessionLog

            Divider()

            composerDock
        }
        .task(id: playbackStore.currentTrack?.artworkURL) {
            await updateTrackAccentColor(for: playbackStore.currentTrack?.artworkURL)
        }
        .onChange(of: isComposerFocused) { _, focused in
            djStore.isUserReplyingOrTyping = focused || voiceInput.isListening || djStore.isChatBusy
        }
        .onChange(of: djStore.isChatBusy) { _, busy in
            djStore.isUserReplyingOrTyping = isComposerFocused || voiceInput.isListening || busy
        }
        .onChange(of: draftMessage) { _, _ in
            if suppressNextVoiceEditCancel {
                suppressNextVoiceEditCancel = false
                return
            }
            if isPendingVoiceAutoSend {
                voiceAutoSendTask?.cancel()
                voiceAutoSendTask = nil
                isPendingVoiceAutoSend = false
            }
        }
        .onDisappear {
            voiceAutoSendTask?.cancel()
            voiceInput.stopListening(emitCompletion: false)
            djStore.isUserReplyingOrTyping = false
        }
    }

    // MARK: - Session Header

    private var sessionHeader: some View {
        HStack(spacing: 10) {
            KanagawaDJMark(
                mode: markMode,
                audioLevel: djStore.speechAudioLevel,
                color: djStore.isActive || markMode != .silent ? trackAccentColor : .secondary,
                size: 28,
                isActive: djStore.isActive || markMode != .silent
            )
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(sessionTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(isBusy ? .orange : .secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if !djStore.isActive {
                Button("Start DJ") {
                    Task { await djStore.startSession() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isBusy)
            } else {
                Menu {
                    Button {
                        Task { await djStore.startSession() }
                    } label: {
                        Label("New Set", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(isBusy)

                    if djStore.isSpeaking {
                        Button {
                            djStore.stopSpeaking()
                        } label: {
                            Label("Stop Speaking", systemImage: "speaker.slash")
                        }
                    }

                    if !djStore.messages.isEmpty {
                        Button {
                            djStore.resetSessionChat()
                        } label: {
                            Label("Clear Chat", systemImage: "trash")
                        }
                    }

                    Divider()

                    Button(role: .destructive) {
                        djStore.stopSession()
                    } label: {
                        Label("End DJ", systemImage: "stop.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(.circle)
                        .macBarHoverCircle()
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("DJ Actions")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Full-Contrast Scrollable Log

    private var sessionLog: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if djStore.messages.isEmpty && !djStore.isChatBusy {
                    emptyState
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(djStore.messages) { message in
                            messageRow(message)
                                .id(message.id)
                        }

                        if djStore.isChatBusy {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text(djStore.workingStatusText.isEmpty ? "Updating mix…" : djStore.workingStatusText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 2)
                            .id("mac-dj-busy")
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("mac-dj-bottom")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: djStore.messages.count) { _, _ in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    proxy.scrollTo("mac-dj-bottom", anchor: .bottom)
                }
            }
            .onChange(of: djStore.isChatBusy) { _, busy in
                guard busy else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    proxy.scrollTo("mac-dj-bottom", anchor: .bottom)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(djStore.isActive ? "Steering active set" : "Start a DJ session")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)

            Text(
                djStore.isActive
                    ? "Ask to shift mood, tempo, or era. Use the Up Next tab to inspect or reorder queued tracks."
                    : "The DJ builds cohesive sets from your listening history and responds to steering cues below."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Self.starterPrompts, id: \.label) { starter in
                    Button {
                        Task {
                            if !djStore.isActive {
                                await djStore.startSession()
                            }
                            await djStore.sendMessage(starter.prompt)
                        }
                    } label: {
                        HStack {
                            Text(starter.label)
                                .font(.caption.weight(.medium))
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                }
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func messageRow(_ message: DJChatMessage) -> some View {
        switch message.role {
        case .user:
            Text(message.text)
                .font(.callout)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.75)
                )
                .frame(maxWidth: .infinity, alignment: .trailing)

        case .assistant:
            Text(message.text)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .receipt:
            if let receipt = message.receipt {
                MacDJReceiptRow(
                    receipt: receipt,
                    isExpanded: expandedReceiptIDs.contains(receipt.id),
                    onToggleExpand: {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                            if expandedReceiptIDs.contains(receipt.id) {
                                expandedReceiptIDs.remove(receipt.id)
                            } else {
                                expandedReceiptIDs.insert(receipt.id)
                            }
                        }
                    },
                    onUndo: { djStore.undoReceipt(receipt.id) },
                    onViewInQueue: { onViewQueue?() }
                )
            } else {
                Text(message.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Bottom Steering Controls & Composer

    private var composerDock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = voiceInput.errorMessage ?? djStore.lastErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }

            HStack(spacing: 6) {
                ForEach(Self.quickSteerActions, id: \.label) { action in
                    Button(action.label) {
                        Task { await djStore.sendMessage(action.prompt) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .disabled(djStore.isChatBusy)
                    .help(action.prompt)
                }
            }

            composerField
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var composerField: some View {
        let hasText = !draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return HStack(alignment: .bottom, spacing: 6) {
            TextField(
                "Steer the mix…",
                text: $draftMessage,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.callout)
            .lineLimit(1...4)
            .focused($isComposerFocused)
            .onSubmit {
                submitDraft(viaVoice: false)
            }
            .padding(.vertical, 3)

            Button {
                toggleMicListening()
            } label: {
                Image(systemName: voiceInput.isListening ? "waveform" : "mic")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(voiceInput.isListening ? Color.accentColor : .secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(.circle)
                    .macBarHoverCircle()
            }
            .buttonStyle(.plain)
            .help(voiceInput.isListening ? "Stop Listening" : "Speak to DJ")

            if hasText {
                Button {
                    submitDraft(viaVoice: isPendingVoiceAutoSend)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(
                            djStore.isChatBusy ? Color.secondary.opacity(0.45) : Color.accentColor,
                            in: .circle
                        )
                }
                .buttonStyle(.plain)
                .disabled(djStore.isChatBusy)
                .help("Send")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 7)
        .padding(.vertical, 5)
        .background(
            voiceInput.isListening ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.05),
            in: .rect(cornerRadius: 9)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(
                    isComposerFocused || voiceInput.isListening
                        ? Color.accentColor.opacity(0.55)
                        : Color.primary.opacity(0.12),
                    lineWidth: isComposerFocused || voiceInput.isListening ? 1.25 : 0.75
                )
        )
    }

    // MARK: - Actions

    private func submitDraft(viaVoice: Bool) {
        voiceAutoSendTask?.cancel()
        voiceAutoSendTask = nil
        isPendingVoiceAutoSend = false
        let text = draftMessage
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !djStore.isChatBusy else { return }
        draftMessage = ""
        Task {
            await djStore.sendMessage(text, viaVoice: viaVoice)
        }
    }

    private func toggleMicListening() {
        voiceAutoSendTask?.cancel()
        voiceAutoSendTask = nil
        isPendingVoiceAutoSend = false

        voiceInput.toggleListening(
            onListeningChanged: { listening in
                playbackStore.setDJListeningDucking(listening)
                djStore.isUserReplyingOrTyping = listening || isComposerFocused || djStore.isChatBusy
            },
            onPartialTranscript: { transcript in
                suppressNextVoiceEditCancel = true
                draftMessage = transcript
            },
            onCompleted: { finalTranscript in
                suppressNextVoiceEditCancel = true
                draftMessage = finalTranscript
                isPendingVoiceAutoSend = true
                voiceAutoSendTask = Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        submitDraft(viaVoice: true)
                    }
                }
            }
        )
    }

    private func updateTrackAccentColor(for url: URL?) async {
        guard let url else {
            trackAccentColor = .accentColor
            return
        }
        if let extracted = await ArtworkColorExtractor.shared.prominentColor(for: url) {
            trackAccentColor = extracted.color
        } else {
            trackAccentColor = .accentColor
        }
    }
}

private struct MacDJReceiptRow: View {
    let receipt: DJQueueReceipt
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onUndo: () -> Void
    let onViewInQueue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Button(action: onToggleExpand) {
                    HStack(spacing: 4) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                        Text(receipt.isUndone ? "\(receipt.summary) · undone" : receipt.summary)
                            .font(.caption.weight(receipt.isAutomatic ? .medium : .regular))
                            .foregroundStyle(receipt.isUndone ? .tertiary : .secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                if receipt.supportsUndo && !receipt.isUndone {
                    Button("Undo", action: onUndo)
                        .font(.caption.weight(.medium))
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .help("Restore previous queue")
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(receipt.tracksAdded.prefix(6), id: \.id) { track in
                        Text("+ \(track.title) — \(track.artist)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if receipt.tracksAdded.count > 6 {
                        Text("+ \(receipt.tracksAdded.count - 6) more")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(receipt.tracksRemoved.prefix(4), id: \.id) { track in
                        Text("− \(track.title) — \(track.artist)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    if !receipt.tracksAdded.isEmpty {
                        Button("View in Up Next", action: onViewInQueue)
                            .font(.caption2.weight(.medium))
                            .buttonStyle(.link)
                            .padding(.top, 2)
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 1.5)
                }
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
