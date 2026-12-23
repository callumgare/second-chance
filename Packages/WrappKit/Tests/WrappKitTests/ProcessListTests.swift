//
//  ProcessListTests.swift
//  SecondChanceTests
//
//  Reading what's running from ps.

import Foundation
import Testing
@testable import ProcessKit
@testable import WindowsFormats
@testable import WrappFormat
@testable import WrappLogging

@Suite("Process list")
struct ProcessListTests {
    private let processes = ProcessList(psOutput: """
        1     0   0.0   1:00.00 2-00:00:00 /sbin/launchd
      300     1  12.5   0:01.50     01:30 /tmp/X.app/Contents/SharedSupport/wine/bin/wineserver
      301   300   2.0   0:00.20     01:29 C:\\windows\\system32\\explorer.exe
      302   301  45.0   1:02.50     01:00 C:\\Program Files (x86)\\Nancy Drew\\Game.exe
      400     1  99.0   0:10.00     00:05 /usr/bin/yes
    """)

    @Test("Every column is read, and a command keeps its spaces")
    func columns() throws {
        let game = try #require(processes.entries.first { $0.pid == 302 })
        #expect(game.parent == 301)
        #expect(game.cpuPercent == 45)
        #expect(abs(game.cpuSeconds - 62.5) < 0.001)
        #expect(game.elapsedSeconds == 60)
        #expect(game.command == #"C:\Program Files (x86)\Nancy Drew\Game.exe"#)
        #expect(game.name == "Game.exe")
        let launchd = try #require(processes.entries.first)
        #expect(launchd.elapsedSeconds == 172_800.0)
    }

    @Test("Wine's processes are told from the rest, and found by name")
    func wine() {
        #expect(processes.wine.map(\.pid) == [300, 301, 302])
        #expect(processes.named("game.EXE").map(\.pid) == [302])
        #expect(processes.named("steam.exe").isEmpty)
    }

    @Test("With a uid column, another user's processes are never this user's game or Wine")
    func otherUsers() throws {
        let me = getuid(), other = me + 1
        let list = ProcessList(psOutput: """
          300     1 \(me)  12.5   0:01.50     01:30 /tmp/X.app/Contents/SharedSupport/wine/bin/wineserver
          302   300 \(me)  45.0   1:02.50     01:00 C:\\Program Files (x86)\\Ski\\ski32.exe
          900     1 \(other)  50.0   0:30.00     00:40 /Users/Shared/Y.app/Contents/SharedSupport/wine/bin/wineserver
          902   900 \(other)  90.0   0:30.00     00:40 C:\\SkiFree\\ski32.exe
        """)
        let theirs = try #require(list.entries.first { $0.pid == 902 })
        #expect(theirs.uid == other)
        #expect(!theirs.isMine)
        #expect(theirs.command == #"C:\SkiFree\ski32.exe"#)
        #expect(list.named("SKI32.EXE").map(\.pid) == [302])
        #expect(list.wine.map(\.pid) == [300, 302])
        #expect(list.entries.count == 4)
    }

    @Test("Without a uid column, every process counts as this user's")
    func noUIDColumn() {
        #expect(processes.entries.allSatisfy { $0.uid == nil && $0.isMine })
    }

    @Test("A process descends from what started it, and what started that")
    func descends() {
        #expect(processes.descends(302, from: 300))
        #expect(processes.descends(300, from: 300))
        #expect(!processes.descends(400, from: 300))
    }

    // Read from the kernel, as while ps is held up: a real child, with the
    // argv[0] a Windows program under Wine shows.
    @Test("This user's processes are listed from the kernel, each with its parent and argv[0]")
    func listedFromTheKernel() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/bash")
        child.arguments = ["-c", #"exec -a 'C:\Program Files\Some Game\Game.exe' /bin/sleep 30"#]
        try child.run()
        defer { child.terminate() }
        let pid = child.processIdentifier
        var listed: ProcessList.Entry?
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            // bash replaces itself with sleep; until it has, argv[0] is bash's.
            let list = try #require(ProcessList.mine())
            #expect(list.onlyMine)
            let allMine = list.entries.allSatisfy(\.isMine)
            let hasLaunchd = list.entries.contains { $0.pid == 1 }
            #expect(allMine)
            #expect(!hasLaunchd)
            listed = list.entries.first { $0.pid == pid }
            if listed?.name == "Game.exe" { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let entry = try #require(listed)
        #expect(entry.command == #"C:\Program Files\Some Game\Game.exe"#)
        #expect(entry.isWine)
        #expect(entry.parent == getpid())
        #expect(entry.elapsedSeconds < 60)
    }

    @Test("A process's CPU time is read in seconds, whatever the timebase")
    func cpuTime() throws {
        var sum = 0.0
        for index in 0..<30_000_000 { sum += Double(index) * 0.5 }
        #expect(sum > 0)
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let expected = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        let read = try #require(ProcessList.cpuSeconds(of: getpid()))
        #expect(abs(read - expected) < max(0.2, expected * 0.1))
    }
    @Test("A listing from ps leaves no pipe open behind it")
    func listingClosesItsPipe() throws {
        // Each listing's pipe grows to 64 KB, and the Mac has 16 MB for every
        // pipe; left for the handle's freeing, polled listings held megabytes.
        // Other suites open pipes of their own meanwhile, so the margin is wide.
        let before = try #require(Self.openPipes())
        for _ in 0..<30 { _ = ProcessList.current() }
        let after = try #require(Self.openPipes())
        #expect(after - before < 10)
    }

    /// A program standing in for `ps` whose output doesn't end, like one the
    /// kernel holds up, which SIGKILL doesn't stop either: here a child of its
    /// own keeps the pipe open until `release` is made. It adds a line to
    /// `starts` each time it's run.
    private static func heldUpPS(in folder: URL) -> (lister: PSLister, starts: () -> Int, release: () throws -> Void) {
        let starts = folder.appendingPathComponent("starts"), release = folder.appendingPathComponent("release")
        let script = """
            echo x >> '\(starts.path)'
            [ -e '\(release.path)' ] && { echo '1 0 0 0.0 0:01.00 01:00 /sbin/launchd'; exit; }
            (n=0; until [ -e '\(release.path)' ] || [ $n -gt 600 ]; do sleep 0.05; n=$((n+1)); done) &
            wait
            """
        let lister = PSLister(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script],
                              timeLimit: .milliseconds(500), restTime: .zero)
        return (lister,
                { ((try? String(contentsOf: starts, encoding: .utf8)) ?? "").filter { $0 == "x" }.count },
                { try Data().write(to: release) })
    }

    @Test("While a ps given up on hasn't ended, no other is started; once it has, ps is used again")
    func heldUpPSIsLeftAlone() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("held-up-ps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (lister, starts, release) = Self.heldUpPS(in: folder)

        for _ in 0..<100 { #expect(lister.list() == nil) }
        #expect(starts() == 1)
        #expect(lister.stuck == 1)

        try release()
        let deadline = ContinuousClock.now + .seconds(30)
        while lister.stuck > 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(lister.stuck == 0)
        var list: ProcessList?
        while list == nil, ContinuousClock.now < deadline { list = lister.list() }
        #expect(list?.entries.first?.name == "launchd")
    }

    /// How many pipe ends this process has open.
    private static func openPipes() -> Int? {
        let pid = getpid()
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return nil }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / MemoryLayout<proc_fdinfo>.stride + 32)
        let filled = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return nil }
        return fds.prefix(Int(filled) / MemoryLayout<proc_fdinfo>.stride).filter { $0.proc_fdtype == PROX_FDTYPE_PIPE }.count
    }
}
