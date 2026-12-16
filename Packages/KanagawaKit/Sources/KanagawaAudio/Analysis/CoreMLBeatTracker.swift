import Accelerate
@preconcurrency import CoreML
import Foundation
import KanagawaCore

public struct CoreMLBeatGridResult: Equatable, Sendable {
    public let bpm: Double
    public let confidence: Double
    public let beatOffsetSeconds: Double
    public let downbeatOffsetSeconds: Double
    public let beatsPerBar: Int
    public let tempoDriftBPM: Double?

    public init(
        bpm: Double,
        confidence: Double,
        beatOffsetSeconds: Double,
        downbeatOffsetSeconds: Double,
        beatsPerBar: Int = 4,
        tempoDriftBPM: Double? = nil
    ) {
        self.bpm = bpm
        self.confidence = confidence
        self.beatOffsetSeconds = beatOffsetSeconds
        self.downbeatOffsetSeconds = downbeatOffsetSeconds
        self.beatsPerBar = max(2, beatsPerBar)
        self.tempoDriftBPM = tempoDriftBPM
    }
}

/// CoreML (`BeatThis_small0`) beat & downbeat tracker with an Accelerate `vDSP` mel frontend and `vDSP` fallback.
public actor CoreMLBeatTracker {
    public static let shared = CoreMLBeatTracker()

    public static let pinnedCommit = "8d5f9ed80ddcdb8bbaea63d3dea26f137d366d01"
    public static let modelBaseURL =
        "https://raw.githubusercontent.com/tillt/BeatIt/\(pinnedCommit)/models/BeatThis_small0.mlpackage"

    private static let modelSampleRate = 22_050.0
    private static let nFFT = 1024
    private static let hopSize = 441
    private static let melBins = 128
    private static let timeSteps = 1500
    private static let fps = 50.0
    private static let fMin = 30.0
    private static let fMax = 11_000.0
    private static let minimumAcceptedConfidence = 0.45

    private static let periodicHannWindow: [Float] = {
        (0..<nFFT).map { i in
            Float(0.5 * (1.0 - cos(2.0 * Double.pi * Double(i) / Double(nFFT))))
        }
    }()

    private static let melFilterbank: [Float] = {
        let fftBins = nFFT / 2
        var filters = [Float](repeating: 0, count: melBins * fftBins)
        let melMin = 1127.01048 * log1p(fMin / 700.0)
        let melMax = 1127.01048 * log1p(fMax / 700.0)

        var binPoints = [Double](repeating: 0, count: melBins + 2)
        for i in 0..<(melBins + 2) {
            let mel = melMin + Double(i) / Double(melBins + 1) * (melMax - melMin)
            let hz = 700.0 * (exp(mel / 1127.01048) - 1.0)
            binPoints[i] = hz * Double(nFFT) / modelSampleRate
        }

        for m in 0..<melBins {
            let left = binPoints[m]
            let center = binPoints[m + 1]
            let right = binPoints[m + 2]
            for k in 0..<fftBins {
                let bin = Double(k)
                var w = 0.0
                if bin >= left && bin <= center {
                    w = (center <= left) ? 0.0 : (bin - left) / (center - left)
                } else if bin >= center && bin <= right {
                    w = (right <= center) ? 0.0 : (right - bin) / (right - center)
                }
                filters[m * fftBins + k] = Float(w)
            }
        }
        return filters
    }()

    private var cachedModel: MLModel?
    private var downloadTask: Task<Bool, Never>?
    private var lastFailedDownloadAt: Date?

    public init() {}

    public static var appSupportModelsDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Kanagawa", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    public func isModelInstalledLocally() -> Bool {
        resolveExistingModelURL() != nil
    }

    /// Runs `BeatThis_small0` on up to two 30s windows of `monoSamples`, returning the highest-confidence grid.
    public func analyzeHead(
        monoSamples: [Float],
        sampleRate: Double,
        mixInSeconds: TimeInterval = 0
    ) async -> CoreMLBeatGridResult? {
        guard sampleRate > 0, !monoSamples.isEmpty else { return nil }
        let totalDuration = Double(monoSamples.count) / sampleRate
        guard totalDuration >= 16.0 else { return nil }

        guard let model = await loadModelIfAvailable() else {
            return nil
        }

        let primaryStart = min(max(0.0, mixInSeconds > 2.0 ? mixInSeconds - 2.0 : 0.0), max(0.0, totalDuration - 30.0))
        var windowStarts = [primaryStart]
        if totalDuration >= 40.0 {
            let secondaryStart = max(0.0, totalDuration - 30.0)
            if abs(secondaryStart - primaryStart) >= 6.0 {
                windowStarts.append(secondaryStart)
            }
        }

        var candidates: [CoreMLBeatGridResult] = []
        for start in windowStarts {
            guard !Task.isCancelled else { return nil }
            let mel = Self.extractLogMelFrames(
                monoSamples: monoSamples,
                sampleRate: sampleRate,
                startSeconds: start
            )
            guard !mel.isEmpty,
                  let (beatProbs, downbeatProbs) = predictWindow(mel: mel, model: model),
                  let candidate = Self.scoreActivations(
                      beatProbs: beatProbs,
                      downbeatProbs: downbeatProbs,
                      offsetSeconds: start
                  ),
                  candidate.confidence >= Self.minimumAcceptedConfidence else {
                continue
            }
            candidates.append(candidate)
        }
        guard let bestResult = candidates.max(by: { $0.confidence < $1.confidence }) else {
            return nil
        }
        let neuralDrift: Double? = if candidates.count >= 2 {
            {
                let d = TrackAudioFeatures.octaveFoldedBPMDrift(from: candidates[0].bpm, to: candidates[1].bpm)
                return d >= 0.8 ? d : 0.0
            }()
        } else {
            nil
        }
        return CoreMLBeatGridResult(
            bpm: bestResult.bpm,
            confidence: bestResult.confidence,
            beatOffsetSeconds: bestResult.beatOffsetSeconds,
            downbeatOffsetSeconds: bestResult.downbeatOffsetSeconds,
            beatsPerBar: bestResult.beatsPerBar,
            tempoDriftBPM: neuralDrift
        )
    }

    /// Downloads and compiles `BeatThis_small0.mlpackage` (~9 MB) in the background when no local copy exists.
    @discardableResult
    public func ensureModelAvailableIfNeeded() async -> Bool {
        if await loadModelIfAvailable() != nil {
            return true
        }
        if let lastFailed = lastFailedDownloadAt, Date().timeIntervalSince(lastFailed) < 300 {
            return false
        }
        if let existing = downloadTask {
            return await existing.value
        }

        let task = Task<Bool, Never> {
            do {
                let pkgURL = try await Self.downloadMLPackage()
                let compiledURL = try await MLModel.compileModel(at: pkgURL)
                let fm = FileManager.default
                let destCompiled = Self.appSupportModelsDirectoryURL
                    .appendingPathComponent("BeatThis_small0.mlmodelc", isDirectory: true)
                try fm.createDirectory(at: Self.appSupportModelsDirectoryURL, withIntermediateDirectories: true)
                if fm.fileExists(atPath: destCompiled.path) {
                    try fm.removeItem(at: destCompiled)
                }
                try fm.moveItem(at: compiledURL, to: destCompiled)
                let cfg = MLModelConfiguration()
                cfg.computeUnits = .all
                let loaded = try MLModel(contentsOf: destCompiled, configuration: cfg)
                self.setCachedModel(loaded)
                AppLogStore.shared.log(
                    "Downloaded and compiled BeatThis_small0.mlpackage",
                    level: .info,
                    category: "Mix"
                )
                return true
            } catch {
                self.recordDownloadFailure()
                AppLogStore.shared.log(
                    "BeatThis_small0 download failed (using vDSP fallback): \(error.localizedDescription)",
                    level: .warning,
                    category: "Mix"
                )
                return false
            }
        }
        downloadTask = task
        let ok = await task.value
        downloadTask = nil
        return ok
    }

    private func setCachedModel(_ model: MLModel) {
        cachedModel = model
    }

    private func recordDownloadFailure() {
        lastFailedDownloadAt = Date()
    }

    private func loadModelIfAvailable() async -> MLModel? {
        if let cachedModel {
            return cachedModel
        }
        guard let url = resolveExistingModelURL() else {
            return nil
        }

        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all

        do {
            if url.pathExtension == "mlmodelc" {
                let model = try MLModel(contentsOf: url, configuration: cfg)
                cachedModel = model
                return model
            }

            let fm = FileManager.default
            let cachedCompiled = Self.appSupportModelsDirectoryURL
                .appendingPathComponent("BeatThis_small0.mlmodelc", isDirectory: true)
            if fm.fileExists(atPath: cachedCompiled.path),
               let model = try? MLModel(contentsOf: cachedCompiled, configuration: cfg) {
                cachedModel = model
                return model
            }

            let tempCompiled = try await MLModel.compileModel(at: url)
            try? fm.createDirectory(at: Self.appSupportModelsDirectoryURL, withIntermediateDirectories: true)
            try? fm.removeItem(at: cachedCompiled)
            try fm.moveItem(at: tempCompiled, to: cachedCompiled)
            let model = try MLModel(contentsOf: cachedCompiled, configuration: cfg)
            cachedModel = model
            return model
        } catch {
            AppLogStore.shared.log(
                "BeatThis CoreML load error (falling back to vDSP): \(error.localizedDescription)",
                level: .warning,
                category: "Mix"
            )
            return nil
        }
    }

    private func resolveExistingModelURL() -> URL? {
        let fm = FileManager.default
        if let override = ProcessInfo.processInfo.environment["KANAGAWA_BEATTHIS_MODEL_PATH"],
           !override.isEmpty,
           fm.fileExists(atPath: override) {
            return URL(fileURLWithPath: override)
        }

        if let bundledCompiled = Bundle.main.url(forResource: "BeatThis_small0", withExtension: "mlmodelc") {
            return bundledCompiled
        }
        if let bundledPackage = Bundle.main.url(forResource: "BeatThis_small0", withExtension: "mlpackage") {
            return bundledPackage
        }

        let appSupportDir = Self.appSupportModelsDirectoryURL
        let appCompiled = appSupportDir.appendingPathComponent("BeatThis_small0.mlmodelc", isDirectory: true)
        if fm.fileExists(atPath: appCompiled.path) {
            return appCompiled
        }
        let appPackage = appSupportDir.appendingPathComponent("BeatThis_small0.mlpackage", isDirectory: true)
        if Self.isValidMLPackage(appPackage) {
            return appPackage
        }

        // Local repo checkout / swift test lookup (`Packages/KanagawaKit/Binaries/...`).
        var cursor = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<8 {
            let binaries = cursor.appendingPathComponent("Binaries", isDirectory: true)
            let devCompiled = binaries.appendingPathComponent("BeatThis_small0.mlmodelc", isDirectory: true)
            if fm.fileExists(atPath: devCompiled.path) {
                return devCompiled
            }
            let devPackage = binaries.appendingPathComponent("BeatThis_small0.mlpackage", isDirectory: true)
            if Self.isValidMLPackage(devPackage) {
                return devPackage
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        return nil
    }

    private static func isValidMLPackage(_ directory: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: directory.appendingPathComponent("Manifest.json").path)
            && fm.fileExists(atPath: directory.appendingPathComponent("Data/com.apple.CoreML/model.mlmodel").path)
            && fm.fileExists(atPath: directory.appendingPathComponent("Data/com.apple.CoreML/weights/weight.bin").path)
    }

    private static func downloadMLPackage() async throws -> URL {
        let fm = FileManager.default
        let destPkg = appSupportModelsDirectoryURL
            .appendingPathComponent("BeatThis_small0.mlpackage", isDirectory: true)
        if isValidMLPackage(destPkg) {
            return destPkg
        }

        let staging = appSupportModelsDirectoryURL
            .appendingPathComponent(".BeatThis_small0.staging.\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }

        let weightsDir = staging
            .appendingPathComponent("Data/com.apple.CoreML/weights", isDirectory: true)
        try fm.createDirectory(at: weightsDir, withIntermediateDirectories: true)

        let files: [(String, URL)] = [
            ("Manifest.json", staging.appendingPathComponent("Manifest.json")),
            ("Data/com.apple.CoreML/model.mlmodel", staging.appendingPathComponent("Data/com.apple.CoreML/model.mlmodel")),
            ("Data/com.apple.CoreML/weights/weight.bin", weightsDir.appendingPathComponent("weight.bin"))
        ]

        for (relPath, destURL) in files {
            guard let remoteURL = URL(string: "\(modelBaseURL)/\(relPath)") else {
                throw URLError(.badURL)
            }
            let (tmpURL, response) = try await URLSession.shared.download(from: remoteURL)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            try fm.moveItem(at: tmpURL, to: destURL)
        }

        try fm.createDirectory(at: appSupportModelsDirectoryURL, withIntermediateDirectories: true)
        if fm.fileExists(atPath: destPkg.path) {
            try fm.removeItem(at: destPkg)
        }
        try fm.moveItem(at: staging, to: destPkg)
        return destPkg
    }

    private func predictWindow(mel: [Float], model: MLModel) -> (beats: [Float], downbeats: [Float])? {
        do {
            let inputArray = try MLMultiArray(
                shape: [1, NSNumber(value: Self.timeSteps), NSNumber(value: Self.melBins)],
                dataType: .float32
            )
            let ptr = inputArray.dataPointer.bindMemory(to: Float.self, capacity: mel.count)
            mel.withUnsafeBufferPointer { src in
                guard let base = src.baseAddress else { return }
                ptr.update(from: base, count: mel.count)
            }
            let provider = try MLDictionaryFeatureProvider(dictionary: [
                "mel_spectrogram": MLFeatureValue(multiArray: inputArray)
            ])
            let prediction = try model.prediction(from: provider)
            guard let beatArray = prediction.featureValue(for: "beat_logits")?.multiArrayValue,
                  let downbeatArray = prediction.featureValue(for: "downbeat_logits")?.multiArrayValue else {
                return nil
            }
            return (
                Self.decodeSigmoidActivations(beatArray),
                Self.decodeSigmoidActivations(downbeatArray)
            )
        } catch {
            return nil
        }
    }

    private static func decodeSigmoidActivations(_ logits: MLMultiArray) -> [Float] {
        let count = logits.count
        var probs = [Float](repeating: 0, count: count)
        let ptr = logits.dataPointer
        switch logits.dataType {
        case .float32:
            let f = ptr.bindMemory(to: Float.self, capacity: count)
            for i in 0..<count {
                probs[i] = 1.0 / (1.0 + exp(-f[i]))
            }
        case .float16:
            let f = ptr.bindMemory(to: Float16.self, capacity: count)
            for i in 0..<count {
                probs[i] = 1.0 / (1.0 + exp(-Float(f[i])))
            }
        default:
            for i in 0..<count {
                probs[i] = 1.0 / (1.0 + exp(-logits[i].floatValue))
            }
        }
        return probs
    }

    /// Computes `[1500, 128]` HTK-scaled `log1p(1000 * mel)` spectrogram matching `BeatThis_small0`.
    public static func extractLogMelFrames(
        monoSamples: [Float],
        sampleRate: Double,
        startSeconds: TimeInterval = 0
    ) -> [Float] {
        guard sampleRate > 0, !monoSamples.isEmpty else { return [] }

        let neededTargetSamples = (timeSteps - 1) * hopSize + nFFT
        let startSrc = min(max(0, Int((startSeconds * sampleRate).rounded())), monoSamples.count - 1)
        let neededSrcSamples = Int(ceil(Double(neededTargetSamples) * sampleRate / modelSampleRate)) + 4
        let endSrc = min(monoSamples.count, startSrc + neededSrcSamples)
        guard endSrc - startSrc >= 64 else { return [] }

        var resampled = [Float](repeating: 0, count: neededTargetSamples)
        if abs(sampleRate - modelSampleRate) < 1.0 {
            let copyCount = min(neededTargetSamples, endSrc - startSrc)
            for i in 0..<copyCount {
                resampled[i] = monoSamples[startSrc + i]
            }
        } else {
            let ratio = modelSampleRate / sampleRate
            let srcSlice = Array(monoSamples[startSrc..<endSrc])
            let validCount = min(neededTargetSamples, Int((Double(srcSlice.count) * ratio).rounded()))
            var indices = [Float](repeating: 0, count: validCount)
            let invRatio = Float(1.0 / ratio)
            let maxSrcIdx = Float(max(0, srcSlice.count - 1))
            for i in 0..<validCount {
                indices[i] = min(maxSrcIdx, Float(i) * invRatio)
            }
            vDSP_vlint(srcSlice, indices, 1, &resampled, 1, vDSP_Length(validCount), vDSP_Length(srcSlice.count))
        }

        let fftBins = nFFT / 2
        let log2n: vDSP_Length = 10
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return []
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var windowed = [Float](repeating: 0, count: nFFT)
        var real = [Float](repeating: 0, count: fftBins)
        var imag = [Float](repeating: 0, count: fftBins)
        var spectrum = [Float](repeating: 0, count: fftBins)
        var output = [Float](repeating: 0, count: timeSteps * melBins)
        let normScale: Float = 1.0 / Float(nFFT)

        for frame in 0..<timeSteps {
            let offset = frame * hopSize
            resampled.withUnsafeBufferPointer { resPtr in
                vDSP_vmul(resPtr.baseAddress! + offset, 1, periodicHannWindow, 1, &windowed, 1, vDSP_Length(nFFT))
            }
            for k in 0..<fftBins {
                real[k] = windowed[2 * k]
                imag[k] = windowed[2 * k + 1]
            }
            real.withUnsafeMutableBufferPointer { rPtr in
                imag.withUnsafeMutableBufferPointer { iPtr in
                    var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
                    vDSP_zvabs(&split, 1, &spectrum, 1, vDSP_Length(fftBins))
                }
            }
            var s = normScale
            vDSP_vsmul(spectrum, 1, &s, &spectrum, 1, vDSP_Length(fftBins))

            let rowOffset = frame * melBins
            melFilterbank.withUnsafeBufferPointer { fbPtr in
                let base = fbPtr.baseAddress!
                for m in 0..<melBins {
                    var dot: Float = 0
                    vDSP_dotpr(spectrum, 1, base + m * fftBins, 1, &dot, vDSP_Length(fftBins))
                    output[rowOffset + m] = log1p(1000.0 * max(0, dot))
                }
            }
        }
        return output
    }

    /// Comb-filter period & 3/4 vs 4/4 downbeat scorer over 50 fps sigmoid activations.
    public static func scoreActivations(
        beatProbs: [Float],
        downbeatProbs: [Float],
        offsetSeconds: TimeInterval = 0
    ) -> CoreMLBeatGridResult? {
        let n = beatProbs.count
        let activeFrames = beatProbs.filter { $0 >= 0.45 }.count
        guard n >= 250, downbeatProbs.count == n, activeFrames >= 12 else {
            return nil
        }

        func scorePeriod(_ periodFrames: Double) -> (concentration: Double, phaseFrames: Double) {
            let bins = max(8, Int(periodFrames.rounded()))
            var phaseEnergy = [Double](repeating: 0, count: bins)
            var total = 0.0
            for i in 0..<n {
                let p = Double(beatProbs[i])
                total += p
                let modF = Double(i).truncatingRemainder(dividingBy: periodFrames)
                let b = min(bins - 1, max(0, Int((modF / periodFrames) * Double(bins))))
                phaseEnergy[b] += p
            }
            guard total > 1e-6 else { return (0, 0) }
            var bestIdx = 0
            var bestVal = 0.0
            for b in 0..<bins {
                let v = phaseEnergy[(b + bins - 1) % bins] + phaseEnergy[b] + phaseEnergy[(b + 1) % bins]
                if v > bestVal {
                    bestVal = v
                    bestIdx = b
                }
            }
            let expectedRatio = 3.0 / Double(bins)
            let conc = max(0.0, (bestVal / total - expectedRatio) / max(1e-6, 1.0 - expectedRatio))
            return (conc, (Double(bestIdx) + 0.5) / Double(bins) * periodFrames)
        }

        var bestBPM = 0.0
        var bestWeighted = -1.0
        var bestPhaseFrames = 0.0
        for bpmInt in 65...185 {
            let pFrames = 60.0 * fps / Double(bpmInt)
            let (conc, ph) = scorePeriod(pFrames)
            let z = (log(Double(bpmInt)) - log(120.0)) / 0.65
            let prior = 0.88 + 0.12 * exp(-0.5 * z * z)
            let weighted = conc * prior
            if weighted > bestWeighted {
                bestWeighted = weighted
                bestBPM = Double(bpmInt)
                bestPhaseFrames = ph
            }
        }

        var fineBPM = bestBPM
        var fineConc = -1.0
        var finePhaseFrames = bestPhaseFrames
        var cand = max(65.0, bestBPM - 1.5)
        while cand <= min(185.0, bestBPM + 1.5) {
            let pFrames = 60.0 * fps / cand
            let (conc, ph) = scorePeriod(pFrames)
            if conc > fineConc {
                fineConc = conc
                fineBPM = cand
                finePhaseFrames = ph
            }
            cand += 0.05
        }
        guard fineBPM > 0, fineConc >= 0.42 else {
            return nil
        }

        let periodSec = 60.0 / fineBPM
        let localBeatOffSec = finePhaseFrames / fps
        let rawGlobalBeat = (offsetSeconds + localBeatOffSec).truncatingRemainder(dividingBy: periodSec)
        let beatOffSec = rawGlobalBeat < 0 ? rawGlobalBeat + periodSec : rawGlobalBeat

        var beatTimes = [Double]()
        var t = offsetSeconds + localBeatOffSec
        let windowEnd = offsetSeconds + Double(n) / fps
        while t < windowEnd {
            let frame = Int(((t - offsetSeconds) * fps).rounded())
            if frame >= 1 && frame < n - 1 {
                beatTimes.append(t)
            }
            t += periodSec
        }

        func bestDownbeatSlot(beatsPerBar: Int) -> (slot: Int, contrast: Double) {
            guard beatTimes.count >= beatsPerBar else { return (0, 0) }
            var slots = [Double](repeating: 0, count: beatsPerBar)
            var counts = [Int](repeating: 0, count: beatsPerBar)
            for (idx, bt) in beatTimes.enumerated() {
                let f = Int(((bt - offsetSeconds) * fps).rounded())
                var peak = 0.0
                for df in max(0, f - 2)...min(n - 1, f + 2) {
                    peak = max(peak, Double(downbeatProbs[df]))
                }
                slots[idx % beatsPerBar] += peak
                counts[idx % beatsPerBar] += 1
            }
            let means = (0..<beatsPerBar).map { counts[$0] > 0 ? slots[$0] / Double(counts[$0]) : 0 }
            let sorted = means.sorted(by: >)
            let bestSlot = means.enumerated().max(by: { $0.element < $1.element })?.offset ?? 0
            let runnerUp = sorted.count > 1 ? sorted[1] : 0
            return (bestSlot, sorted[0] - runnerUp)
        }

        let db4 = bestDownbeatSlot(beatsPerBar: 4)
        let db3 = bestDownbeatSlot(beatsPerBar: 3)
        let use3 = db3.contrast > db4.contrast * 1.35 && db3.contrast > 0.25
        let chosenBar = use3 ? 3 : 4
        let chosenSlot = use3 ? db3.slot : db4.slot
        let barPeriod = periodSec * Double(chosenBar)
        let rawDB = ((offsetSeconds + localBeatOffSec) + Double(chosenSlot) * periodSec)
            .truncatingRemainder(dividingBy: barPeriod)
        let dbOffSec = rawDB < 0 ? rawDB + barPeriod : rawDB

        return CoreMLBeatGridResult(
            bpm: fineBPM,
            confidence: min(max(fineConc, 0), 1),
            beatOffsetSeconds: beatOffSec,
            downbeatOffsetSeconds: dbOffSec,
            beatsPerBar: chosenBar
        )
    }
}

extension AudioTrackAnalyzer {
    /// Analyzes head samples with `vDSP` and refines tempo/downbeat phase via `CoreMLBeatTracker` (`BeatThis_small0`) when available.
    public static func analyzeWithNeuralGrid(
        monoSamples: [Float],
        sampleRate: Double,
        trackID: String,
        beatTracker: CoreMLBeatTracker = .shared
    ) async -> (features: TrackAudioFeatures, usedNeuralGrid: Bool) {
        let baseline = analyze(monoSamples: monoSamples, sampleRate: sampleRate, trackID: trackID)
        if let grid = await beatTracker.analyzeHead(
            monoSamples: monoSamples,
            sampleRate: sampleRate,
            mixInSeconds: baseline.mixInSeconds
        ) {
            return (
                baseline.withBeatGrid(
                    bpm: grid.bpm,
                    beatConfidence: max(baseline.beatConfidence, grid.confidence),
                    beatOffsetSeconds: grid.beatOffsetSeconds,
                    downbeatOffsetSeconds: grid.downbeatOffsetSeconds,
                    beatsPerBar: grid.beatsPerBar,
                    tempoDriftBPM: grid.tempoDriftBPM
                ),
                true
            )
        }
        return (baseline, false)
    }
}
