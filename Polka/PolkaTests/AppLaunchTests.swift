import AppKit
import Testing
@testable import Polka

@MainActor
struct AppLaunchTests {
    /// The unit tests run inside the app, which must not bring up the panel or its
    /// global mouse monitors while they do.
    @Test func unitTestsDoNotStartTheNotchPanel() {
        #expect(!NSApp.windows.contains { $0 is NotchPanel })
    }

    /// Polka has a Dock icon, so it runs as a regular app rather than a menu bar agent.
    @Test func polkaHasADockIcon() {
        #expect(NSApp.activationPolicy() == .regular)
    }

    /// Polka's menu bar shows while it's the active app, and its Polka menu offers
    /// Settings… with the usual Cmd-comma.
    @Test func thePolkaMenuOffersSettings() {
        let appMenu = NSApp.mainMenu?.items.first?.submenu
        let settings = appMenu?.items.first { $0.title == "Settings…" }
        #expect(settings?.keyEquivalent == ",")
        #expect(settings?.keyEquivalentModifierMask == .command)
        #expect(appMenu?.items.first?.title == "About Polka")
    }

    /// The Help menu opens Polka Help with Cmd-?, in place of SwiftUI's item that said
    /// help isn't available.
    @Test func theHelpMenuOpensPolkaHelp() {
        let titles = NSApp.helpMenu?.items.map(\.title) ?? []
        #expect(titles.contains("Polka Help"))
        #expect(titles.contains("Keyboard Shortcuts"))
        #expect(titles.contains("What's New in Polka"))
        #expect(titles.contains("Report an Issue"))
        let help = NSApp.helpMenu?.items.first { $0.title == "Polka Help" }
        #expect(help?.keyEquivalent == "?")
    }
}
