import AVFAudio
import AVKit
import KanagawaDesign
import MediaPlayer
import SwiftUI

#if os(iOS)
import UIKit

@Observable
@MainActor
private final class SystemVolumeController {
    var volume: Double
    var isDragging = false

    private var observation: NSKeyValueObservation?
    weak var bridgeSlider: UISlider?

    init() {
        let session = AVAudioSession.sharedInstance()
        self.volume = Double(session.outputVolume)
        self.observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            let nextVolume = change.newValue
            Task { @MainActor [weak self] in
                guard let self, !self.isDragging else { return }
                let resolved = nextVolume ?? AVAudioSession.sharedInstance().outputVolume
                self.volume = Double(resolved)
            }
        }
    }

    func setSystemVolume(_ newValue: Double) {
        let clamped = min(max(newValue, 0), 1)
        volume = clamped
        guard let bridgeSlider else { return }
        bridgeSlider.setValue(Float(clamped), animated: false)
        bridgeSlider.sendActions(for: .valueChanged)
    }
}

/// Grabber-less capsule media volume slider aligned vertically with flanking speaker icons.
public struct SystemVolumeSlider: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private let onDragStateChange: ((Bool) -> Void)?

    @State private var controller = SystemVolumeController()
    @State private var dragStartVolume: Double?
    @State private var rubberOvershootOffset: CGFloat = 0
    @State private var atLowerBoundary = false
    @State private var atUpperBoundary = false
    @State private var boundaryHitCount = 0
    @State private var speakerNudgeCount = 0

    public init(onDragStateChange: ((Bool) -> Void)? = nil) {
        self.onDragStateChange = onDragStateChange
    }

    private var ink: Color {
        colorScheme == .light ? .black : .white
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                controller.setSystemVolume(controller.volume - 0.08)
                speakerNudgeCount += 1
            } label: {
                Image(systemName: "speaker.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ink.opacity(0.62))
                    .frame(height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactile)
            .accessibilityLabel("Decrease Volume")

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let trackHeight: CGFloat = controller.isDragging ? 11 : 6
                let fillWidth = max(0, width * controller.volume)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ink.opacity(0.24))
                        .frame(height: trackHeight)

                    Capsule()
                        .fill(ink.opacity(controller.isDragging ? 0.96 : 0.80))
                        .frame(width: max(trackHeight, fillWidth), height: trackHeight)
                }
                .frame(width: width, height: 24)
                .offset(x: rubberOvershootOffset)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            handleDragChanged(value, width: width)
                        }
                        .onEnded { value in
                            handleDragEnded(value, width: width)
                        }
                )
                .animation(reduceMotion ? nil : KanagawaSprings.state, value: controller.isDragging)
            }
            .frame(height: 24)
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.75), trigger: boundaryHitCount)
            .sensoryFeedback(.selection, trigger: speakerNudgeCount)

            Button {
                controller.setSystemVolume(controller.volume + 0.08)
                speakerNudgeCount += 1
            } label: {
                Image(systemName: "speaker.wave.3.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ink.opacity(0.62))
                    .frame(height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactile)
            .accessibilityLabel("Increase Volume")
        }
        .background {
            VolumeBridgeRepresentable(controller: controller)
                .frame(width: 1, height: 1)
                .opacity(0.001)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((controller.volume * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                controller.setSystemVolume(controller.volume + 0.08)
            case .decrement:
                controller.setSystemVolume(controller.volume - 0.08)
            @unknown default:
                break
            }
        }
    }

    private func handleDragChanged(_ value: DragGesture.Value, width: CGFloat) {
        if dragStartVolume == nil {
            dragStartVolume = controller.volume
            controller.isDragging = true
            onDragStateChange?(true)
            atLowerBoundary = controller.volume <= 0
            atUpperBoundary = controller.volume >= 1
        }

        let start = dragStartVolume ?? controller.volume
        let rawVolume = start + Double(value.translation.width / width)
        let clamped = min(max(rawVolume, 0), 1)
        controller.setSystemVolume(clamped)

        if rawVolume < 0 {
            let overshootPx = CGFloat(rawVolume) * width
            rubberOvershootOffset = RubberBand.offset(overshoot: overshootPx, dimension: width) * 0.14
            if !atLowerBoundary {
                atLowerBoundary = true
                boundaryHitCount += 1
            }
            atUpperBoundary = false
        } else if rawVolume > 1 {
            let overshootPx = CGFloat(rawVolume - 1) * width
            rubberOvershootOffset = RubberBand.offset(overshoot: overshootPx, dimension: width) * 0.14
            if !atUpperBoundary {
                atUpperBoundary = true
                boundaryHitCount += 1
            }
            atLowerBoundary = false
        } else {
            rubberOvershootOffset = 0
            atLowerBoundary = false
            atUpperBoundary = false
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value, width: CGFloat) {
        let start = dragStartVolume ?? controller.volume
        let rawVolume = start + Double(value.translation.width / width)
        controller.setSystemVolume(rawVolume)

        dragStartVolume = nil
        controller.isDragging = false
        onDragStateChange?(false)

        if reduceMotion {
            rubberOvershootOffset = 0
        } else {
            withAnimation(KanagawaSprings.momentum) {
                rubberOvershootOffset = 0
            }
        }
    }
}

private struct VolumeBridgeRepresentable: UIViewRepresentable {
    let controller: SystemVolumeController

    func makeUIView(context: Context) -> MPVolumeView {
        let volumeView = MPVolumeView(frame: .zero)
        for subview in volumeView.subviews {
            if let slider = subview as? UISlider {
                controller.bridgeSlider = slider
            }
        }
        return volumeView
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        if controller.bridgeSlider == nil {
            for subview in uiView.subviews {
                if let slider = subview as? UISlider {
                    controller.bridgeSlider = slider
                }
            }
        }
    }
}

/// System AirPlay / Bluetooth audio output picker with route-specific icon and full route label.
public struct AirPlayRouteButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var route = Self.currentRoute()

    private let showsRouteName: Bool

    public init(showsRouteName: Bool = true) {
        self.showsRouteName = showsRouteName
    }

    private var ink: Color {
        colorScheme == .light ? .black : .white
    }

    public var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Image(systemName: route.symbolName)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(ink.opacity(0.84))

                RoutePickerRepresentable()
                    .frame(width: 38, height: 38)
                    .opacity(0.02)
            }
            .frame(width: 38, height: 38)

            if showsRouteName, let name = route.name, !name.isEmpty {
                Text(name)
                    .font(.caption2)
                    .foregroundStyle(ink.opacity(0.74))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            route = Self.currentRoute()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(route.name.map { "Audio output: \($0)" } ?? "Audio output")
    }

    private struct RouteInfo {
        let name: String?
        let symbolName: String
    }

    private static func currentRoute() -> RouteInfo {
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first
        let name = output?.portName
        let lower = name?.lowercased() ?? ""

        let symbolName: String
        if lower.contains("airpods max") {
            symbolName = "airpodsmax"
        } else if lower.contains("airpods pro") {
            symbolName = "airpodspro"
        } else if lower.contains("airpods") {
            symbolName = "airpods.gen3"
        } else if lower.contains("homepod") {
            symbolName = "homepod.fill"
        } else if let output {
            switch output.portType {
            case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .usbAudio:
                symbolName = "headphones"
            case .carAudio:
                symbolName = "car.fill"
            default:
                symbolName = "airplayaudio"
            }
        } else {
            symbolName = "airplayaudio"
        }

        return RouteInfo(name: name, symbolName: symbolName)
    }
}

private struct RoutePickerRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: .zero)
        picker.tintColor = .clear
        picker.activeTintColor = .clear
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif
