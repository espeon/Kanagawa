import Foundation

public struct QueueItem: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let track: Track
    public var isDJOwned: Bool

    public init(id: UUID = UUID(), track: Track, isDJOwned: Bool = false) {
        self.id = id
        self.track = track
        self.isDJOwned = isDJOwned
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case track
        case isDJOwned
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.track = try container.decode(Track.self, forKey: .track)
        self.isDJOwned = try container.decodeIfPresent(Bool.self, forKey: .isDJOwned) ?? false
    }
}

public enum RepeatMode: String, CaseIterable, Codable, Sendable {
    case off
    case all
    case one

    public var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }
}

public struct QueueState: Equatable, Sendable {
    public private(set) var items: [QueueItem]
    public private(set) var currentIndex: Int?
    public var repeatMode: RepeatMode

    public init(
        items: [QueueItem] = [],
        currentIndex: Int? = nil,
        repeatMode: RepeatMode = .off
    ) {
        self.items = items
        if let currentIndex, items.indices.contains(currentIndex) {
            self.currentIndex = currentIndex
        } else {
            self.currentIndex = items.isEmpty ? nil : 0
        }
        self.repeatMode = repeatMode
    }

    public var currentItem: QueueItem? {
        guard let currentIndex, items.indices.contains(currentIndex) else { return nil }
        return items[currentIndex]
    }

    public var currentTrack: Track? {
        currentItem?.track
    }

    public var nextItem: QueueItem? {
        guard let currentIndex, !items.isEmpty else { return nil }
        let nextIdx = currentIndex + 1
        if items.indices.contains(nextIdx) {
            return items[nextIdx]
        }
        return repeatMode == .all ? items.first : nil
    }

    public var upNext: [QueueItem] {
        guard let currentIndex, currentIndex + 1 < items.count else { return [] }
        return Array(items[(currentIndex + 1)...])
    }

    public var ownsAllUpcoming: Bool {
        !upNext.isEmpty && upNext.allSatisfy(\.isDJOwned)
    }

    public var hasUserQueuedUpcoming: Bool {
        upNext.contains { !$0.isDJOwned }
    }

    public mutating func replaceQueue(with tracks: [Track], startingAt index: Int = 0, djOwned: Bool = false) {
        items = tracks.map { QueueItem(track: $0, isDJOwned: djOwned) }
        if items.isEmpty {
            currentIndex = nil
        } else {
            currentIndex = min(max(index, 0), items.count - 1)
        }
    }

    public mutating func enqueueNext(_ track: Track) {
        enqueueNext(contentsOf: [track])
    }

    public mutating func enqueueNext<S: Sequence>(contentsOf tracks: S) where S.Element == Track {
        let newItems = tracks.map { QueueItem(track: $0) }
        guard !newItems.isEmpty else { return }
        guard let currentIndex, items.indices.contains(currentIndex) else {
            items = newItems
            self.currentIndex = 0
            return
        }
        items.insert(contentsOf: newItems, at: currentIndex + 1)
    }

    public mutating func append(_ track: Track, djOwned: Bool = false) {
        append(contentsOf: [track], djOwned: djOwned)
    }

    public mutating func append<S: Sequence>(contentsOf tracks: S, djOwned: Bool = false) where S.Element == Track {
        let newItems = tracks.map { QueueItem(track: $0, isDJOwned: djOwned) }
        guard !newItems.isEmpty else { return }
        items.append(contentsOf: newItems)
        if currentIndex == nil {
            currentIndex = 0
        }
    }

    public mutating func remove(at index: Int) {
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
        guard !items.isEmpty else {
            currentIndex = nil
            return
        }
        guard let current = currentIndex else { return }
        if index < current {
            currentIndex = current - 1
        } else if index == current {
            currentIndex = min(current, items.count - 1)
        }
    }

    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !source.isEmpty else { return }
        let currentID = currentItem?.id
        let moving = source.sorted().map { items[$0] }
        let removedBeforeDestination = source.filter { $0 < destination }.count
        for index in source.sorted(by: >) {
            items.remove(at: index)
        }
        let target = min(max(destination - removedBeforeDestination, 0), items.count)
        items.insert(contentsOf: moving, at: target)
        if let currentID {
            currentIndex = items.firstIndex { $0.id == currentID }
        }
    }

    public mutating func moveItems(withIDs sourceIDs: [UUID], beforeTargetID targetID: UUID?) {
        let sourceSet = Set(sourceIDs)
        guard !sourceSet.isEmpty else { return }
        if let targetID, sourceSet.contains(targetID) { return }
        let indices = IndexSet(items.indices.filter { sourceSet.contains(items[$0].id) })
        let targetIndex = targetID.flatMap { id in items.firstIndex { $0.id == id } } ?? items.count
        move(fromOffsets: indices, toOffset: targetIndex)
    }

    @discardableResult
    public mutating func advanceToNext(manual: Bool = false) -> QueueItem? {
        guard let current = currentIndex, !items.isEmpty else { return nil }
        if !manual && repeatMode == .one {
            return items[current]
        }
        let nextIdx = current + 1
        if items.indices.contains(nextIdx) {
            currentIndex = nextIdx
            return items[nextIdx]
        }
        if repeatMode == .all {
            currentIndex = 0
            return items[0]
        }
        currentIndex = nil
        return nil
    }

    @discardableResult
    public mutating func retreatToPrevious() -> QueueItem? {
        guard let current = currentIndex, !items.isEmpty else { return nil }
        if current > 0 {
            currentIndex = current - 1
            return items[current - 1]
        }
        if repeatMode == .all {
            currentIndex = items.count - 1
            return items[items.count - 1]
        }
        return items[current]
    }

    @discardableResult
    public mutating func jump(to index: Int) -> QueueItem? {
        guard items.indices.contains(index) else { return nil }
        currentIndex = index
        return items[index]
    }

    public mutating func clear() {
        items.removeAll()
        currentIndex = nil
    }

    public mutating func shuffleUpNext() {
        guard let current = currentIndex, current + 1 < items.count else { return }
        let upcoming = items[(current + 1)...].shuffled()
        items.replaceSubrange((current + 1)..., with: upcoming)
    }

    public mutating func clearUpNext() {
        guard let current = currentIndex, current + 1 < items.count else { return }
        items.removeSubrange((current + 1)...)
    }

    public mutating func restoreUpcoming(with upcomingItems: [QueueItem]) {
        guard let current = currentIndex, items.indices.contains(current) else {
            items = upcomingItems
            currentIndex = items.isEmpty ? nil : 0
            return
        }
        let prefix = Array(items[...current])
        items = prefix + upcomingItems
    }

    public mutating func replaceUpcoming(with tracks: [Track], djOwned: Bool = false) {
        guard let current = currentIndex, items.indices.contains(current) else {
            replaceQueue(with: tracks, startingAt: 0, djOwned: djOwned)
            return
        }
        let prefix = Array(items[...current])
        items = prefix + tracks.map { QueueItem(track: $0, isDJOwned: djOwned) }
    }

    public mutating func insertNext(_ tracks: [Track], djOwned: Bool = false) {
        guard !tracks.isEmpty else { return }
        guard let current = currentIndex, items.indices.contains(current) else {
            replaceQueue(with: tracks, startingAt: 0, djOwned: djOwned)
            return
        }
        items.insert(contentsOf: tracks.map { QueueItem(track: $0, isDJOwned: djOwned) }, at: current + 1)
    }

    public mutating func insert(_ tracks: [Track], afterTrackID: String?, djOwned: Bool = false) {
        guard !tracks.isEmpty else { return }
        guard let current = currentIndex, items.indices.contains(current) else {
            replaceQueue(with: tracks, startingAt: 0, djOwned: djOwned)
            return
        }
        var idsToDedupe = Set(tracks.map(\.id))
        if let afterTrackID {
            idsToDedupe.remove(afterTrackID)
        }
        if current + 1 < items.count {
            let prefix = Array(items[...current])
            let remaining = items[(current + 1)...].filter { !idsToDedupe.contains($0.track.id) }
            items = prefix + remaining
        }
        let newItems = tracks.map { QueueItem(track: $0, isDJOwned: djOwned) }
        if let afterTrackID,
           let anchorIndex = items[current...].firstIndex(where: { $0.track.id == afterTrackID }) {
            items.insert(contentsOf: newItems, at: anchorIndex + 1)
        } else {
            items.insert(contentsOf: newItems, at: current + 1)
        }
    }

    public mutating func removeUpcoming(trackIDs: Set<String>) {
        guard !trackIDs.isEmpty, let current = currentIndex, current + 1 < items.count else { return }
        let prefix = Array(items[...current])
        let remaining = items[(current + 1)...].filter { !trackIDs.contains($0.track.id) }
        items = prefix + remaining
    }

    /// Reorders the immediate `upNext` prefix (`reorderedTracks.count` items) while preserving `QueueItem` identities.
    @discardableResult
    public mutating func reorderUpcomingPrefix(matching reorderedTracks: [Track]) -> Bool {
        guard let current = currentIndex,
              !reorderedTracks.isEmpty,
              current + reorderedTracks.count < items.count else {
            return false
        }
        let start = current + 1
        let end = start + reorderedTracks.count
        let slice = items[start..<end]
        let existingIDs = slice.map(\.track.id)
        let targetIDs = reorderedTracks.map(\.id)
        guard existingIDs != targetIDs, existingIDs.sorted() == targetIDs.sorted() else {
            return false
        }
        var pool: [String: [QueueItem]] = [:]
        for item in slice {
            pool[item.track.id, default: []].append(item)
        }
        var replacement: [QueueItem] = []
        replacement.reserveCapacity(reorderedTracks.count)
        for track in reorderedTracks {
            guard var bucket = pool[track.id], !bucket.isEmpty else { return false }
            replacement.append(bucket.removeFirst())
            pool[track.id] = bucket
        }
        items.replaceSubrange(start..<end, with: replacement)
        return true
    }
}
