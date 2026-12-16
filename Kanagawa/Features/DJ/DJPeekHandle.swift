import KanagawaCore
import KanagawaDesign
import SwiftUI

struct DJPeekHandle: View {
    @Environment(DJStore.self) private var djStore
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var scrollProgress: CGFloat = 0
    var onOpenDJPage: () -> Void
    var onDragChanged: (CGFloat) -> Void = { _ in }
    var onDragEnded: (CGFloat, CGFloat) -> Void = { _, _ in }

    @State private var attentionOffset: CGFloat = 0
    @State private var isVerticalDragActive = false

    private let ink: Color = .white

    private var waveStyle: DJWavePill.Style {
        switch djStore.peekHandleState {
        case .idle, .receipt, .needsInput:
            .flat
        case .working:
            .working
        case .speaking:
            .speaking
        }
    }

    private var waveColor: Color {
        switch djStore.peekHandleState {
        case .working:
            Color(red: 1.0, green: 0.72, blue: 0.28)
        case .speaking:
            ink.opacity(0.95)
        case .idle:
            ink.opacity(0.50)
        case .receipt, .needsInput:
            ink.opacity(0.36)
        }
    }

    var body: some View {
        let state = djStore.peekHandleState
        let hiddenWhileAdjusting = playbackStore.isAdjustingPlayerControls
        let clampedProgress = min(max(scrollProgress, 0), 1)
        let pillFadeOut = Double(1.0 - min(max((clampedProgress - 0.72) / 0.28, 0), 1))
        let labelFadeOut = Double(1.0 - min(max(clampedProgress / 0.28, 0), 1))

        VStack(spacing: 4) {
            DJWavePill(
                style: waveStyle,
                color: waveColor,
                audioLevel: djStore.speechAudioLevel,
                isBreathing: state.isIdle
            )
            .opacity(pillFadeOut)

            Group {
                switch state {
                case let .receipt(summary, receiptID):
                    HStack(spacing: 10) {
                        Text(summary)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(ink.opacity(0.76))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Button("Undo") {
                            djStore.undoReceipt(receiptID)
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(ink)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .overlay(Capsule().stroke(ink.opacity(0.28), lineWidth: 0.75))
                        .buttonStyle(.tactile)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial.opacity(0.55), in: .capsule)
                    .overlay(Capsule().stroke(ink.opacity(0.14), lineWidth: 0.75))

                case let .needsInput(prompt):
                    HStack(spacing: 8) {
                        Text(prompt)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(ink.opacity(0.88))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Button("Yes") {
                            djStore.acceptQueueContinuationPrompt()
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(ink)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(ink.opacity(0.18), in: .capsule)
                        .buttonStyle(.tactile)

                        Button("No") {
                            djStore.declineQueueContinuationPrompt()
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(ink.opacity(0.68))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .buttonStyle(.tactile)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial.opacity(0.6), in: .capsule)
                    .overlay(Capsule().stroke(ink.opacity(0.18), lineWidth: 0.75))

                case .idle, .working, .speaking:
                    EmptyView()
                }
            }
            .opacity(labelFadeOut)
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .offset(y: attentionOffset)
        .opacity(hiddenWhileAdjusting ? 0 : 1)
        .allowsHitTesting(!hiddenWhileAdjusting)
        .animation(reduceMotion ? nil : KanagawaSprings.state, value: hiddenWhileAdjusting)
        .onTapGesture {
            onOpenDJPage()
        }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    // Directional lock: ignore horizontal drags to avoid colliding with home bar or artwork swipes.
                    if !isVerticalDragActive {
                        guard abs(value.translation.height) > abs(value.translation.width) * 1.25,
                              value.translation.height < 0 else {
                            return
                        }
                        isVerticalDragActive = true
                    }
                    onDragChanged(value.translation.height)
                }
                .onEnded { value in
                    guard isVerticalDragActive else { return }
                    isVerticalDragActive = false
                    onDragEnded(value.translation.height, value.velocity.height)
                }
        )
        .onChange(of: state) { _, newState in
            if case .needsInput = newState, !reduceMotion {
                withAnimation(KanagawaSprings.momentum) {
                    attentionOffset = -5
                }
                Task {
                    try? await Task.sleep(for: .milliseconds(160))
                    withAnimation(KanagawaSprings.momentum) {
                        attentionOffset = 0
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kanagawa DJ")
        .accessibilityHint("Tap or pull up to steer the DJ")
    }
}

private extension DJPeekHandleState {
    var isIdle: Bool {
        if case .idle = self { return true }
        return false
    }
}
