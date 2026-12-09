import CoreGraphics
import Foundation
import Testing
@testable import Polka

/// The bar on a screen without a notch, moved with Command held (FR-32): where it sits,
/// where it snaps, which way its shelf opens, and how it's remembered.
struct PillPlacementTests {
    /// A 1440 × 900 screen with a 24 pt menu bar and no Dock.
    private let layout = PillLayout(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                    visible: CGRect(x: 0, y: 0, width: 1440, height: 876),
                                    thickness: 24)
    private let shelf = CGSize(width: 520, height: 270)

    @Test func theStandardPlaceIsTheMiddleOfTheMenuBar() {
        let pill = layout.pillRect(for: .standard)
        #expect(pill == CGRect(x: 640, y: 876, width: 160, height: 24))
        let open = layout.openRect(size: shelf, for: .standard)
        #expect(open.rect == CGRect(x: 460, y: 630, width: 520, height: 270))
        #expect(!open.opensUpward)
    }

    @Test func aPillAgainstASideStandsUprightAndItsShelfIsFlushWithIt() {
        let left = PillPlacement(edge: .left, x: 0, y: 0.5)
        let pill = layout.pillRect(for: left)
        #expect(pill.width == 24 && pill.height == 160)
        #expect(pill.minX == 0 && pill.midY == 450)
        let open = layout.openRect(size: shelf, for: left).rect
        #expect(open.minX == 0 && open.midY == 450)

        let right = PillPlacement(edge: .right, x: 1, y: 0.5)
        #expect(layout.pillRect(for: right).maxX == 1440)
        #expect(layout.openRect(size: shelf, for: right).rect.maxX == 1440)
    }

    @Test func aShelfNearACornerStaysOnTheScreen() {
        // A pill high on the left side: its shelf can't be centered on it.
        let high = PillPlacement(edge: .left, x: 0, y: 0.05)
        let open = layout.openRect(size: shelf, for: high).rect
        #expect(open.maxY <= 876 - PillLayout.earRoom)
        // A pill at the left end of the menu bar.
        let corner = PillPlacement(edge: .top, x: 0, y: 0)
        #expect(layout.pillRect(for: corner).minX >= 0)
        #expect(layout.openRect(size: shelf, for: corner).rect.minX >= PillLayout.earRoom)
    }

    @Test func aFloatingPillOpensDownUnlessThereIsNoRoom() {
        let middle = PillPlacement(edge: .floating, x: 0.5, y: 0.5)
        let pill = layout.pillRect(for: middle)
        let down = layout.openRect(size: shelf, for: middle)
        #expect(!down.opensUpward)
        #expect(down.rect.maxY == pill.maxY)

        let low = PillPlacement(edge: .floating, x: 0.5, y: 0.9)
        let lowPill = layout.pillRect(for: low)
        let up = layout.openRect(size: shelf, for: low)
        #expect(up.opensUpward)
        #expect(up.rect.minY == lowPill.minY)
    }

    @Test func thePointerNearAnEdgeSnapsThePillOntoIt() {
        #expect(layout.placement(forCenter: CGPoint(x: 700, y: 880), pointer: CGPoint(x: 700, y: 880)).edge == .top)
        #expect(layout.placement(forCenter: CGPoint(x: 20, y: 400), pointer: CGPoint(x: 20, y: 400)).edge == .left)
        #expect(layout.placement(forCenter: CGPoint(x: 1430, y: 400), pointer: CGPoint(x: 1430, y: 400)).edge == .right)
        #expect(layout.placement(forCenter: CGPoint(x: 700, y: 400), pointer: CGPoint(x: 700, y: 400)).edge == .floating)
        // Never the bottom, where the Dock is.
        #expect(layout.placement(forCenter: CGPoint(x: 700, y: 5), pointer: CGPoint(x: 700, y: 5)).edge == .floating)
    }

    @Test func thePointerDecidesTheEdgeNotThePillsMiddle() {
        // Picked up by its left end, the pill's middle is 70 pt right of the pointer,
        // which can't go past the screen's left edge to bring the middle there.
        let placement = layout.placement(forCenter: CGPoint(x: 72, y: 400), pointer: CGPoint(x: 2, y: 400))
        #expect(placement.edge == .left)
    }

    @Test func aPlacementIsKeptPerDisplayAndResetPutsEveryOneBack() throws {
        let suite = "PolkaTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ShelfSettings(defaults: defaults)

        #expect(settings.pillPlacement(forDisplay: "A") == .standard)
        #expect(!settings.hasMovedPill)
        let left = PillPlacement(edge: .left, x: 0, y: 0.3)
        settings.setPillPlacement(left, forDisplay: "A")
        #expect(settings.pillPlacement(forDisplay: "A") == left)
        #expect(settings.pillPlacement(forDisplay: "B") == .standard)
        #expect(settings.hasMovedPill)

        // Put back in the standard place by hand, nothing is kept for it.
        settings.setPillPlacement(.standard, forDisplay: "A")
        #expect(!settings.hasMovedPill)

        settings.setPillPlacement(left, forDisplay: "B")
        settings.resetPillPlacements()
        #expect(settings.pillPlacement(forDisplay: "B") == .standard)
        #expect(defaults.data(forKey: ShelfSettings.pillPlacementsKey) == nil)
    }

    @Test func aSidePillsHoverAreaReachesIntoTheScreen() {
        let pill = CGRect(x: 0, y: 400, width: 24, height: 160)
        let large = NotchGeometry.hoverRect(around: pill, area: .large, edge: .left)
        // 4 pt past the screen's edge, "below" (12) into the screen, "side" (32) along it.
        #expect(large == CGRect(x: -4, y: 368, width: 40, height: 224))
    }
}
