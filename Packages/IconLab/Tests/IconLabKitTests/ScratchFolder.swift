import Foundation
import Testing

/// Removing a suite's scratch folder when it's done.
nonisolated enum ScratchFolder {
    /// Removes `folder`, trying again for a few seconds while it can't be: on CI's busy runners something of macOS's
    /// can briefly hold what a test just wrote (an `.icon`, an `.icns`, an app), and removing it then fails with
    /// "Operation not permitted" though every check passed. Still there after that, it's an issue naming what's left.
    static func remove(_ folder: URL) {
        let fm = FileManager.default
        let deadline = Date().addingTimeInterval(5)
        var lastError: Error?
        while Date() < deadline {
            do {
                try fm.removeItem(at: folder)
                return
            } catch {
                if !fm.fileExists(atPath: folder.path) { return }
                lastError = error
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        let left = (fm.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).sorted()
        Issue.record("couldn't remove \(folder.path): \(lastError.map { "\($0)" } ?? "unknown error"); left in it: \(left)")
    }
}
