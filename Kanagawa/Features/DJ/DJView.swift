import KanagawaCore
import KanagawaDesign
import SwiftUI

struct DJView: View {
    @Environment(DJStore.self) private var djStore
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var isEmbeddedBelowPlayer: Bool = false
    var usesTwoColumnLandscape: Bool = false
    var scrollProgress: CGFloat = 1
    var stageCoordinateSpaceName: String? = nil
    var onMarkGeometryChange: ((DJBackdropShockwave?) -> Void)? = nil
    var onDismissToPlayer: (() -> Void)? = nil
    var onViewQueue: (() -> Void)? = nil
    var onOpenArtist: ((Track) -> Void)? = nil
    var onOpenAlbum: ((Track) -> Void)? = nil
    var pendingReplyRequestID: UUID? = nil
    var pendingMicRequestID: UUID? = nil

    @FocusState private var isInputFocused: Bool
    @State private var draftMessage = ""
    @State private var trackedMarkFrame: CGRect = .zero
    @State private var expandedReceiptIDs: Set<UUID> = []
    @State private var isFullHistoryPresented = false
    @State private var isReplyingHoldActive = false
    @State private var isUserScrollingHistory = false
    @State private var voiceInput = DJVoiceInputController()
    @State private var voiceAutoSendTask: Task<Void, Never>?
    @State private var replyReturnTask: Task<Void, Never>?
    @State private var isPendingVoiceAutoSend = false
    @State private var suppressNextVoiceEditCancel = false
    @State private var trackAccentColor: Color = .white

    private static let quickSteerPrompts: [(label: String, prompt: String)] = [
        ("More chill", "Make the upcoming set more chill and relaxed."),
        ("Higher energy", "Bring up the energy for the next few tracks."),
        ("Switch vibe", "Switch the upcoming set to a fresh adjacent vibe.")
    ]

    private var ink: Color {
        colorScheme == .light ? .black : .white
    }

    private var isReplying: Bool {
        isInputFocused
            || voiceInput.isListening
            || isReplyingHoldActive
            || djStore.isChatBusy
            || isPendingVoiceAutoSend
    }

    private var markMode: KanagawaDJMarkMode {
        if djStore.isSpeaking || djStore.isTestingVoice || voiceInput.isListening {
            return .speaking
        }
        if djStore.isWorking || djStore.isChatBusy || djStore.isPrefetchingNextSet {
            return .thinking
        }
        return .silent
    }

    private var shockwaveIntensity: Double {
        switch markMode {
        case .speaking:
            return min(1.0, 0.28 + djStore.speechAudioLevel * 0.72)
        case .thinking:
            return 0.35
        case .silent:
            return djStore.isActive ? 0.14 : 0.08
        }
    }

    private var sessionTitle: String {
        let theme = djStore.currentTheme.trimmingCharacters(in: .whitespacesAndNewlines)
        if !theme.isEmpty {
            return theme
        }
        return djStore.isActive ? "Kanagawa DJ" : "DJ Off"
    }

    private var sessionSubtitle: String? {
        if djStore.isWorking || djStore.isChatBusy || djStore.isPrefetchingNextSet {
            return djStore.workingStatusText
        }
        return nil
    }

    var body: some View {
        let clampedProgress = min(max(scrollProgress, 0), 1)
        let grabberRevealOpacity = Double(min(max((clampedProgress - 0.65) / 0.35, 0), 1))
        let vibeRevealOpacity = Double(min(max((clampedProgress - 0.20) / 0.45, 0), 1))

        VStack(spacing: usesTwoColumnLandscape ? 10 : 12) {
            if isEmbeddedBelowPlayer {
                topPullToPlayerHandle
                    .opacity(grabberRevealOpacity)
            }

            if usesTwoColumnLandscape {
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 14) {
                        if isEmbeddedBelowPlayer {
                            sharedMiniHeader
                        }

                        sessionMasthead
                            .opacity(isEmbeddedBelowPlayer ? vibeRevealOpacity : 1)

                        if djStore.isActive && djStore.ownsUpcomingQueue {
                            upNextPreviewList
                        }

                        Spacer(minLength: 0)

                        quickSteerRow
                    }
                    .frame(minWidth: 260, maxWidth: 340, maxHeight: .infinity, alignment: .topLeading)

                    VStack(spacing: 10) {
                        historyFeed
                        composerSection
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                if isEmbeddedBelowPlayer {
                    sharedMiniHeader
                }

                sessionMasthead
                    .opacity(isEmbeddedBelowPlayer ? vibeRevealOpacity : 1)

                historyFeed

                if djStore.isActive && djStore.ownsUpcomingQueue {
                    upNextPreviewList
                }

                quickSteerRow

                composerSection
            }
        }
        .padding(.bottom, isEmbeddedBelowPlayer ? 0 : 6)
        .sheet(isPresented: $isFullHistoryPresented) {
            DJFullHistorySheet(
                onUndoReceipt: { djStore.undoReceipt($0) },
                onViewQueue: {
                    isFullHistoryPresented = false
                    onViewQueue?()
                }
            )
        }
        .onChange(of: isReplying) { _, replying in
            djStore.isUserReplyingOrTyping = replying
        }
        .onChange(of: isInputFocused) { _, focused in
            if focused {
                isReplyingHoldActive = true
                replyReturnTask?.cancel()
            } else {
                scheduleReturnToResting()
            }
        }
        .onChange(of: djStore.isChatBusy) { _, busy in
            if !busy && !isInputFocused && !voiceInput.isListening {
                scheduleReturnToResting()
            }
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
            if isReplyingHoldActive && !isInputFocused {
                scheduleReturnToResting()
            }
        }
        .onChange(of: pendingReplyRequestID) { _, newID in
            guard newID != nil else { return }
            isReplyingHoldActive = true
            isInputFocused = true
        }
        .onChange(of: pendingMicRequestID) { _, newID in
            guard newID != nil else { return }
            toggleMicListening()
        }
        .onChange(of: shockwaveIntensity) { _, _ in
            emitShockwave(for: trackedMarkFrame)
        }
        .task(id: playbackStore.currentTrack?.artworkURL) {
            await updateTrackAccentColor(for: playbackStore.currentTrack?.artworkURL)
        }
        .onDisappear {
            voiceAutoSendTask?.cancel()
            replyReturnTask?.cancel()
            voiceInput.stopListening(emitCompletion: false)
            djStore.isUserReplyingOrTyping = false
            onMarkGeometryChange?(nil)
        }
    }

    // MARK: - Top Grabber & Shared Track Header

    private var topPullToPlayerHandle: some View {
        Button {
            onDismissToPlayer?()
        } label: {
            Capsule()
                .fill(ink.opacity(0.36))
                .frame(width: 38, height: 5)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Return to Player")
    }

    @ViewBuilder
    private var sharedMiniHeader: some View {
        if let track = playbackStore.currentTrack {
            HStack(spacing: 12) {
                AsyncImage(url: track.artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        ink.opacity(0.14)
                    }
                }
                .frame(width: 42, height: 42)
                .clipShape(.rect(cornerRadius: 6))
                .shadow(color: .black.opacity(0.28), radius: 8, y: 3)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(ink.opacity(0.62))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                let isLiked = libraryStore.isTrackSaved(track.id)
                Button {
                    libraryStore.toggleSaveTrack(track)
                } label: {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .font(.body.weight(.medium))
                        .foregroundStyle(isLiked ? Color.accentColor : ink.opacity(0.84))
                        .frame(width: 30, height: 30)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isLiked ? "Remove from Library" : "Like")

                miniMoreMenu
            }
        }
    }

    private var miniMoreMenu: some View {
        Menu {
            NowPlayingTrackMenuContent(
                onOpenArtist: onOpenArtist,
                onOpenAlbum: onOpenAlbum,
                onOpenHistory: djStore.messages.isEmpty ? nil : { isFullHistoryPresented = true },
                onAfterEndDJ: { onDismissToPlayer?() }
            )
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.medium))
                .foregroundStyle(ink.opacity(0.84))
                .frame(width: 30, height: 30)
                .contentShape(.circle)
        }
        .menuOrder(.fixed)
    }

    // MARK: - Top Session Status Row (Vibe Rendered Once)

    private var sessionMasthead: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sessionTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ink.opacity(0.88))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)

                if let subtitle = sessionSubtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.42).opacity(0.90))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if !djStore.isActive {
                Button("Start DJ") {
                    Task { await djStore.startSession() }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .overlay(Capsule().stroke(ink.opacity(0.28), lineWidth: 0.75))
                .buttonStyle(.tactile)
                .disabled(djStore.isWorking)
            } else if !djStore.messages.isEmpty {
                Button("Recent") {
                    isFullHistoryPresented = true
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(ink.opacity(0.56))
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Bottom-Anchored DJ Voice History & Phase Ring

    private enum DJMarkAnchor: Equatable {
        case message(UUID)
        case bottom
    }

    private var markZoomTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .scale(scale: 0.45).combined(with: .opacity),
            removal: .scale(scale: 0.45).combined(with: .opacity)
        )
    }

    private var activeDJPhaseMark: some View {
        KanagawaDJMark(
            mode: markMode,
            audioLevel: djStore.speechAudioLevel,
            color: trackAccentColor,
            size: 44,
            isActive: djStore.isActive || markMode != .silent
        )
        .onGeometryChange(for: CGRect.self) { markProxy in
            guard let space = stageCoordinateSpaceName else { return .zero }
            return markProxy.frame(in: .named(space))
        } action: { frame in
            guard frame.width > 0 else { return }
            trackedMarkFrame = frame
            emitShockwave(for: frame)
        }
    }

    private var historyFeed: some View {
        let messages = djStore.messages
        let latestAssistantID = messages.last(where: { $0.role == .assistant })?.id
        let markAnchor: DJMarkAnchor = if djStore.isChatBusy {
            .bottom
        } else if let latestAssistantID {
            .message(latestAssistantID)
        } else {
            .bottom
        }

        return GeometryReader { feedGeo in
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Spacer(minLength: 0)

                        if !messages.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                                    let restOpacity = restingOpacity(index: index, total: messages.count)
                                    VStack(alignment: .leading, spacing: 10) {
                                        if markAnchor == .message(message.id) {
                                            activeDJPhaseMark
                                                .padding(.top, 2)
                                                .transition(markZoomTransition)
                                        }

                                        historyRow(
                                            message,
                                            isLatestAssistant: message.id == latestAssistantID
                                        )
                                        .opacity(isReplying ? 1.0 : restOpacity)
                                    }
                                    .id(message.id)
                                }
                            }
                        }

                        if markAnchor == .bottom {
                            activeDJPhaseMark
                                .padding(.top, messages.isEmpty ? 0 : 14)
                                .transition(markZoomTransition)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("dj-feed-bottom")
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                    .frame(
                        maxWidth: .infinity,
                        minHeight: feedGeo.size.height,
                        alignment: .bottomLeading
                    )
                    .animation(
                        reduceMotion ? .easeInOut(duration: 0.2) : KanagawaSprings.state,
                        value: markAnchor
                    )
                }
                .defaultScrollAnchor(.bottom)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: isReplying ? .black : .clear, location: 0),
                            .init(color: .black, location: isReplying ? 0.0 : 0.14),
                            .init(color: .black, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .onScrollPhaseChange { _, phase in
                    isUserScrollingHistory = (phase != .idle)
                    if phase == .idle && isReplying && !isInputFocused {
                        scheduleReturnToResting()
                    } else {
                        replyReturnTask?.cancel()
                    }
                }
                .onChange(of: djStore.messages.count) { _, _ in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo("dj-feed-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: djStore.isChatBusy) { _, busy in
                    guard busy else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo("dj-feed-bottom", anchor: .bottom)
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : KanagawaSprings.state, value: isReplying)
    }

    private func restingOpacity(index: Int, total: Int) -> Double {
        guard total > 1 else { return 1.0 }
        let distFromBottom = (total - 1) - index
        switch distFromBottom {
        case 0: return 1.0
        case 1: return 0.70
        case 2: return 0.42
        default: return 0.22
        }
    }

    @ViewBuilder
    private func historyRow(_ message: DJChatMessage, isLatestAssistant: Bool) -> some View {
        switch message.role {
        case .user:
            Text(message.text)
                .font(.subheadline)
                .foregroundStyle(ink.opacity(0.86))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(ink.opacity(0.08), in: .capsule)
                .overlay(Capsule().stroke(ink.opacity(0.15), lineWidth: 0.75))
                .frame(maxWidth: .infinity, alignment: .trailing)

        case .assistant:
            Text(message.text)
                .font(isLatestAssistant ? .body.weight(.medium) : .callout)
                .foregroundStyle(ink.opacity(isLatestAssistant ? 0.94 : 0.68))
                .lineSpacing(3.5)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .receipt:
            if let receipt = message.receipt {
                DJReceiptInlineRow(
                    receipt: receipt,
                    ink: ink,
                    isExpanded: expandedReceiptIDs.contains(receipt.id),
                    onToggleExpand: {
                        if expandedReceiptIDs.contains(receipt.id) {
                            expandedReceiptIDs.remove(receipt.id)
                        } else {
                            expandedReceiptIDs.insert(receipt.id)
                        }
                    },
                    onUndo: { djStore.undoReceipt(receipt.id) },
                    onViewInQueue: { onViewQueue?() }
                )
            } else {
                Text(message.text)
                    .font(.caption)
                    .foregroundStyle(ink.opacity(0.52))
            }
        }
    }

    // MARK: - Conditional "Up Next" Preview (DJ-Owned Only)

    private var upNextPreviewList: some View {
        let upNext = playbackStore.queueState.upNext
        let previewTracks = Array(upNext.prefix(3).map(\.track))
        let countLabel = upNext.count == 1 ? "1 track" : "\(upNext.count) tracks"

        return VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(ink.opacity(0.10))
                .frame(height: 0.75)

            HStack(alignment: .firstTextBaseline) {
                Text("Up next")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ink.opacity(0.56))
                Spacer()
                Text(countLabel)
                    .font(.caption2)
                    .foregroundStyle(ink.opacity(0.42))
            }

            VStack(spacing: 7) {
                ForEach(previewTracks, id: \.id) { track in
                    HStack(spacing: 10) {
                        AsyncImage(url: track.artworkURL) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                ink.opacity(0.14)
                            }
                        }
                        .frame(width: 28, height: 28)
                        .clipShape(.rect(cornerRadius: 4))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(ink.opacity(0.86))
                                .lineLimit(1)
                            Text(track.artist)
                                .font(.caption2)
                                .foregroundStyle(ink.opacity(0.50))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
            }
            .onTapGesture {
                onViewQueue?()
            }
        }
    }

    // MARK: - Hairline Steering Strip & Composer

    private var quickSteerRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.quickSteerPrompts, id: \.label) { item in
                    Button(item.label) {
                        isReplyingHoldActive = true
                        Task {
                            await djStore.sendMessage(item.prompt)
                            scheduleReturnToResting()
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ink.opacity(0.72))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .overlay(Capsule().stroke(ink.opacity(0.15), lineWidth: 0.75))
                    .buttonStyle(.tactile)
                    .disabled(djStore.isChatBusy)
                }
            }
            .padding(.vertical, 1)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    @ViewBuilder
    private var composerSection: some View {
        if let error = voiceInput.errorMessage ?? djStore.lastErrorMessage {
            Text(error)
                .font(.caption)
                .foregroundStyle(.red.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        composerRow
    }

    private var composerRow: some View {
        let hasText = !draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return HStack(spacing: 8) {
            TextField(
                "",
                text: $draftMessage,
                prompt: Text("Steer the mix…").foregroundStyle(ink.opacity(0.40))
            )
            .textFieldStyle(.plain)
            .font(.subheadline)
            .foregroundStyle(ink)
            .focused($isInputFocused)
            .onSubmit {
                submitDraft(viaVoice: false)
            }

            Button {
                toggleMicListening()
            } label: {
                Image(systemName: voiceInput.isListening ? "waveform" : "mic")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(voiceInput.isListening ? Color.accentColor : ink.opacity(0.58))
                    .frame(width: 26, height: 26)
                    .contentShape(.circle)
            }
            .buttonStyle(.tactile)
            .accessibilityLabel(voiceInput.isListening ? "Stop Listening" : "Speak to DJ")

            if hasText {
                Button {
                    submitDraft(viaVoice: isPendingVoiceAutoSend)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(width: 24, height: 24)
                        .background(djStore.isChatBusy ? ink.opacity(0.32) : ink, in: .circle)
                }
                .buttonStyle(.tactile)
                .disabled(djStore.isChatBusy)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(
            voiceInput.isListening ? Color.accentColor.opacity(0.14) : ink.opacity(0.07),
            in: .capsule
        )
        .overlay(
            Capsule().stroke(
                voiceInput.isListening ? Color.accentColor.opacity(0.35) : ink.opacity(0.15),
                lineWidth: 0.75
            )
        )
    }

    // MARK: - Actions & Helpers

    private func submitDraft(viaVoice: Bool) {
        voiceAutoSendTask?.cancel()
        voiceAutoSendTask = nil
        isPendingVoiceAutoSend = false
        let text = draftMessage
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !djStore.isChatBusy else { return }
        draftMessage = ""
        isReplyingHoldActive = true
        Task {
            await djStore.sendMessage(text, viaVoice: viaVoice)
            scheduleReturnToResting()
        }
    }

    private func toggleMicListening() {
        voiceAutoSendTask?.cancel()
        voiceAutoSendTask = nil
        isPendingVoiceAutoSend = false
        isReplyingHoldActive = true

        voiceInput.toggleListening(
            onListeningChanged: { listening in
                playbackStore.setDJListeningDucking(listening)
            },
            onPartialTranscript: { transcript in
                suppressNextVoiceEditCancel = true
                draftMessage = transcript
            },
            onCompleted: { finalTranscript in
                suppressNextVoiceEditCancel = true
                draftMessage = finalTranscript
                // Brief editable preview before auto-firing so misheard words can be corrected.
                isPendingVoiceAutoSend = true
                voiceAutoSendTask = Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    guard !Task.isCancelled, isPendingVoiceAutoSend else { return }
                    submitDraft(viaVoice: true)
                }
            }
        )
    }

    private func scheduleReturnToResting() {
        replyReturnTask?.cancel()
        replyReturnTask = Task {
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled,
                  !isInputFocused,
                  !voiceInput.isListening,
                  !isUserScrollingHistory,
                  !djStore.isChatBusy,
                  !isPendingVoiceAutoSend else {
                return
            }
            isReplyingHoldActive = false
        }
    }

    private func emitShockwave(for frame: CGRect) {
        guard stageCoordinateSpaceName != nil,
              frame.width > 0,
              (!isEmbeddedBelowPlayer || playbackStore.isDJPagePresented) else {
            return
        }
        onMarkGeometryChange?(
            DJBackdropShockwave(
                stageCenter: CGPoint(x: frame.midX, y: frame.midY),
                ringRadius: frame.width * 0.5,
                intensity: shockwaveIntensity
            )
        )
    }

    private func updateTrackAccentColor(for url: URL?) async {
        guard let url else {
            trackAccentColor = ink
            return
        }
        if let extracted = await ArtworkColorExtractor.shared.prominentColor(for: url) {
            trackAccentColor = extracted.color
        } else {
            trackAccentColor = ink
        }
    }
}

private struct DJReceiptInlineRow: View {
    let receipt: DJQueueReceipt
    let ink: Color
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onUndo: () -> Void
    let onViewInQueue: () -> Void

    private var summaryColor: Color {
        if receipt.isUndone {
            return ink.opacity(0.38)
        }
        return ink.opacity(0.52)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Button(action: onToggleExpand) {
                    Text(receipt.isUndone ? "\(receipt.summary) · undone" : receipt.summary)
                        .font(.caption.weight(receipt.isAutomatic ? .medium : .regular))
                        .foregroundStyle(summaryColor)
                        .multilineTextAlignment(.leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if receipt.supportsUndo && !receipt.isUndone {
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(ink.opacity(0.40))
                    Button("Undo", action: onUndo)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ink.opacity(0.76))
                        .buttonStyle(.plain)
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(receipt.tracksAdded.prefix(5), id: \.id) { track in
                        Text("+ \(track.title) — \(track.artist)")
                            .font(.caption2)
                            .foregroundStyle(ink.opacity(0.62))
                            .lineLimit(1)
                    }
                    if receipt.tracksAdded.count > 5 {
                        Text("+ \(receipt.tracksAdded.count - 5) more")
                            .font(.caption2)
                            .foregroundStyle(ink.opacity(0.46))
                    }
                    ForEach(receipt.tracksRemoved.prefix(3), id: \.id) { track in
                        Text("− \(track.title) — \(track.artist)")
                            .font(.caption2)
                            .foregroundStyle(ink.opacity(0.46))
                            .lineLimit(1)
                    }

                    if !receipt.tracksAdded.isEmpty {
                        Button("View in Queue", action: onViewInQueue)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(ink.opacity(0.78))
                            .padding(.top, 2)
                    }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(ink.opacity(0.18))
                        .frame(width: 1.5)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DJFullHistorySheet: View {
    @Environment(DJStore.self) private var djStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let onUndoReceipt: (UUID) -> Void
    let onViewQueue: () -> Void

    @State private var expandedIDs: Set<UUID> = []

    private var ink: Color {
        colorScheme == .light ? .black : .white
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(djStore.messages) { message in
                        switch message.role {
                        case .user:
                            Text(message.text)
                                .font(.subheadline)
                                .foregroundStyle(ink.opacity(0.86))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(ink.opacity(0.08), in: .capsule)
                                .overlay(Capsule().stroke(ink.opacity(0.15), lineWidth: 0.75))
                                .frame(maxWidth: .infinity, alignment: .trailing)

                        case .assistant:
                            Text(message.text)
                                .font(.callout)
                                .foregroundStyle(ink.opacity(0.92))
                                .frame(maxWidth: .infinity, alignment: .leading)

                        case .receipt:
                            if let receipt = message.receipt {
                                DJReceiptInlineRow(
                                    receipt: receipt,
                                    ink: ink,
                                    isExpanded: expandedIDs.contains(receipt.id),
                                    onToggleExpand: {
                                        if expandedIDs.contains(receipt.id) {
                                            expandedIDs.remove(receipt.id)
                                        } else {
                                            expandedIDs.insert(receipt.id)
                                        }
                                    },
                                    onUndo: { onUndoReceipt(receipt.id) },
                                    onViewInQueue: onViewQueue
                                )
                            } else {
                                Text(message.text)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Recent Activity")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
