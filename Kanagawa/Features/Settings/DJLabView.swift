import KanagawaCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct DJLabView: View {
    @Environment(DJStore.self) private var djStore

    private enum EnergyOverride: String, CaseIterable, Identifiable {
        case none = ""
        case chill = "chill"
        case moderate = "moderate"
        case high = "high"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .none: "Default"
            case .chill: "Chill"
            case .moderate: "Moderate"
            case .high: "High"
            }
        }
    }

    @State private var tuning = DJCurationConfig()
    @State private var didLoadConfig = false
    @State private var savedBanner = false

    @State private var vibeOverride = ""
    @State private var energyOverride: EnergyOverride = .none
    @State private var avoidArtistsText = ""
    @State private var refreshFeeds = false
    @State private var simulateContinuation = false
    @State private var ignoreCooldowns = false

    @State private var isRunning = false
    @State private var errorMessage: String?
    @State private var preview: DJPickingPreview?
    @State private var copiedTrace = false

    @State private var showTraceLogs = true
    @State private var showTasteProfile = false
    @State private var showCandidatePool = false
    @State private var showLiveLogs = false
    @State private var liveDJLogs: [AppLogEntry] = []

    var body: some View {
        Form {
            curationDialsSection
            dryRunControlsSection

            if let preview {
                resultSummarySection(preview)
                pickedTracksSection(preview)
                sourceBreakdownSection(preview)
                traceLogsSection(preview)
                inputsAndPoolSection(preview)
            }

            liveLogsSection
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("DJ Picker Lab")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            if !didLoadConfig {
                tuning = djStore.curationConfig
                didLoadConfig = true
            }
            refreshLiveLogs()
        }
    }

    private var curationDialsSection: some View {
        Section {
            Picker("Feed Source", selection: $tuning.feedSourceMode) {
                ForEach(DJFeedSourceMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            dialStepper("Personalized Tracks", value: $tuning.personalizedTracksTarget, range: 0...30, step: 2)
            dialStepper("Try-New Max Tracks", value: $tuning.tryNewMaxTracks, range: 0...12, step: 1)
            dialStepper("Radio Seeds", value: $tuning.radioSeedCount, range: 0...3, step: 1)
            dialStepper("Radio Tracks / Seed", value: $tuning.radioTracksPerSeed, range: 4...24, step: 2)
                .disabled(tuning.radioSeedCount == 0)
            dialStepper("Max / Artist", value: $tuning.maxPerArtist, range: 1...5, step: 1)
            dialStepper("Max / Album", value: $tuning.maxPerAlbum, range: 1...3, step: 1)
            dialStepper("Candidate Limit", value: $tuning.candidateLimit, range: 20...80, step: 4)

            Toggle("Allow neutral commute fallback", isOn: $tuning.includeLooseCommuteTracks)

            HStack {
                Button("Save as Live Defaults") {
                    djStore.curationConfig = tuning
                    savedBanner = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        savedBanner = false
                    }
                }
                .disabled(tuning == djStore.curationConfig)

                Spacer()

                Button("Reset Defaults") {
                    tuning = DJCurationConfig()
                }
                .disabled(tuning == DJCurationConfig())
            }

            if savedBanner {
                Text("Saved to live DJ curation settings.")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        } header: {
            Text("Curation Dials")
        } footer: {
            Text("Adjustments apply to dry-runs immediately. Save as Live Defaults to persist them for regular DJ sessions.")
        }
    }

    private var dryRunControlsSection: some View {
        Section("Dry-Run Context") {
            TextField("Optional vibe override (blank = default)", text: $vibeOverride)
            Picker("Energy Override", selection: $energyOverride) {
                ForEach(EnergyOverride.allCases) { level in
                    Text(level.label).tag(level)
                }
            }
            TextField("Avoid artists (comma-separated)", text: $avoidArtistsText)

            Toggle("Refresh Home & Commute feeds", isOn: $refreshFeeds)
            Toggle("Simulate continuation", isOn: $simulateContinuation)
            Toggle("Ignore cooldowns", isOn: $ignoreCooldowns)

            Button {
                Task { await runPreview() }
            } label: {
                HStack {
                    if isRunning {
                        ProgressView()
                            .controlSize(.small)
                        Text("Picking set…")
                    } else {
                        Label("Run Dry-Run Pick", systemImage: "play.circle")
                    }
                }
            }
            .disabled(isRunning)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Text("Runs seed strategy, candidate gathering, and set planning without changing the queue, playback, or live cooldowns.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func resultSummarySection(_ preview: DJPickingPreview) -> some View {
        Section("Result") {
            LabeledContent("Theme", value: preview.plan.theme)
            LabeledContent("Strategy", value: preview.strategyLabel)
            LabeledContent("Seed Key", value: preview.strategyKey)
            LabeledContent(
                "Timing",
                value: String(
                    format: "%.1fs total (strat %.1fs · plan %.1fs)",
                    preview.elapsedSeconds,
                    preview.strategyElapsedSeconds,
                    preview.planElapsedSeconds
                )
            )
            LabeledContent("Sent to LLM", value: "\(preview.candidatesSentCount) / \(preview.candidates.count)")

            if !preview.plan.introScript.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Intro Script")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(preview.plan.introScript)
                        .font(.callout)
                }
            }
        }
    }

    private func pickedTracksSection(_ preview: DJPickingPreview) -> some View {
        Section("Picked Tracks (\(preview.pickedTracks.count))") {
            ForEach(Array(preview.pickedTracks.enumerated()), id: \.element.id) { index, item in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 18, alignment: .trailing)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.track.title)
                            .font(.body)
                        HStack(spacing: 6) {
                            Text(item.track.artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let duration = DJAgent.formatTrackDuration(item.track.duration) {
                                Text(duration)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        Text(item.source)
                            .font(.caption2)
                            .foregroundStyle(sourceColor(for: item.source))
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func sourceBreakdownSection(_ preview: DJPickingPreview) -> some View {
        Section("Candidate Source Breakdown (\(preview.candidates.count))") {
            ForEach(preview.sourceBreakdown) { entry in
                LabeledContent {
                    Text("\(entry.count)")
                        .monospacedDigit()
                        .foregroundStyle(sourceColor(for: entry.prefix))
                } label: {
                    Text(entry.prefix)
                }
            }
        }
    }

    private func traceLogsSection(_ preview: DJPickingPreview) -> some View {
        Section {
            DisclosureGroup("Picker Trace (\(preview.trace.count) lines)", isExpanded: $showTraceLogs) {
                VStack(alignment: .leading, spacing: 6) {
                    Button(copiedTrace ? "Copied" : "Copy Trace") {
                        copyToPasteboard(preview.trace.joined(separator: "\n"))
                        copiedTrace = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copiedTrace = false
                        }
                    }
                    .font(.caption)

                    ForEach(Array(preview.trace.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption2.monospaced())
                            .foregroundStyle(traceColor(for: line))
                            .textSelection(.enabled)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Trace Logs")
        }
    }

    private func inputsAndPoolSection(_ preview: DJPickingPreview) -> some View {
        Section("Inputs & Pool") {
            DisclosureGroup("Taste Profile Sent", isExpanded: $showTasteProfile) {
                if let summary = preview.tasteProfile.promptSummary() {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    Text("Empty (no play history, saved artists, or liked tracks yet).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            DisclosureGroup("Full Candidate Pool (\(preview.candidates.count))", isExpanded: $showCandidatePool) {
                let pickedIDs = Set(preview.pickedTracks.map(\.id))
                ForEach(Array(preview.candidates.enumerated()), id: \.element.id) { index, track in
                    let source = preview.sources[track.id] ?? "pool"
                    let sentToLLM = index < preview.candidatesSentCount
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: pickedIDs.contains(track.id) ? "checkmark.circle.fill" : "circle")
                            .font(.caption2)
                            .foregroundStyle(pickedIDs.contains(track.id) ? .green : .secondary.opacity(sentToLLM ? 1.0 : 0.45))

                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(track.title) — \(track.artist)")
                                .font(.caption)
                                .foregroundStyle(sentToLLM ? .primary : .secondary)
                            HStack(spacing: 6) {
                                Text(source)
                                    .font(.caption2)
                                    .foregroundStyle(sourceColor(for: source))
                                if !sentToLLM {
                                    Text("truncated")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var liveLogsSection: some View {
        Section("Live DJ Logs") {
            DisclosureGroup("Recent DJ Entries (\(liveDJLogs.count))", isExpanded: $showLiveLogs) {
                VStack(alignment: .leading, spacing: 6) {
                    Button("Refresh Logs") {
                        refreshLiveLogs()
                    }
                    .font(.caption)

                    if liveDJLogs.isEmpty {
                        Text("No DJ log entries yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(liveDJLogs) { entry in
                            Text(entry.formattedLine)
                                .font(.caption2.monospaced())
                                .foregroundStyle(entry.level == .warning || entry.level == .error ? .orange : .secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func dialStepper(_ label: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int) -> some View {
        Stepper(value: value, in: range, step: step) {
            LabeledContent(label) {
                Text("\(value.wrappedValue)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func runPreview() async {
        isRunning = true
        errorMessage = nil
        defer {
            isRunning = false
            refreshLiveLogs()
        }

        let trimmedVibe = vibeOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let avoidList = avoidArtistsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let hasOverride = !trimmedVibe.isEmpty || energyOverride != .none || !avoidList.isEmpty
        let directionOverride: DJDirection? = hasOverride
            ? DJDirection(vibe: trimmedVibe, energy: energyOverride.rawValue, avoidArtists: avoidList)
            : nil

        do {
            preview = try await djStore.previewNextPick(
                forceRefreshFeeds: refreshFeeds,
                isContinuation: simulateContinuation,
                ignoreCooldowns: ignoreCooldowns,
                directionOverride: directionOverride,
                configOverride: tuning
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshLiveLogs() {
        liveDJLogs = AppLogStore.shared.entries()
            .filter { $0.category == "DJ" }
            .suffix(40)
            .reversed()
    }

    private func sourceColor(for source: String) -> Color {
        if source.hasPrefix("try-new") { return .orange }
        if source.hasPrefix("personalized") || source.hasPrefix("for-you") || source.hasPrefix("liked") { return .green }
        if source.hasPrefix("mix") { return .blue }
        if source.hasPrefix("radio") { return .purple }
        return .secondary
    }

    private func traceColor(for line: String) -> Color {
        if line.contains("error") || line.contains("failed") { return .red }
        if line.hasPrefix("[strategy]") { return .blue }
        if line.hasPrefix("[radio]") { return .purple }
        if line.hasPrefix("[plan]") { return .green }
        if line.hasPrefix("[filter]") { return .orange }
        return .secondary
    }

    private func copyToPasteboard(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
