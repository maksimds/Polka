import Foundation
import Testing
@testable import Polka

/// Settings' "Show on all displays": on until turned off, and kept.
struct AllDisplaysSettingTests {
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "PolkaTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    @Test func polkaIsOnAllDisplaysUntilTurnedOff() throws {
        try withDefaults { defaults in
            #expect(ShelfSettings(defaults: defaults).showsOnAllDisplays)
        }
    }

    @Test func turningAllDisplaysOffIsKept() throws {
        try withDefaults { defaults in
            ShelfSettings(defaults: defaults).showsOnAllDisplays = false
            #expect(defaults.bool(forKey: ShelfSettings.showOnAllDisplaysKey) == false)
            #expect(!ShelfSettings(defaults: defaults).showsOnAllDisplays)
            ShelfSettings(defaults: defaults).showsOnAllDisplays = true
            #expect(ShelfSettings(defaults: defaults).showsOnAllDisplays)
        }
    }
}
