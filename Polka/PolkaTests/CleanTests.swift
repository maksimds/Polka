import Testing
@testable import Polka

/// The shelf turning into Clean (FR-29, `CleanPRD.md`) and back.
@MainActor
struct CleanScreenTests {
    private func openModel() -> NotchViewModel {
        let model = NotchViewModel(store: ShelfStore(), moveSettleDelay: .zero)
        model.state = .expanded
        return model
    }

    @Test func theBroomTurnsTheOpenShelfIntoTidyUpFirst() {
        let model = openModel()
        model.openClean()
        #expect(model.cleanTab == .tidyUp)
        #expect(model.isCleanShown)
    }

    @Test func itOnlyOpensFromTheOpenShelf() {
        let model = NotchViewModel(store: ShelfStore(), moveSettleDelay: .zero)
        for state in [NotchState.collapsed, .dropReady, .addingLink] {
            model.state = state
            model.openClean()
            #expect(model.cleanTab == nil, "\(state)")
        }
    }

    @Test func theReturnArrowGoesBackToTheShelf() {
        let model = openModel()
        model.openClean()
        model.closeClean()
        #expect(model.cleanTab == nil)
        #expect(model.state == .expanded)
    }

    /// Clean acts like the shelf: the next hover opens the shelf, not Clean.
    @Test func closingThePanelGoesBackToTheShelf() {
        let model = openModel()
        model.openClean()
        model.state = .collapsed
        model.state = .expanded
        #expect(model.cleanTab == nil)
    }

    /// A drag from another app lands on the shelf, so the shelf is what shows after.
    @Test func aDragFromAnotherAppGoesBackToTheShelf() {
        let model = openModel()
        model.openClean()
        model.state = .dropReady
        #expect(model.cleanTab == nil)
    }

    @Test func itOpensAgainOnThePartShownLast() {
        let model = openModel()
        model.openClean()
        model.chooseCleanTab(.explorer)
        #expect(model.cleanTab == .explorer)
        model.closeClean()
        model.openClean()
        #expect(model.cleanTab == .explorer)
    }

    @Test func choosingAPartDoesNothingOnTheShelf() {
        let model = openModel()
        model.chooseCleanTab(.explorer)
        #expect(model.cleanTab == nil)
    }

    @Test func nothingOnTheShelfStaysSelected() {
        let store = ShelfStore()
        let model = NotchViewModel(store: store, moveSettleDelay: .zero)
        model.state = .expanded
        let added = store.add([ShelfItem.Draft(text: "Hello")], in: nil).added
        model.click(added[0].id, .only)
        #expect(!model.selection.isEmpty)
        model.openClean()
        #expect(model.selection.isEmpty)
    }
}
