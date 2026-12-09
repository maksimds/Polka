import Foundation
import Testing
@testable import Polka

/// Settings' "Show tooltips (hints)": on until turned off, and kept.
struct TooltipSettingTests {
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "PolkaTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    @Test func tooltipsShowUntilTurnedOff() throws {
        try withDefaults { defaults in
            #expect(ShelfSettings(defaults: defaults).showsTooltips)
        }
    }

    @Test func turningTooltipsOffIsKept() throws {
        try withDefaults { defaults in
            ShelfSettings(defaults: defaults).showsTooltips = false
            #expect(defaults.bool(forKey: ShelfSettings.showTooltipsKey) == false)
            #expect(!ShelfSettings(defaults: defaults).showsTooltips)
            ShelfSettings(defaults: defaults).showsTooltips = true
            #expect(ShelfSettings(defaults: defaults).showsTooltips)
        }
    }
}
