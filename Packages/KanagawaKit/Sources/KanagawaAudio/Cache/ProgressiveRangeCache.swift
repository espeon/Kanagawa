import Foundation
import KanagawaCore

public protocol ByteRangeReader: Sendable {
    var contentLength: Int64? { get async }
    func read(offset: Int64, length: Int) async throws -> Data
}

public enum RangeCacheError: Error, LocalizedError, Sendable {
    case invalidResponse
    case httpStatus(Int)
    case fileIO(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            "Server returned an invalid HTTP response for byte range request."
        case let .httpStatus(code):
            "HTTP \(code) while fetching audio byte range."
        case let .fileIO(message):
            "Disk cache I/O failed: \(message)"
        }
    }
}

public actor InMemoryByteRangeReader: ByteRangeReader {
    private let data: Data

    public init(data: Data) {
        self.data = data
    }

    public var contentLength: Int64? {
        Int64(data.count)
    }

    public func read(offset: Int64, length: Int) async throws -> Data {
        guard offset >= 0, offset < Int64(data.count), length > 0 else {
            return Data()
        }
        let start = Int(offset)
        let end = min(start + length, data.count)
        return data.subdata(in: start..<end)
    }
}

public actor LocalFileByteRangeReader: ByteRangeReader {
    private let fileURL: URL
    private let fileLength: Int64?

    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
           let size = attrs[.size] as? NSNumber {
            self.fileLength = size.int64Value
        } else {
            self.fileLength = nil
        }
    }

    public var contentLength: Int64? {
        fileLength
    }

    public func read(offset: Int64, length: Int) async throws -> Data {
        guard offset >= 0, length > 0 else { return Data() }
        if let fileLength, offset >= fileLength {
            return Data()
        }
        do {
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(offset))
            return try handle.read(upToCount: length) ?? Data()
        } catch {
            throw RangeCacheError.fileIO(error.localizedDescription)
        }
    }
}

public actor CachedStreamReader: ByteRangeReader {
    private struct Metadata: Codable {
        var contentLength: Int64?
        var rangeMap: SparseRangeMap
        var lastAccessedAt: Date
    }

    private var streamURL: URL
    private var userAgent: String?
    private let dataFileURL: URL
    private let metaFileURL: URL
    private let chunkSize: Int
    private let session: URLSession
    private var metadata: Metadata

    init(
        streamURL: URL,
        userAgent: String? = nil,
        dataFileURL: URL,
        metaFileURL: URL,
        chunkSize: Int = 256 * 1024,
        session: URLSession = .shared
    ) {
        self.streamURL = streamURL
        self.userAgent = userAgent
        self.dataFileURL = dataFileURL
        self.metaFileURL = metaFileURL
        self.chunkSize = max(chunkSize, 64 * 1024)
        self.session = session

        if FileManager.default.fileExists(atPath: dataFileURL.path),
           let metaData = try? Data(contentsOf: metaFileURL),
           let decoded = try? JSONDecoder().decode(Metadata.self, from: metaData) {
            self.metadata = decoded
        } else {
            try? FileManager.default.removeItem(at: metaFileURL)
            self.metadata = Metadata(contentLength: nil, rangeMap: SparseRangeMap(), lastAccessedAt: Date())
        }
    }

    public func updateStream(url: URL, userAgent: String?) {
        self.streamURL = url
        self.userAgent = userAgent
    }

    public var contentLength: Int64? {
        metadata.contentLength
    }

    public var cachedByteCount: Int64 {
        metadata.rangeMap.totalCachedBytes
    }

    public var isFullyCached: Bool {
        guard let length = metadata.contentLength else { return false }
        return metadata.rangeMap.isComplete(contentLength: length)
    }

    public func downloadRemaining(
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (dataFileURL: URL, byteCount: Int64) {
        reconcileBackingFile()
        if let total = metadata.contentLength, metadata.rangeMap.isComplete(contentLength: total) {
            progress?(1.0)
            return (dataFileURL, total)
        }

        if metadata.contentLength == nil {
            _ = try await read(offset: 0, length: chunkSize)
        }

        guard let total = metadata.contentLength, total > 0 else {
            throw RangeCacheError.invalidResponse
        }

        progress?(min(Double(metadata.rangeMap.totalCachedBytes) / Double(total), 1.0))

        while let missing = metadata.rangeMap.firstMissingRange(in: 0..<total) {
            try Task.checkCancellation()
            let chunkEnd = min(missing.lowerBound + Int64(chunkSize), missing.upperBound)
            guard chunkEnd > missing.lowerBound else { break }

            let fetched = try await fetchRange(start: missing.lowerBound, endInclusive: chunkEnd - 1)
            if fetched.isEmpty { break }

            try writeToDisk(fetched, at: missing.lowerBound)
            metadata.rangeMap.insert(missing.lowerBound..<(missing.lowerBound + Int64(fetched.count)))
            metadata.lastAccessedAt = Date()
            persistMetadata()

            progress?(min(Double(metadata.rangeMap.totalCachedBytes) / Double(total), 1.0))
        }

        return (dataFileURL, total)
    }

    public func read(offset: Int64, length: Int) async throws -> Data {
        reconcileBackingFile()
        guard offset >= 0, length > 0 else { return Data() }
        if let total = metadata.contentLength, offset >= total {
            return Data()
        }

        let requestedEnd: Int64 = if let total = metadata.contentLength {
            min(offset + Int64(length), total)
        } else {
            offset + Int64(length)
        }
        guard requestedEnd > offset else { return Data() }

        while let missing = metadata.rangeMap.firstMissingRange(in: offset..<requestedEnd) {
            let chunkStart = (missing.lowerBound / Int64(chunkSize)) * Int64(chunkSize)
            var chunkEnd = max(chunkStart + Int64(chunkSize), missing.upperBound)
            if let total = metadata.contentLength {
                chunkEnd = min(chunkEnd, total)
            }
            guard chunkEnd > chunkStart else { break }

            let fetched = try await fetchRange(start: chunkStart, endInclusive: chunkEnd - 1)
            if fetched.isEmpty { break }

            try writeToDisk(fetched, at: chunkStart)
            metadata.rangeMap.insert(chunkStart..<(chunkStart + Int64(fetched.count)))
            metadata.lastAccessedAt = Date()
            persistMetadata()

            if let total = metadata.contentLength, offset >= total {
                return Data()
            }
        }

        let finalEnd: Int64 = if let total = metadata.contentLength {
            min(requestedEnd, total)
        } else {
            requestedEnd
        }
        guard finalEnd > offset else { return Data() }
        return try readFromDisk(offset: offset, length: Int(finalEnd - offset))
    }

    private func fetchRange(start: Int64, endInclusive: Int64) async throws -> Data {
        let backoffMilliseconds: [UInt64] = [200, 600]
        var lastError: Error?

        for attempt in 0...backoffMilliseconds.count {
            try Task.checkCancellation()
            var request = URLRequest(url: streamURL)
            request.setValue("bytes=\(start)-\(endInclusive)", forHTTPHeaderField: "Range")
            if let userAgent, !userAgent.isEmpty {
                request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            }
            request.timeoutInterval = 30

            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw RangeCacheError.invalidResponse
                }
                if http.statusCode == 206 || http.statusCode == 200 {
                    if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
                       let slashIndex = contentRange.lastIndex(of: "/") {
                        let totalStr = contentRange[contentRange.index(after: slashIndex)...]
                        if let total = Int64(totalStr.trimmingCharacters(in: .whitespaces)) {
                            metadata.contentLength = total
                        }
                    } else if http.statusCode == 200, start == 0 {
                        metadata.contentLength = Int64(data.count)
                    }
                    return data
                }

                let isTransientStatus = http.statusCode == 429 || (500...599).contains(http.statusCode)
                if isTransientStatus, attempt < backoffMilliseconds.count {
                    AppLogStore.shared.log(
                        "Range retry \(attempt + 1) HTTP \(http.statusCode) bytes=\(start)-\(endInclusive)",
                        level: .warning,
                        category: "RangeCache"
                    )
                    lastError = RangeCacheError.httpStatus(http.statusCode)
                    try await Task.sleep(for: .milliseconds(backoffMilliseconds[attempt]))
                    continue
                }
                AppLogStore.shared.log(
                    "Range fetch failed HTTP \(http.statusCode) bytes=\(start)-\(endInclusive)",
                    level: .error,
                    category: "RangeCache"
                )
                throw RangeCacheError.httpStatus(http.statusCode)
            } catch let error as URLError where Self.isTransientURLError(error) && attempt < backoffMilliseconds.count {
                AppLogStore.shared.log(
                    "Range retry \(attempt + 1) URLError(\(error.code.rawValue)) bytes=\(start)-\(endInclusive): \(error.localizedDescription)",
                    level: .warning,
                    category: "RangeCache"
                )
                lastError = error
                try await Task.sleep(for: .milliseconds(backoffMilliseconds[attempt]))
            } catch {
                AppLogStore.shared.log(
                    "Range fetch error bytes=\(start)-\(endInclusive): \(error.localizedDescription)",
                    level: .error,
                    category: "RangeCache"
                )
                throw error
            }
        }

        throw lastError ?? RangeCacheError.invalidResponse
    }

    private static func isTransientURLError(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet:
            true
        default:
            false
        }
    }

    private func writeToDisk(_ data: Data, at offset: Int64) throws {
        let fm = FileManager.default
        do {
            let parentDir = dataFileURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: parentDir.path) {
                try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
            }
            if !fm.fileExists(atPath: dataFileURL.path) {
                fm.createFile(atPath: dataFileURL.path, contents: nil)
            }
            let handle = try FileHandle(forUpdating: dataFileURL)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: data)
        } catch {
            throw RangeCacheError.fileIO(error.localizedDescription)
        }
    }

    private func readFromDisk(offset: Int64, length: Int) throws -> Data {
        do {
            let handle = try FileHandle(forReadingFrom: dataFileURL)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(offset))
            return try handle.read(upToCount: length) ?? Data()
        } catch {
            throw RangeCacheError.fileIO(error.localizedDescription)
        }
    }

    private func reconcileBackingFile() {
        guard !metadata.rangeMap.ranges.isEmpty || metadata.contentLength != nil else { return }
        guard !FileManager.default.fileExists(atPath: dataFileURL.path) else { return }
        try? FileManager.default.removeItem(at: metaFileURL)
        metadata = Metadata(contentLength: nil, rangeMap: SparseRangeMap(), lastAccessedAt: Date())
    }

    private func persistMetadata() {
        let parentDir = metaFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(metadata) {
            try? encoded.write(to: metaFileURL, options: .atomic)
        }
    }
}

public actor ProgressiveRangeCache {
    private let cacheDirectory: URL
    private let maxBytes: Int64
    private let chunkSize: Int
    private let session: URLSession
    private var readers: [String: CachedStreamReader] = [:]

    public init(
        directory: URL? = nil,
        maxBytes: Int64 = 512 * 1024 * 1024,
        chunkSize: Int = 256 * 1024,
        session: URLSession = .shared
    ) {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("KanagawaAudioCache", isDirectory: true)
        self.cacheDirectory = base
        self.maxBytes = maxBytes
        self.chunkSize = chunkSize
        self.session = session
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        _ = Self.pruneOrphanedMetadata(in: base)
    }

    public func reader(for stream: ResolvedStream) async -> CachedStreamReader {
        let key = Self.cacheKey(trackID: stream.trackID, itag: stream.itag)
        if let existing = readers[key] {
            await existing.updateStream(url: stream.url, userAgent: stream.userAgent)
            return existing
        }
        await evictIfNeeded()
        let dataURL = cacheDirectory.appendingPathComponent("\(key).bin")
        let metaURL = cacheDirectory.appendingPathComponent("\(key).meta.json")
        let created = CachedStreamReader(
            streamURL: stream.url,
            userAgent: stream.userAgent,
            dataFileURL: dataURL,
            metaFileURL: metaURL,
            chunkSize: chunkSize,
            session: session
        )
        readers[key] = created
        return created
    }

    public func evictIfNeeded() async {
        for prunedKey in Self.pruneOrphanedMetadata(in: cacheDirectory) {
            readers.removeValue(forKey: prunedKey)
        }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else {
            return
        }

        let binFiles = files.filter { $0.pathExtension == "bin" }
        var entries: [(url: URL, size: Int64, modified: Date)] = []
        var totalSize: Int64 = 0

        for file in binFiles {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            let modified = values?.contentModificationDate ?? .distantPast
            totalSize += size
            entries.append((file, size, modified))
        }

        guard totalSize > maxBytes else { return }
        entries.sort { $0.modified < $1.modified }

        for entry in entries {
            guard totalSize > maxBytes else { break }
            let key = entry.url.deletingPathExtension().lastPathComponent
            readers.removeValue(forKey: key)
            try? fm.removeItem(at: entry.url)
            let metaURL = cacheDirectory.appendingPathComponent("\(key).meta.json")
            try? fm.removeItem(at: metaURL)
            totalSize -= entry.size
        }
    }

    public func promoteToOffline(
        stream: ResolvedStream,
        destinationURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Int64 {
        let cachedReader = await reader(for: stream)
        let (sourceURL, byteCount) = try await cachedReader.downloadRemaining(progress: progress)

        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let tempURL = parentDir.appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tempURL) }

        do {
            try fm.copyItem(at: sourceURL, to: tempURL)
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: destinationURL)
            }
            var excludedURL = destinationURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? excludedURL.setResourceValues(values)
            return byteCount
        } catch {
            throw RangeCacheError.fileIO(error.localizedDescription)
        }
    }

    public func currentCacheBytes() -> Int64 {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: .skipsHiddenFiles
        ) else {
            return 0
        }
        return files.reduce(Int64(0)) { partial, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return partial + Int64(size)
        }
    }

    public func clearCache() {
        readers.removeAll()
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for url in files {
            try? fm.removeItem(at: url)
        }
    }

    @discardableResult
    private static func pruneOrphanedMetadata(in directory: URL) -> [String] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        ) else {
            return []
        }

        let suffix = ".meta.json"
        var prunedKeys: [String] = []
        for file in files {
            let name = file.lastPathComponent
            guard name.hasSuffix(suffix) else { continue }
            let key = String(name.dropLast(suffix.count))
            let dataURL = directory.appendingPathComponent("\(key).bin")
            if !fm.fileExists(atPath: dataURL.path) {
                try? fm.removeItem(at: file)
                prunedKeys.append(key)
            }
        }
        return prunedKeys
    }

    private static func cacheKey(trackID: String, itag: Int) -> String {
        let sanitized = trackID.replacingOccurrences(
            of: "[^A-Za-z0-9_-]",
            with: "_",
            options: .regularExpression
        )
        return "\(sanitized)_\(itag)"
    }
}
