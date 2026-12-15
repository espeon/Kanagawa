import KanagawaCore
import KanagawaDesign
import SwiftUI

struct DJView: View {
    @Environment(DJStore.self) private var djStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var draftMessage = ""

    private var ink: Color {
        colorScheme == .light ? .black : .white
    }

    private static let quickSteerPrompts: [(label: String, prompt: String)] = [
        ("More chill", "Make the upcoming set more chill and relaxed."),
        ("Higher energy", "Bring up the energy for the next few tracks."),
        ("More like this", "Queue more tracks similar to what is playing right now."),
        ("Something new", "Switch to something fresh from a different vibe.")
    ]

    var body: some View {
        VStack(spacing: 12) {
            headerBar

            if !djStore.direction.isEmpty {
                directionStrip
            }

            quickSteerStrip

            chatFeed

            if let error = djStore.lastErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            composerRow
        }
        .padding(.vertical, 6)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(djStore.isActive ? Color.green : ink.opacity(0.32))
                        .frame(width: 8, height: 8)
                    Text(djStore.isActive ? "Kanagawa DJ Live" : "Kanagawa DJ")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                }

                if !djStore.currentTheme.isEmpty {
                    Text(djStore.currentTheme)
                        .font(.caption)
                        .foregroundStyle(ink.opacity(0.7))
                        .lineLimit(1)
                } else {
                    Text("Autonomous sets + live chat steering")
                        .font(.caption)
                        .foregroundStyle(ink.opacity(0.58))
                        .lineLimit(1)
                }
            }

            Spacer()

            if djStore.isSpeaking {
                Button {
                    djStore.stopSpeaking()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "speaker.wave.2.fill")
                        Text("Mute")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(ink.opacity(0.18), in: .capsule)
                }
                .buttonStyle(.plain)
            }

            if djStore.isActive {
                Button {
                    Task { await djStore.switchVibe() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform.path.ecg")
                        Text("Switch Vibe")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(ink.opacity(0.14), in: .capsule)
                }
                .buttonStyle(.plain)
                .disabled(djStore.isWorking)
            }

            Button {
                if djStore.isActive {
                    djStore.stopSession()
                } else {
                    Task { await djStore.startSession() }
                }
            } label: {
                Group {
                    if djStore.isWorking {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Text(djStore.isActive ? "Stop" : "Start DJ")
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(djStore.isActive ? ink : (colorScheme == .light ? Color.white : Color.black))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    djStore.isActive ? ink.opacity(0.14) : ink,
                    in: .capsule
                )
            }
            .buttonStyle(.plain)
            .disabled(djStore.isWorking)
        }
        .padding(.horizontal, 4)
    }

    private var directionStrip: some View {
        let dir = djStore.direction
        var tags: [String] = []
        if !dir.vibe.isEmpty { tags.append("Vibe: \(dir.vibe)") }
        if !dir.energy.isEmpty { tags.append("Energy: \(dir.energy)") }
        if !dir.avoidArtists.isEmpty { tags.append("Avoid: \(dir.avoidArtists.joined(separator: ", "))") }
        if !dir.notes.isEmpty { tags.append(dir.notes) }

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { tag in
                    Text(tag)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(ink.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(ink.opacity(0.14), in: .capsule)
                }

                Button("Clear") {
                    djStore.clearDirection()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(ink.opacity(0.72))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(ink.opacity(0.08), in: .capsule)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)
        }
    }

    private var quickSteerStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.quickSteerPrompts, id: \.label) { item in
                    Button(item.label) {
                        Task { await djStore.sendMessage(item.prompt) }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ink.opacity(0.88))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(ink.opacity(0.10), in: .capsule)
                    .buttonStyle(.plain)
                    .disabled(djStore.isChatBusy)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private var chatFeed: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if djStore.messages.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Tap Start DJ to spin a curated set, or ask for a mood, artist, or queue change below.")
                                .font(.callout)
                                .foregroundStyle(ink.opacity(0.72))
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ink.opacity(0.08), in: .rect(cornerRadius: 12))
                    } else {
                        ForEach(djStore.messages) { message in
                            messageRow(message)
                                .id(message.id)
                        }
                    }

                    if djStore.isChatBusy {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("DJ is mixing…")
                                .font(.caption)
                                .foregroundStyle(ink.opacity(0.7))
                        }
                        .padding(.horizontal, 8)
                    }
                }
                .padding(.horizontal, 4)
            }
            .onChange(of: djStore.messages.count) { _, _ in
                if let lastID = djStore.messages.last?.id {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func messageRow(_ message: DJChatMessage) -> some View {
        let isUser = message.role == .user
        return VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
            Text(message.text)
                .font(.callout)
                .foregroundStyle(ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    ink.opacity(isUser ? 0.20 : 0.10),
                    in: .rect(cornerRadius: 12)
                )
                .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)

            if !message.actionSummaries.isEmpty {
                FlowActionPills(summaries: message.actionSummaries, ink: ink)
            }
        }
    }

    private var composerRow: some View {
        HStack(spacing: 8) {
            TextField("Ask DJ to steer the queue…", text: $draftMessage)
                .textFieldStyle(.plain)
                .font(.callout)
                .foregroundStyle(ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(ink.opacity(0.11), in: .capsule)
                .onSubmit {
                    submitDraft()
                }

            Button {
                submitDraft()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || djStore.isChatBusy ? ink.opacity(0.32) : ink)
            }
            .buttonStyle(.plain)
            .disabled(draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || djStore.isChatBusy)
        }
        .padding(.horizontal, 4)
    }

    private func submitDraft() {
        let text = draftMessage
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !djStore.isChatBusy else { return }
        draftMessage = ""
        Task { await djStore.sendMessage(text) }
    }
}

private struct FlowActionPills: View {
    let summaries: [String]
    let ink: Color

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(summaries.enumerated()), id: \.offset) { _, summary in
                    Text(summary)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(ink.opacity(0.8))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(ink.opacity(0.12), in: .capsule)
                }
            }
        }
    }
}
