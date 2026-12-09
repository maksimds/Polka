import AppKit
import Testing
@testable import Polka

/// Settings opens clear of the open shelf, which floats above normal windows and would
/// otherwise cover its top: under it, or beside it when the pill was moved (FR-32).
@MainActor
struct SettingsPlacementTests {
    private var screen: NSScreen? { NSScreen.screens.first }
    /// A 1440 × 900 screen with a 24 pt menu bar.
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 876)

    @Test func theShelfLowersTheTopOfTheRoomForSettings() throws {
        let screen = try #require(screen)
        let visible = screen.visibleFrame
        let shelf = CGRect(x: visible.midX - 300, y: visible.maxY - 200, width: 600, height: 240)
        let area = SettingsWindowController.area(on: screen, avoiding: shelf)
        #expect(area.maxY == shelf.minY)
        #expect(area.minY == visible.minY)
        #expect(area.width == visible.width)
    }

    @Test func withoutTheShelfSettingsHasTheWholeScreen() throws {
        let screen = try #require(screen)
        #expect(SettingsWindowController.area(on: screen, avoiding: nil) == screen.visibleFrame)
    }

    @Test func aShelfInsideTheMenuBarChangesNothing() throws {
        // A shelf that ends inside the menu bar's strip leaves the room as it is.
        let screen = try #require(screen)
        let shelf = CGRect(x: 0, y: screen.visibleFrame.maxY + 1, width: 100, height: 10)
        #expect(SettingsWindowController.area(on: screen, avoiding: shelf) == screen.visibleFrame)
    }

    @Test func aShelfAgainstTheLeftSideLeavesTheRightForSettings() {
        let shelf = CGRect(x: 0, y: 300, width: 560, height: 350)
        let area = SettingsWindowController.area(in: visible, avoiding: shelf)
        #expect(area.minX == shelf.maxX)
        #expect(area.maxX == visible.maxX)
        #expect(area.height == visible.height)
    }

    @Test func aShelfAgainstTheRightSideLeavesTheLeftForSettings() {
        let shelf = CGRect(x: 1440 - 560, y: 300, width: 560, height: 350)
        let area = SettingsWindowController.area(in: visible, avoiding: shelf)
        #expect(area.minX == visible.minX)
        #expect(area.maxX == shelf.minX)
    }

    @Test func settingsGoesToTheBuiltInScreenWhenThereIsOne() {
        let builtIn = NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
        #expect(NotchGeometry.settingsScreen() == (builtIn ?? NSScreen.screens.first))
    }
}
