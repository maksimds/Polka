import Foundation
import Testing
@testable import Polka

/// The header's coffee cup (FR-28): `caffeinate -d` on and off.
@MainActor
struct CaffeinateTests {
    /// `sleep` stands in for caffeinate, so the tests don't keep the display awake.
    private func stand_in() -> Caffeinator {
        Caffeinator(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["60"])
    }

    /// Waits up to two seconds for `condition`, letting the main queue run meanwhile.
    private func wait(until condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func itRunsCaffeinateForTheDisplayTiedToPolka() {
        let caffeinator = Caffeinator()
        caffeinator.start()
        defer { caffeinator.stop() }
        let process = caffeinator.runningProcess
        #expect(process?.executableURL?.path == "/usr/bin/caffeinate")
        // -w: caffeinate ends by itself once Polka is gone, even after a crash.
        #expect(process?.arguments == ["-d", "-w", String(ProcessInfo.processInfo.processIdentifier)])
        #expect(process?.isRunning == true)
    }

    @Test func aClickTurnsItOnAndTheNextOneOff() async {
        let caffeinator = stand_in()
        #expect(!caffeinator.isOn)

        caffeinator.toggle()
        let process = caffeinator.runningProcess
        #expect(caffeinator.isOn)
        #expect(process?.isRunning == true)

        caffeinator.toggle()
        #expect(!caffeinator.isOn)
        #expect(caffeinator.runningProcess == nil)
        await wait { process?.isRunning != true }
        #expect(process?.isRunning == false)
    }

    @Test func startingTwiceRunsOneProcess() {
        let caffeinator = stand_in()
        caffeinator.start()
        let first = caffeinator.runningProcess
        caffeinator.start()
        #expect(caffeinator.runningProcess === first)
        caffeinator.stop()
    }

    @Test func caffeinateEndedFromOutsideTurnsTheCupOff() async {
        let caffeinator = stand_in()
        caffeinator.start()
        caffeinator.runningProcess?.terminate()
        await wait { !caffeinator.isOn }
        #expect(!caffeinator.isOn)
        #expect(caffeinator.runningProcess == nil)
    }

    @Test func turningItOffDoesNotLetTheOldProcessTurnANewOneOff() async {
        let caffeinator = stand_in()
        caffeinator.start()
        caffeinator.stop()
        caffeinator.start()
        // The first process's end arrives after the second has started.
        try? await Task.sleep(for: .milliseconds(200))
        #expect(caffeinator.isOn)
        caffeinator.stop()
    }

    @Test func aMissingProgramLeavesItOff() {
        let caffeinator = Caffeinator(executable: URL(fileURLWithPath: "/nonexistent/caffeinate"), arguments: [])
        caffeinator.start()
        #expect(!caffeinator.isOn)
        #expect(caffeinator.runningProcess == nil)
    }
}
