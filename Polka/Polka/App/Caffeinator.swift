import Combine
import Foundation

/// The header's coffee cup (FR-28): keeps the display awake by running macOS's own
/// `caffeinate -d` while it's on, and stops it when it's turned off or Polka quits.
///
/// `-w` with Polka's process ID makes caffeinate end by itself once Polka is gone,
/// even after a crash, so it can never keep the Mac awake with no cup to turn it off.
/// It's off at every launch; nothing is stored.
@MainActor
final class Caffeinator: ObservableObject {
    @Published private(set) var isOn = false

    private let executable: URL
    private let arguments: [String]
    private var process: Process?

    /// The process running while it's on, for tests.
    var runningProcess: Process? { process }

    init(executable: URL = URL(fileURLWithPath: "/usr/bin/caffeinate"),
         arguments: [String] = ["-d", "-w", String(ProcessInfo.processInfo.processIdentifier)]) {
        self.executable = executable
        self.arguments = arguments
    }

    func toggle() {
        isOn ? stop() : start()
    }

    func start() {
        guard process == nil else { return }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        // Ended by anyone else (`killall caffeinate`, say): the cup goes back to clear.
        process.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                guard let self, self.process === ended else { return }
                self.process = nil
                self.isOn = false
                Log.app.info("caffeinate ended by itself, status \(ended.terminationStatus, privacy: .public)")
            }
        }
        do {
            try process.run()
        } catch {
            Log.app.error("Couldn't start caffeinate: \(error.logCode, privacy: .public)")
            return
        }
        self.process = process
        isOn = true
        Log.app.info("caffeinate started")
    }

    func stop() {
        guard let process else { return }
        self.process = nil
        isOn = false
        if process.isRunning {
            process.terminate()
        }
        Log.app.info("caffeinate stopped")
    }
}
