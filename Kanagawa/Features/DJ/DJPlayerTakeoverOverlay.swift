import KanagawaCore
import KanagawaDesign
import SwiftUI

struct DJPlayerTakeoverOverlay: View {
    @Environment(DJStore.self) private var djStore
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let takeover: DJPlayerTakeover
    var stageCoordinateSpaceName: String? = nil
    var coverCoordinateSpaceName: String? = nil
    var onMarkGeometryChange: ((DJBackdropShockwave?) -> Void)? = nil
    var onCoverMarkGeometryChange: ((CGRect) -> Void)? = nil
    var onOpenReplyPage: (_ activateMic: Bool) -> Void
    var onQuickSteer: (String) -> Void

    @State private var isPulsingFirstRun = false
    @State private var isEntered = false
    @State private var trackAccentColor: Color = .white

    private let ink: Color = .white

    private var markMode: KanagawaDJMarkMode {
        if djStore.isSpeaking {
            return .speaking
        }
        if djStore.isWorking || djStore.isChatBusy || djStore.isPrefetchingNextSet {
            return .thinking
        }
        return .silent
    }

    var body: some View {
        GeometryReader { proxy in
            let markSize = min(max(proxy.size.width * 0.23, 58), 86)

            ZStack(alignment: .bottomLeading) {
                // Progressive lower-thirds scrim keeps upper cover vivid & refracting while anchoring lower text.
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.06), location: 0.0),
                        .init(color: Color.black.opacity(0.18), location: 0.36),
                        .init(color: Color.black.opacity(0.56), location: 0.64),
                        .init(color: Color.black.opacity(0.84), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    djStore.dismissTakeover(byUser: true)
                }

                // Hero phase ring: larger & optically centered in the open artwork field.
                KanagawaDJMark(
                    mode: markMode,
                    audioLevel: djStore.speechAudioLevel,
                    color: trackAccentColor,
                    size: markSize,
                    isActive: true
                )
                .scaleEffect(isEntered ? 1.0 : 0.86)
                .opacity(isEntered ? 1.0 : 0.0)
                .allowsHitTesting(false)
                .onGeometryChange(for: CGRect.self) { markProxy in
                    guard let space = coverCoordinateSpaceName else { return .zero }
                    return markProxy.frame(in: .named(space))
                } action: { frame in
                    onCoverMarkGeometryChange?(frame)
                }
                .onGeometryChange(for: CGRect.self) { markProxy in
                    guard let space = stageCoordinateSpaceName else { return .zero }
                    return markProxy.frame(in: .named(space))
                } action: { frame in
                    guard stageCoordinateSpaceName != nil, frame.width > 0 else { return }
                    let intensity = djStore.isSpeaking
                        ? min(1.0, 0.32 + djStore.speechAudioLevel * 0.68)
                        : 0.24
                    onMarkGeometryChange?(
                        DJBackdropShockwave(
                            stageCenter: CGPoint(x: frame.midX, y: frame.midY),
                            ringRadius: frame.width * 0.5,
                            intensity: intensity
                        )
                    )
                }
                .position(
                    x: proxy.size.width * 0.5,
                    y: proxy.size.height * 0.38
                )

                // Lower-thirds editorial copy & compact steering strip.
                VStack(alignment: .leading, spacing: 10) {
                    Text(takeover.line)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(ink.opacity(0.96))
                        .multilineTextAlignment(.leading)
                        .lineSpacing(2.5)
                        .lineLimit(3)
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
                        .fixedSize(horizontal: false, vertical: true)
                        .allowsHitTesting(false)

                    HStack(spacing: 12) {
                        Button {
                            djStore.dismissTakeover(byUser: false)
                            onOpenReplyPage(false)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up")
                                    .font(.caption2.weight(.semibold))
                                Text("Reply")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ink.opacity(0.94))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(ink.opacity(0.14), in: .capsule)
                            .overlay(Capsule().stroke(ink.opacity(isPulsingFirstRun ? 0.52 : 0.20), lineWidth: 0.75))
                            .scaleEffect(isPulsingFirstRun ? 1.05 : 1.0)
                        }
                        .buttonStyle(.tactile)

                        Button {
                            djStore.dismissTakeover(byUser: false)
                            onOpenReplyPage(true)
                        } label: {
                            Image(systemName: "mic.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ink.opacity(0.86))
                                .frame(width: 28, height: 28)
                                .overlay(Circle().stroke(ink.opacity(0.20), lineWidth: 0.75))
                        }
                        .buttonStyle(.tactile)
                        .accessibilityLabel("Speak to DJ")

                        Button("More like this") {
                            djStore.dismissTakeover(byUser: false)
                            onQuickSteer("Queue more tracks similar to what is playing right now.")
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ink.opacity(0.76))
                        .buttonStyle(.tactile)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .offset(y: isEntered ? 0 : 12)
                .opacity(isEntered ? 1.0 : 0.0)
            }
        }
        .onAppear {
            if reduceMotion {
                isEntered = true
            } else {
                withAnimation(KanagawaSprings.state) {
                    isEntered = true
                }
            }
            guard takeover.isFirstRun, !reduceMotion else { return }
            withAnimation(KanagawaSprings.momentum.repeatCount(2, autoreverses: true)) {
                isPulsingFirstRun = true
            }
        }
        .task(id: playbackStore.currentTrack?.artworkURL) {
            guard let url = playbackStore.currentTrack?.artworkURL,
                  let extracted = await ArtworkColorExtractor.shared.prominentColor(for: url) else {
                trackAccentColor = .white
                return
            }
            trackAccentColor = extracted.color
        }
        .onDisappear {
            onMarkGeometryChange?(nil)
        }
    }
}
