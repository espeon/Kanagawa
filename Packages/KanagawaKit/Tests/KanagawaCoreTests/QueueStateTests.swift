import Foundation
import Testing
@testable import KanagawaCore

private func makeTrack(_ id: String) -> Track {
    Track(id: id, title: "Title \(id)", artist: "Artist \(id)", duration: 180)
}

@Test func replaceQueueAndAdvanceThroughItems() {
    var queue = QueueState()
    queue.replaceQueue(with: [makeTrack("a"), makeTrack("b"), makeTrack("c")], startingAt: 1)

    #expect(queue.currentTrack?.id == "b")
    #expect(queue.upNext.map(\.track.id) == ["c"])

    let next = queue.advanceToNext()
    #expect(next?.track.id == "c")
    #expect(queue.currentTrack?.id == "c")

    let end = queue.advanceToNext()
    #expect(end == nil)
    #expect(queue.currentIndex == nil)
}

@Test func repeatModesControlAdvanceAndWrap() {
    var queue = QueueState()
    queue.replaceQueue(with: [makeTrack("a"), makeTrack("b")], startingAt: 1)
    queue.repeatMode = .one

    #expect(queue.advanceToNext(manual: false)?.track.id == "b")
    #expect(queue.advanceToNext(manual: true) == nil)

    queue.replaceQueue(with: [makeTrack("a"), makeTrack("b")], startingAt: 1)
    queue.repeatMode = .all
    #expect(queue.advanceToNext(manual: false)?.track.id == "a")
    #expect(queue.retreatToPrevious()?.track.id == "b")
}

@Test func enqueueNextAndMovePreserveCurrentTrack() {
    var queue = QueueState()
    queue.replaceQueue(with: [makeTrack("a"), makeTrack("b"), makeTrack("c")], startingAt: 0)
    queue.enqueueNext(makeTrack("x"))

    #expect(queue.items.map(\.track.id) == ["a", "x", "b", "c"])
    #expect(queue.currentTrack?.id == "a")

    queue.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
    #expect(queue.items.map(\.track.id) == ["x", "b", "a", "c"])
    #expect(queue.currentIndex == 2)
    #expect(queue.currentTrack?.id == "a")

    queue.remove(at: 0)
    #expect(queue.currentIndex == 1)
    #expect(queue.currentTrack?.id == "a")
}

@Test func shuffleAndClearUpNextPreserveCurrentTrackAndRepeatCycle() {
    var queue = QueueState()
    queue.replaceQueue(with: [makeTrack("0"), makeTrack("1"), makeTrack("2"), makeTrack("3"), makeTrack("4")], startingAt: 1)

    queue.shuffleUpNext()
    #expect(queue.currentIndex == 1)
    #expect(queue.currentTrack?.id == "1")
    #expect(queue.items[0].track.id == "0")
    #expect(Set(queue.upNext.map(\.track.id)) == ["2", "3", "4"])

    queue.clearUpNext()
    #expect(queue.currentTrack?.id == "1")
    #expect(queue.upNext.isEmpty)
    #expect(queue.items.map(\.track.id) == ["0", "1"])

    #expect(RepeatMode.off.next == .all)
    #expect(RepeatMode.all.next == .one)
    #expect(RepeatMode.one.next == .off)
}

@Test func reorderUpcomingPrefixReordersWindowAndPreservesItemIDs() {
    let a = makeTrack("a")
    let b = makeTrack("b")
    let c = makeTrack("c")
    let d = makeTrack("d")
    let e = makeTrack("e")

    var queue = QueueState()
    queue.replaceQueue(with: [a, b, c, d, e], startingAt: 0)
    let originalIDsByTrackID = Dictionary(uniqueKeysWithValues: queue.items.map { ($0.track.id, $0.id) })

    // Reorder first 3 upcoming tracks [b, c, d] -> [d, b, c], leaving tail [e] untouched.
    let didReorder = queue.reorderUpcomingPrefix(matching: [d, b, c])
    #expect(didReorder)
    #expect(queue.items.map(\.track.id) == ["a", "d", "b", "c", "e"])
    for item in queue.items {
        #expect(item.id == originalIDsByTrackID[item.track.id])
    }

    // Mismatched track IDs should fail without mutating the queue.
    let rejected = queue.reorderUpcomingPrefix(matching: [b, c, e])
    #expect(!rejected)
    #expect(queue.items.map(\.track.id) == ["a", "d", "b", "c", "e"])
}

@Test func enqueueNextAndAppendContentsOfPreserveOrderAndCurrentIndex() {
    var queue = QueueState()
    queue.replaceQueue(with: [makeTrack("a"), makeTrack("b"), makeTrack("c")], startingAt: 1)

    queue.enqueueNext(contentsOf: [makeTrack("x"), makeTrack("y")])
    #expect(queue.items.map(\.track.id) == ["a", "b", "x", "y", "c"])
    #expect(queue.currentIndex == 1)

    queue.append(contentsOf: [makeTrack("z1"), makeTrack("z2")])
    #expect(queue.items.map(\.track.id) == ["a", "b", "x", "y", "c", "z1", "z2"])
    #expect(queue.currentIndex == 1)

    var emptyQueue = QueueState()
    emptyQueue.append(contentsOf: [makeTrack("first"), makeTrack("second")])
    #expect(emptyQueue.items.map(\.track.id) == ["first", "second"])
    #expect(emptyQueue.currentIndex == 0)
}

@Test func queueOwnershipAndRestoreUpcomingPreserveUserQueuedItems() throws {
    let a = makeTrack("a")
    let b = makeTrack("b")
    let c = makeTrack("c")
    let d = makeTrack("d")

    // Legacy payloads missing `isDJOwned` should default to `false`.
    let legacyItem = QueueItem(track: a)
    #expect(!legacyItem.isDJOwned)
    let legacyData = #"{"id":"00000000-0000-0000-0000-000000000001","track":{"id":"a","title":"Title a","artist":"Artist a"}}"#.data(using: .utf8)!
    let decodedLegacy = try JSONDecoder().decode(QueueItem.self, from: legacyData)
    #expect(!decodedLegacy.isDJOwned)

    var queue = QueueState()
    queue.replaceQueue(with: [a, b, c], startingAt: 0, djOwned: true)
    #expect(queue.ownsAllUpcoming)
    #expect(!queue.hasUserQueuedUpcoming)

    queue.enqueueNext(d)
    #expect(!queue.ownsAllUpcoming)
    #expect(queue.hasUserQueuedUpcoming)
    #expect(queue.upNext.map(\.track.id) == ["d", "b", "c"])

    let snapshot = queue.upNext
    queue.replaceUpcoming(with: [c], djOwned: true)
    #expect(queue.ownsAllUpcoming)
    #expect(queue.upNext.map(\.track.id) == ["c"])

    queue.restoreUpcoming(with: snapshot)
    #expect(queue.currentTrack?.id == "a")
    #expect(queue.upNext.map(\.track.id) == ["d", "b", "c"])
    #expect(!queue.upNext[0].isDJOwned)
    #expect(queue.upNext[1].isDJOwned)
}

@Test func moveItemsByIDReordersQueueAndPreservesCurrentIndex() {
    let a = makeTrack("a")
    let b = makeTrack("b")
    let c = makeTrack("c")
    let d = makeTrack("d")

    var queue = QueueState()
    queue.replaceQueue(with: [a, b, c, d], startingAt: 1) // current = b
    let itemA = queue.items[0].id
    let itemC = queue.items[2].id
    let itemD = queue.items[3].id

    queue.moveItems(withIDs: [itemD], beforeTargetID: itemC)
    #expect(queue.items.map(\.track.id) == ["a", "b", "d", "c"])
    #expect(queue.currentTrack?.id == "b")

    queue.moveItems(withIDs: [itemA], beforeTargetID: nil)
    #expect(queue.items.map(\.track.id) == ["b", "d", "c", "a"])
    #expect(queue.currentTrack?.id == "b")
    #expect(queue.currentIndex == 0)
}
