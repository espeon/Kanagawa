import AudioToolbox
@preconcurrency import AVFAudio
import Foundation

public enum DeckID: Hashable, Sendable {
    case a
    case b

    var toggled: DeckID {
        self == .a ? .b : .a
    }
}

final class AudioEngineController {
    private let audioQueue = DispatchQueue(label: "com.kanagawa.audioEngineQueue", qos: .userInitiated)
    private let engine = AVAudioEngine()
    private let deckA = AVAudioPlayerNode()
    private let deckB = AVAudioPlayerNode()
    private let deckMixer = AVAudioMixerNode()
    private let eqNode = AVAudioUnitEQ(numberOfBands: 10)
    private let limiterNode: AVAudioUnitEffect

    let format: AVAudioFormat
    private(set) var activeDeck: DeckID = .a

    private static let eqFrequencies: [Float] = [
        32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000
    ]

    init() {
        self.format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 2,
            interleaved: false
        )!

        let limiterDesc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_DynamicsProcessor,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        self.limiterNode = AVAudioUnitEffect(audioComponentDescription: limiterDesc)

        configureNodes()
        connectGraph()
    }

    var standbyDeck: DeckID {
        activeDeck.toggled
    }

    func switchActiveDeck() {
        activeDeck = activeDeck.toggled
    }

    func playerNode(for deck: DeckID) -> AVAudioPlayerNode {
        deck == .a ? deckA : deckB
    }

    func startIfNeeded() throws {
        var thrownError: Error?
        audioQueue.sync {
            if !engine.isRunning {
                engine.prepare()
                do {
                    try engine.start()
                } catch {
                    thrownError = error
                    return
                }
            }
            let activeNode = playerNode(for: activeDeck)
            if !activeNode.isPlaying {
                activeNode.play()
            }
        }
        if let thrownError { throw thrownError }
    }

    func pause() {
        audioQueue.async {
            self.deckA.pause()
            self.deckB.pause()
            if self.engine.isRunning {
                self.engine.pause()
            }
        }
    }

    func resume() throws {
        try startIfNeeded()
    }

    func stop(deck: DeckID? = nil) {
        audioQueue.async {
            if let deck {
                self.playerNode(for: deck).stop()
            } else {
                self.deckA.stop()
                self.deckB.stop()
                self.engine.stop()
            }
        }
    }

    func applyLoudnessNormalization(loudnessDb: Double?, enabled: Bool, on deck: DeckID) {
        audioQueue.async {
            let node = self.playerNode(for: deck)
            guard enabled, let loudnessDb else {
                node.volume = 1.0
                return
            }
            let clampedDb = min(max(-loudnessDb, -12.0), 6.0)
            node.volume = Float(pow(10.0, clampedDb / 20.0))
        }
    }

    func setOutputVolume(_ volume: Float) {
        audioQueue.async {
            self.engine.mainMixerNode.outputVolume = min(max(volume, 0), 1)
        }
    }

    func setEQEnabled(_ enabled: Bool) {
        audioQueue.async {
            self.eqNode.bypass = !enabled
        }
    }

    func setEQBand(index: Int, gainDb: Float) {
        audioQueue.async {
            guard self.eqNode.bands.indices.contains(index) else { return }
            self.eqNode.bands[index].gain = min(max(gainDb, -12.0), 12.0)
        }
    }

    func scheduleBuffer(
        _ buffer: AVAudioPCMBuffer,
        on deck: DeckID,
        at time: AVAudioTime? = nil,
        completion: (@Sendable () -> Void)? = nil
    ) {
        audioQueue.async {
            let node = self.playerNode(for: deck)
            node.scheduleBuffer(
                buffer,
                at: time,
                options: [],
                completionCallbackType: .dataPlayedBack
            ) { _ in
                completion?()
            }
        }
    }

    func currentDeckPlayedSeconds(on deck: DeckID) -> Double? {
        var result: Double?
        audioQueue.sync {
            let node = self.playerNode(for: deck)
            guard let nodeTime = node.lastRenderTime,
                  nodeTime.isSampleTimeValid,
                  let playerTime = node.playerTime(forNodeTime: nodeTime) else {
                result = nil
                return
            }
            result = Double(playerTime.sampleTime) / playerTime.sampleRate
        }
        return result
    }

    private func configureNodes() {
        eqNode.bypass = true
        for (index, freq) in Self.eqFrequencies.enumerated() {
            let band = eqNode.bands[index]
            band.filterType = .parametric
            band.frequency = freq
            band.bandwidth = 1.0
            band.gain = 0.0
            band.bypass = false
        }

        AudioUnitSetParameter(limiterNode.audioUnit, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, -1.0, 0)
        AudioUnitSetParameter(limiterNode.audioUnit, kDynamicsProcessorParam_HeadRoom, kAudioUnitScope_Global, 0, 0.5, 0)
        AudioUnitSetParameter(limiterNode.audioUnit, kDynamicsProcessorParam_AttackTime, kAudioUnitScope_Global, 0, 0.001, 0)
        AudioUnitSetParameter(limiterNode.audioUnit, kDynamicsProcessorParam_ReleaseTime, kAudioUnitScope_Global, 0, 0.05, 0)
    }

    private func connectGraph() {
        engine.attach(deckA)
        engine.attach(deckB)
        engine.attach(deckMixer)
        engine.attach(eqNode)
        engine.attach(limiterNode)

        engine.connect(deckA, to: deckMixer, format: format)
        engine.connect(deckB, to: deckMixer, format: format)
        engine.connect(deckMixer, to: eqNode, format: format)
        engine.connect(eqNode, to: limiterNode, format: format)
        engine.connect(limiterNode, to: engine.mainMixerNode, format: format)
    }
}
