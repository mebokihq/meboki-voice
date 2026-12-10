// Adapted from mebokihq/meboki (App/Sources/Meboki/SingleInstance.swift).
import AppKit

/// Only one Meboki Voice runs at a time; the copy launched last takes over (a new version dragged over the
/// running one and opened would otherwise run beside it, and both would listen for the key).
///
/// Runs only in the bundled app: a bare debug binary has no bundle ID and never quits the installed app.
enum SingleInstance {
    @MainActor
    static func takeOver(timeout: TimeInterval = 5) {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != me && $0.processIdentifier > 0 }
        guard !others.isEmpty else { return }
        let pids = others.map(\.processIdentifier)
        Log.write("launch: another copy is running (pid \(pids.map(String.init).joined(separator: ", "))); asking it to quit")
        for app in others { app.terminate() }
        let deadline = Date().addingTimeInterval(timeout)
        while pids.contains(where: isAlive), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        for pid in pids where isAlive(pid) { kill(pid, SIGKILL) }
    }

    private static func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
