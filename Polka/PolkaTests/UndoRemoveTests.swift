import Combine
import Foundation
import Testing
@testable import Polka

/// Undo after Remove: the store keeps removed items for a few seconds, puts them back
/// where they were, and holds on to what they use on disk meanwhile.
@MainActor
struct UndoRemoveTests {
    private func files(_ names: String...) -> [ShelfItem.Draft] {
        names.map { ShelfItem.Draft(fileURL: URL(fileURLWithPath: "/tmp/\($0)")) }
    }

    private func titles(_ items: [ShelfItem]) -> String {
        items.map(\.title).joined(separator: " ")
    }

    private func id(_ title: String, in store: ShelfStore) -> ShelfItem.ID {
        store.items.first { $0.title == title }!.id
    }

    @Test func undoPutsRemovedItemsBackWhereTheyWere() {
        let store = ShelfStore()
        store.add(files("e", "d", "c", "b", "a"))
        #expect(titles(store.items) == "e d c b a")

        store.removeUndoably(ids: [id("d", in: store), id("a", in: store)])
        #expect(titles(store.items) == "e c b")

        let back = store.undoRemoval()

        #expect(back.count == 2)
        #expect(titles(store.items) == "e d c b a")
        #expect(store.lastRemoval == nil)
    }

    @Test func undoKeepsWhatWasAddedMeanwhile() {
        let store = ShelfStore()
        store.add(files("b", "a"))
        store.removeUndoably(ids: [id("a", in: store)])
        store.add(files("new"))

        store.undoRemoval()

        #expect(titles(store.items) == "new b a")
    }

    @Test func anItemAddedAgainMeanwhileIsNotDoubled() {
        let store = ShelfStore()
        store.add(files("b", "a"))
        store.removeUndoably(ids: [id("a", in: store)])
        store.add(files("a"))

        #expect(store.undoRemoval().isEmpty)
        #expect(titles(store.items) == "a b")
    }

    @Test func aRemovedFolderGetsItsTilesAndTheirPinsBack() {
        let store = ShelfStore()
        store.add(files("c"))
        let work = store.createFolder().id
        store.add(files("a", "b"), in: work)
        store.pin(id: id("a", in: store))
        let before = store.items

        store.removeUndoably(ids: [work])
        #expect(store.folder(work) == nil)

        store.undoRemoval()

        #expect(store.items == before)
        #expect(titles(store.items(in: work)) == "a b")
        #expect(store.items.first { $0.title == "a" }?.isPinned == true)
    }

    @Test func tilesOfOneRemoveLeavingApartAreUndoneTogether() {
        let store = ShelfStore()
        store.add(files("c", "b", "a"))
        store.removeUndoably(ids: [id("a", in: store)])
        store.removeUndoably(ids: [id("c", in: store)], joiningLast: true)

        store.undoRemoval()

        #expect(titles(store.items) == "c b a")
    }

    @Test func aNewRemoveReplacesTheOneThatCouldBeUndone() {
        let store = ShelfStore()
        store.add(files("c", "b", "a"))
        store.removeUndoably(ids: [id("a", in: store)])
        store.removeUndoably(ids: [id("c", in: store)])

        store.undoRemoval()

        #expect(titles(store.items) == "c b")
    }

    @Test func removedItemsStayInUseUntilUndoIsNoLongerPossible() {
        let store = ShelfStore()
        store.add(files("b", "a"))
        var inUse: [String] = []
        let watcher = store.itemsInUse.sink { inUse = $0.map(\.title).sorted() }
        defer { watcher.cancel() }

        store.removeUndoably(ids: [id("a", in: store)])
        #expect(inUse == ["a", "b"])

        store.forgetRemoval()
        #expect(inUse == ["b"])
        #expect(store.undoRemoval().isEmpty)
    }
}
