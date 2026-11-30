import KanagawaCore
import SwiftUI

struct EQSheetView: View {
    @Environment(PlaybackStore.self) private var playbackStore

    var body: some View {
        Form {
            Section {
                Toggle("Enable Equalizer", isOn: enabledBinding)

                Picker("Preset", selection: presetBinding) {
                    ForEach(EQPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
            }

            Section("Bands (dB)") {
                ForEach(EQConfiguration.frequencies.indices, id: \.self) { index in
                    let label = EQConfiguration.frequencies[index]
                    let gain = playbackStore.eqConfiguration.bands[index]

                    HStack(spacing: 12) {
                        Text("\(label) Hz")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .leading)

                        Slider(value: bandBinding(at: index), in: -12...12, step: 0.5)

                        Text(formatGain(gain))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .trailing)
                    }
                }
            }

            Section {
                Button("Reset to Flat", role: .destructive) {
                    playbackStore.resetEQ()
                }
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Equalizer")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { playbackStore.eqConfiguration.isEnabled },
            set: { playbackStore.setEQEnabled($0) }
        )
    }

    private var presetBinding: Binding<EQPreset> {
        Binding(
            get: { playbackStore.eqConfiguration.preset },
            set: { playbackStore.selectEQPreset($0) }
        )
    }

    private func bandBinding(at index: Int) -> Binding<Double> {
        Binding(
            get: { Double(playbackStore.eqConfiguration.bands[index]) },
            set: { playbackStore.setEQBand(index: index, gainDb: Float($0)) }
        )
    }

    private func formatGain(_ db: Float) -> String {
        if abs(db) < 0.05 {
            return "0.0 dB"
        }
        return String(format: "%+.1f dB", db)
    }
}
