import Foundation

/// sc's own binary, staged where a runtime copy runs it from: `sc runtime
/// prepare` copies it to `.sc/sc` in the checkout, which the `./sc` script
/// runs in a copy with no `Tools/sc` to build (`Repo.isRuntimeCopy`).
enum RuntimeCopy {
    /// Copy this sc's binary to `folder/sc`, keeping its modification time.
    /// Copied whole, never linked, so
    /// rebuilding sc here never changes it under a copy's run. The copy's URL.
    @discardableResult
    static func stageExecutable(into folder: URL) throws -> URL {
        let executable = try ownExecutable()
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let binary = folder.appendingPathComponent("sc")
        let fresh = folder.appendingPathComponent("sc.new.\(getpid())")
        try? fm.removeItem(at: fresh)
        try fm.copyItem(at: executable, to: fresh)
        if let modified = try fm.attributesOfItem(atPath: executable.path)[.modificationDate] {
            try fm.setAttributes([.modificationDate: modified], ofItemAtPath: fresh.path)
        }
        // Renamed into place, so a run already using the old one keeps it.
        guard rename(fresh.path, binary.path) == 0 else {
            throw SCError("Couldn't put sc's binary at \(binary.path): \(String(cString: strerror(errno))).")
        }
        return binary
    }

    /// sc's own binary, which a copy runs.
    static func ownExecutable() throws -> URL {
        guard let executable = Bundle.main.executablePath else {
            throw SCError("Couldn't find sc's own executable to stage.")
        }
        return URL(fileURLWithPath: executable)
    }
}
