import Foundation

/// SSH to a VM, and tar over it: tar keeps extended attributes, which hold
/// the code signatures of an app's non-Mach-O files, where rsync loses them.
struct VMShell {
    let name: String
    /// `user@ip`.
    let target: String
    let sshKey: String?

    struct Result {
        let status: Int32
        /// Standard output and error together.
        let output: String
    }

    /// For every ssh to the VM. A VM cloned from an image shares its host key
    /// with every other clone and gets a new address each boot, so
    /// known_hosts would only get in the way.
    var sshOptions: [String] {
        ["-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=15",
         "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "LogLevel=ERROR"]
            + (sshKey.map { ["-i", $0] } ?? [])
    }

    /// Run `command` in the VM through bash, whatever its login shell.
    @discardableResult
    func run(_ command: String, input: FileHandle? = nil) throws -> Result {
        let (status, output, error) = try ssh("/bin/bash -c " + Shell.quote(command), input: input)
        return Result(status: status, output: String(decoding: output + error, as: UTF8.self))
    }

    func check(_ command: String) throws {
        let result = try run(command)
        guard result.status == 0 else {
            throw RunInError("In VM \(name), `\(command)` failed (\(result.status)): \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    /// A file's contents, empty when it doesn't exist.
    func read(_ path: String) throws -> Data {
        try ssh("cat \(Shell.quotePath(path)) 2>/dev/null").output
    }

    func write(_ text: String, to path: String) throws {
        let pipe = Pipe()
        let writer = pipe.fileHandleForWriting
        DispatchQueue.global().async {
            writer.write(Data(text.utf8))
            try? writer.close()
        }
        let result = try run("cat > \(Shell.quotePath(path))", input: pipe.fileHandleForReading)
        guard result.status == 0 else {
            throw RunInError("Couldn't write \(path) in VM \(name): \(result.output)")
        }
    }

    /// Copy `item` (a file or folder) into the VM's folder `remoteDir`.
    func send(_ item: URL, to remoteDir: String) throws {
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-cf", "-", "-C", item.deletingLastPathComponent().path, item.lastPathComponent]
        let pipe = Pipe()
        tar.standardOutput = pipe
        tar.standardError = FileHandle.nullDevice
        try tar.run()
        let result = try run("tar -xf - -C \(Shell.quotePath(remoteDir))", input: pipe.fileHandleForReading)
        tar.waitUntilExit()
        guard tar.terminationStatus == 0, result.status == 0 else {
            let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw RunInError("Copying \(item.lastPathComponent) into VM \(name) failed: \(output)")
        }
    }

    /// Copy the VM's `remotePath` (a file or folder) into `localDir`.
    func receive(_ remotePath: String, into localDir: URL) throws {
        let parent = (remotePath as NSString).deletingLastPathComponent
        let item = (remotePath as NSString).lastPathComponent
        let archive = try ssh("tar -cf - -C \(Shell.quotePath(parent)) \(Shell.quote(item))")
        guard archive.status == 0 else {
            throw RunInError("Copying \(remotePath) out of VM \(name) failed")
        }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xf", "-", "-C", localDir.path]
        let pipe = Pipe()
        tar.standardInput = pipe
        tar.standardError = FileHandle.nullDevice
        try tar.run()
        pipe.fileHandleForWriting.write(archive.output)
        try pipe.fileHandleForWriting.close()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else {
            throw RunInError("Unpacking \(remotePath) from VM \(name) failed")
        }
    }

    /// Run a remote command line.
    private func ssh(_ command: String, input: FileHandle? = nil) throws -> (status: Int32, output: Data, error: Data) {
        let (status, output, error) = try Shell.collectData("/usr/bin/ssh", sshOptions + [target, command], input: input)
        return (status, output, error)
    }
}
