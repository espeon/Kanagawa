import Foundation

public struct QueueItem: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let track: Track

    public init(id: UUID = UUID(), track: Track) {
        self.id = id
        self.track = track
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

    public mutating func replaceQueue(with tracks: [Track], startingAt index: Int = 0) {
        items = tracks.map { QueueItem(track: $0) }
        if items.isEmpty {
            currentIndex = nil
        } else {
            currentIndex = min(max(index, 0), items.count - 1)
        }
    }

    public mutating func enqueueNext(_ track: Track) {
        let newItem = QueueItem(track: track)
        guard let currentIndex, items.indices.contains(currentIndex) else {
            items = [newItem]
            self.currentIndex = 0
            return
        }
        items.insert(newItem, at: currentIndex + 1)
    }

    public mutating func append(_ track: Track) {
        let newItem = QueueItem(track: track)
        items.append(newItem)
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
}
