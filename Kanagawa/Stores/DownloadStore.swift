import Foundation
import KanagawaAudio
import KanagawaCore
import Observation
import SwiftData
#if os(iOS) && canImport(BackgroundTasks)
import BackgroundTasks
#endif

struct LocalDownloadDescriptor: Sendable {
    let fileURL: URL
    let container: AudioContainer
    let itag: Int
    let bitrate: Int
    let duration: TimeInterval?
    let loudnessDb: Double?
}

@MainActor
@Observable
final class DownloadStore {
    private(set) var downloadedTrackIDs: Set<String> = []
    private(set) var activeProgress: [String: Double] = [:]
    private(set) var queuedTrackIDs: [String] = []
    private(set) var totalDownloadedBytes: Int64 = 0
    private(set) var lastError: String?

    var storageCapMB: Int {
        didSet {
            UserDefaults.standard.set(storageCapMB, forKey: Self.capKey)
            enforceStorageCap()
        }
    }

    private let modelContext: ModelContext
    private let backend: any MusicBackend
    private let cache: ProgressiveRangeCache
    private let downloadsDirectory: URL

    private var queuedTracks: [Track] = []
    private var workerTask: Task<Void, Never>?

    private static let capKey = "kanagawa.downloadStorageCapMB"
    static let backgroundAudioAnalysisTaskID = "vg.nat.Kanagawa.audioAnalysis"

    init(
        modelContext: ModelContext,
        backend: any MusicBackend,
        cache: ProgressiveRangeCache,
        directory: URL? = nil
    ) {
        self.modelContext = modelContext
        self.backend = backend
        self.cache = cache

        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("KanagawaDownloads", isDirectory: true)
        self.downloadsDirectory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        if UserDefaults.standard.object(forKey: Self.capKey) != nil {
            self.storageCapMB = UserDefaults.standard.integer(forKey: Self.capKey)
        } else {
            self.storageCapMB = 2048
        }

        reloadFromStore()
    }

    func isDownloaded(_ trackID: String) -> Bool {
        downloadedTrackIDs.contains(trackID)
    }

    func isDownloadingOrQueued(_ trackID: String) -> Bool {
        activeProgress[trackID] != nil || queuedTrackIDs.contains(trackID)
    }

    func download(track: Track) {
        download(tracks: [track])
    }

    func download(tracks: [Track]) {
        lastError = nil
        for track in tracks {
            guard !isDownloaded(track.id),
                  !isDownloadingOrQueued(track.id) else {
                continue
            }
            queuedTracks.append(track)
            queuedTrackIDs.append(track.id)
        }
        processQueueIfNeeded()
    }

    func removeDownload(trackID: String) {
        let targetID = trackID
        let descriptor = FetchDescriptor<DownloadedTrackEntity>(predicate: #Predicate { $0.trackID == targetID })
        if let matches = try? modelContext.fetch(descriptor) {
            for entity in matches {
                let fileURL = downloadsDirectory.appendingPathComponent(entity.fileName)
                try? FileManager.default.removeItem(at: fileURL)
                modelContext.delete(entity)
            }
        }
        try? modelContext.save()
        reloadFromStore()
    }

    func removeAllDownloads() {
        workerTask?.cancel()
        workerTask = nil
        queuedTracks.removeAll()
        queuedTrackIDs.removeAll()
        activeProgress.removeAll()

        if let all = try? modelContext.fetch(FetchDescriptor<DownloadedTrackEntity>()) {
            for entity in all {
                let fileURL = downloadsDirectory.appendingPathComponent(entity.fileName)
                try? FileManager.default.removeItem(at: fileURL)
                modelContext.delete(entity)
            }
        }
        try? modelContext.save()
        reloadFromStore()
    }

    func streamCacheBytes() async -> Int64 {
        await cache.currentCacheBytes()
    }

    func clearStreamCache() async {
        await cache.clearCache()
    }

    func localPlaybackDescriptor(for trackID: String) -> LocalDownloadDescriptor? {
        let targetID = trackID
        let descriptor = FetchDescriptor<DownloadedTrackEntity>(predicate: #Predicate { $0.trackID == targetID })
        guard let entity = try? modelContext.fetch(descriptor).first else {
            return nil
        }

        let fileURL = downloadsDirectory.appendingPathComponent(entity.fileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            modelContext.delete(entity)
            try? modelContext.save()
            reloadFromStore()
            return nil
        }

        return LocalDownloadDescriptor(
            fileURL: fileURL,
            container: entity.container,
            itag: entity.itag,
            bitrate: entity.bitrate,
            duration: entity.duration,
            loudnessDb: entity.loudnessDb
        )
    }

    private func processQueueIfNeeded() {
        guard workerTask == nil, !queuedTracks.isEmpty else { return }

        workerTask = Task { [weak self] in
            guard let self else { return }
            defer { self.workerTask = nil }

            while !Task.isCancelled, !self.queuedTracks.isEmpty {
                let track = self.queuedTracks.removeFirst()
                self.queuedTrackIDs.removeAll { $0 == track.id }
                await self.performDownload(for: track)
            }
        }
    }

    private func performDownload(for track: Track) async {
        activeProgress[track.id] = 0.0
        defer { activeProgress.removeValue(forKey: track.id) }

        do {
            let stream = try await backend.resolveStream(for: track.id, forceRefresh: false)
            let ext = stream.container == .webmOpus ? "webm" : "m4a"
            let sanitized = Self.sanitizeFileComponent(track.id)
            let fileName = "\(sanitized)_\(stream.itag).\(ext)"
            let destURL = downloadsDirectory.appendingPathComponent(fileName)

            let byteSize = try await cache.promoteToOffline(stream: stream, destinationURL: destURL) { [weak self] value in
                Task { @MainActor [weak self] in
                    self?.activeProgress[track.id] = value
                }
            }

            let targetID = track.id
            let existingDesc = FetchDescriptor<DownloadedTrackEntity>(predicate: #Predicate { $0.trackID == targetID })
            if let existing = try? modelContext.fetch(existingDesc) {
                for item in existing {
                    if item.fileName != fileName {
                        try? FileManager.default.removeItem(at: downloadsDirectory.appendingPathComponent(item.fileName))
                    }
                    modelContext.delete(item)
                }
            }

            let entity = DownloadedTrackEntity(
                track: track,
                fileName: fileName,
                container: stream.container,
                itag: stream.itag,
                bitrate: stream.bitrate,
                loudnessDb: stream.loudnessDb,
                byteSize: byteSize
            )
            modelContext.insert(entity)
            try modelContext.save()
            reloadFromStore()
            enforceStorageCap(preserving: track.id)
            scheduleBackgroundAudioAnalysisIfSupported()
        } catch is CancellationError {
            return
        } catch {
            lastError = "\(track.title): \(error.localizedDescription)"
        }
    }

    private func scheduleBackgroundAudioAnalysisIfSupported() {
        #if os(iOS) && canImport(BackgroundTasks)
        guard #available(iOS 27.0, *) else { return }
        let request = BGProcessingTaskRequest(identifier: Self.backgroundAudioAnalysisTaskID)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    func runBackgroundAudioAnalysis(using playbackStore: PlaybackStore, limit: Int = 6) async {
        let trackIDs = Array(downloadedTrackIDs.prefix(limit))
        for trackID in trackIDs {
            guard !Task.isCancelled,
                  let descriptor = localPlaybackDescriptor(for: trackID) else {
                continue
            }
            await playbackStore.preAnalyzeDownloadedTrack(descriptor, trackID: trackID)
        }
    }

    private func enforceStorageCap(preserving protectedTrackID: String? = nil) {
        guard storageCapMB > 0 else { return }
        let capBytes = Int64(storageCapMB) * 1024 * 1024
        guard totalDownloadedBytes > capBytes else { return }

        let descriptor = FetchDescriptor<DownloadedTrackEntity>(
            sortBy: [SortDescriptor(\.downloadedAt, order: .forward)]
        )
        guard var entities = try? modelContext.fetch(descriptor) else { return }

        var remainingBytes = totalDownloadedBytes
        entities.removeAll { $0.trackID == protectedTrackID }

        for entity in entities where remainingBytes > capBytes {
            let fileURL = downloadsDirectory.appendingPathComponent(entity.fileName)
            try? FileManager.default.removeItem(at: fileURL)
            remainingBytes -= entity.byteSize
            modelContext.delete(entity)
        }

        try? modelContext.save()
        reloadFromStore()
    }

    private func reloadFromStore() {
        let items = (try? modelContext.fetch(FetchDescriptor<DownloadedTrackEntity>())) ?? []
        let fm = FileManager.default
        var validItems: [DownloadedTrackEntity] = []
        var didDeleteStale = false

        for item in items {
            let fileURL = downloadsDirectory.appendingPathComponent(item.fileName)
            if fm.fileExists(atPath: fileURL.path) {
                validItems.append(item)
            } else {
                modelContext.delete(item)
                didDeleteStale = true
            }
        }

        if didDeleteStale {
            try? modelContext.save()
        }

        downloadedTrackIDs = Set(validItems.map(\.trackID))
        totalDownloadedBytes = validItems.reduce(Int64(0)) { $0 + $1.byteSize }
    }

    private static func sanitizeFileComponent(_ value: String) -> String {
        value.replacingOccurrences(
            of: "[^A-Za-z0-9_-]",
            with: "_",
            options: .regularExpression
        )
    }
}
