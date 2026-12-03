import Foundation
import Testing
@testable import SecondChanceKit

@Suite("Telling a frozen game")
struct FreezeJudgeTests {
    private func reading(_ lastFrame: TimeInterval, _ frames: UInt64 = 1) -> FrameClock.Reading {
        FrameClock.Reading(lastFrame: lastFrame, frames: frames)
    }

    @Test("Frames stopping while the game is in view is a freeze, after the quiet")
    func framesStopInView() {
        var judge = FreezeJudge(quietAfter: 15)
        #expect(judge.tick(now: 100, reading: reading(100), inView: true, heavyLoad: false) == nil)
        #expect(judge.tick(now: 114, reading: reading(100), inView: true, heavyLoad: false) == nil)
        #expect(judge.tick(now: 115, reading: reading(100), inView: true, heavyLoad: false) == .froze(quietFor: 15))
        #expect(judge.isFrozen)
        // Said once.
        #expect(judge.tick(now: 116, reading: reading(100), inView: true, heavyLoad: false) == nil)
        #expect(judge.frozenFor(at: 130) == 30)
    }

    @Test("A frame coming again ends the freeze, wherever the game is")
    func framesAgain() {
        var judge = FreezeJudge(quietAfter: 15)
        _ = judge.tick(now: 100, reading: reading(100), inView: true, heavyLoad: false)
        #expect(judge.tick(now: 120, reading: reading(100), inView: true, heavyLoad: false) == .froze(quietFor: 20))
        // The notice took it out of view: still frozen, and nothing more said.
        #expect(judge.tick(now: 125, reading: reading(100), inView: false, heavyLoad: false) == nil)
        #expect(judge.isFrozen)
        #expect(judge.tick(now: 130, reading: reading(129.5, 2), inView: false, heavyLoad: false) == .resumed(frozenFor: 30))
        #expect(!judge.isFrozen)
    }

    @Test("Out of view, minimised or behind another app, no frames are expected")
    func outOfView() {
        var judge = FreezeJudge(quietAfter: 15)
        _ = judge.tick(now: 100, reading: reading(100), inView: true, heavyLoad: false)
        for now in stride(from: 101.0, through: 200, by: 1) {
            #expect(judge.tick(now: now, reading: reading(100), inView: false, heavyLoad: false) == nil)
        }
        // Back in view: the quiet counts from now, not from the last frame.
        #expect(judge.tick(now: 201, reading: reading(100), inView: true, heavyLoad: false) == nil)
        #expect(judge.tick(now: 215, reading: reading(100), inView: true, heavyLoad: false) == nil)
        #expect(judge.tick(now: 216, reading: reading(100), inView: true, heavyLoad: false) == .froze(quietFor: 15))
    }

    @Test("A moment out of view starts the quiet afresh")
    func aBreakInView() {
        var judge = FreezeJudge(quietAfter: 15)
        _ = judge.tick(now: 100, reading: reading(100), inView: true, heavyLoad: false)
        _ = judge.tick(now: 110, reading: reading(100), inView: false, heavyLoad: false)
        #expect(judge.tick(now: 111, reading: reading(100), inView: true, heavyLoad: false) == nil)
        #expect(judge.tick(now: 125, reading: reading(100), inView: true, heavyLoad: false) == nil)
        #expect(judge.tick(now: 126, reading: reading(100), inView: true, heavyLoad: false) == .froze(quietFor: 15))
    }

    @Test("Frames that keep coming are no freeze")
    func steadyFrames() {
        var judge = FreezeJudge(quietAfter: 15)
        for now in stride(from: 100.0, through: 400, by: 1) {
            #expect(judge.tick(now: now, reading: reading(now - 0.4), inView: true, heavyLoad: false) == nil)
        }
        #expect(!judge.needsLoad)
    }

    @Test("Before the first frame there is nothing to judge: the launch's own watch has it")
    func noFrameYet() {
        var judge = FreezeJudge(quietAfter: 15)
        for now in stride(from: 100.0, through: 200, by: 1) {
            #expect(judge.tick(now: now, reading: nil, inView: true, heavyLoad: false) == nil)
        }
        // A first frame then counts from itself.
        #expect(judge.tick(now: 201, reading: reading(201), inView: true, heavyLoad: false) == nil)
        #expect(judge.tick(now: 216, reading: reading(201), inView: true, heavyLoad: false) == .froze(quietFor: 15))
    }

    @Test("A heavily loaded Mac, or one whose load isn't known yet, gets the loading window's longer wait")
    func underLoad() {
        var judge = FreezeJudge(quietAfter: 15, heavyLoadFactor: 3)
        _ = judge.tick(now: 100, reading: reading(100), inView: true, heavyLoad: nil)
        #expect(!judge.needsLoad)
        #expect(judge.tick(now: 115, reading: reading(100), inView: true, heavyLoad: nil) == nil)
        // Past the usual quiet, the load decides: the watch reads it.
        #expect(judge.needsLoad)
        #expect(judge.tick(now: 130, reading: reading(100), inView: true, heavyLoad: true) == nil)
        #expect(judge.tick(now: 145, reading: reading(100), inView: true, heavyLoad: true) == .froze(quietFor: 45))
        #expect(!judge.needsLoad)

        var light = FreezeJudge(quietAfter: 15, heavyLoadFactor: 3)
        _ = light.tick(now: 100, reading: reading(100), inView: true, heavyLoad: nil)
        _ = light.tick(now: 115, reading: reading(100), inView: true, heavyLoad: nil)
        // Known light now: frozen at the next tick.
        #expect(light.tick(now: 116, reading: reading(100), inView: true, heavyLoad: false) == .froze(quietFor: 16))
    }
}

@Suite("The frame clock")
struct FrameClockTests {
    private func record(_ nanoseconds: UInt64, _ frames: UInt64, thread: UInt64? = nil) -> Data {
        var data = Data()
        for word in [nanoseconds, frames] + (thread.map { [$0] } ?? []) {
            for byte in 0..<8 { data.append(UInt8((word >> (8 * UInt64(byte))) & 0xff)) }
        }
        return data
    }

    @Test("The helper's record reads back as seconds of uptime and a count")
    func decodes() {
        #expect(FrameClock.decode(record(12_500_000_000, 42)) == FrameClock.Reading(lastFrame: 12.5, frames: 42))
        #expect(FrameClock.decode(record(12_500_000_000, 42, thread: 0x1234)) == FrameClock.Reading(lastFrame: 12.5, frames: 42, thread: 0x1234))
        #expect(FrameClock.decode(record(0, 0)) == nil)
        #expect(FrameClock.decode(Data([1, 2, 3])) == nil)
    }

    @Test("The file is read as the helper writes it, at its start")
    func readsTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("frame-clock-\(UUID().uuidString)")
        let clock = FrameClock(url: url)
        defer { clock.remove() }
        #expect(clock.read() == nil)
        try record(3_000_000_000, 7).write(to: url)
        #expect(clock.read() == FrameClock.Reading(lastFrame: 3, frames: 7))
        #expect(FrameClock.now() > 0)
    }
}

@Suite("Run markers")
struct RunMarkerTests {
    private let boot = BootIdentity(session: "B4F6D952-CB72-4D9A-BA87-F889D9662267", time: Date(timeIntervalSince1970: 1_796_279_908))

    private func marker(canReport: Bool = true, reported: Bool = false) -> RunMarker {
        var marker = RunMarker(pid: 4242, processStarted: Date(timeIntervalSince1970: 1_796_300_000), boot: boot,
                               started: Date(timeIntervalSince1970: 1_796_300_001), game: "key-fairy", canReport: canReport)
        marker.reported = reported
        return marker
    }

    private let notRunning: (Int32, Date) -> Bool = { _, _ in false }
    private let noCrash: (Int32, Date) -> URL? = { _, _ in nil }

    @Test("A run killed in this boot was killed")
    func killed() {
        #expect(marker().verdict(in: boot, isRunning: notRunning, crashReport: noCrash) == .killed)
    }

    @Test("A run from another boot ended with the Mac, not with anything of ours")
    func earlierBoot() {
        let restarted = BootIdentity(session: "0C7A6E8C-1111-4D9A-BA87-F889D9662267", time: boot.time.addingTimeInterval(86_400))
        #expect(marker().verdict(in: restarted, isRunning: notRunning, crashReport: noCrash) == .earlierBoot)
        // Without the session's UUID, by the boot's time, which corrections move only a little.
        let noUUID = BootIdentity(session: nil, time: boot.time)
        #expect(BootIdentity(session: nil, time: boot.time.addingTimeInterval(0.8)).isSame(as: noUUID))
        #expect(!BootIdentity(session: nil, time: boot.time.addingTimeInterval(90)).isSame(as: noUUID))
    }

    @Test("A run still going, one that crashed, one already reported and one that couldn't report aren't reported")
    func notReported() {
        #expect(marker().verdict(in: boot, isRunning: { pid, _ in pid == 4242 }, crashReport: noCrash) == .running)
        let ips = URL(fileURLWithPath: "/tmp/WrappTemplate-2026-12-04-120000.ips")
        #expect(marker().verdict(in: boot, isRunning: notRunning, crashReport: { _, _ in ips }) == .crashed(ips))
        #expect(marker(reported: true).verdict(in: boot, isRunning: notRunning, crashReport: noCrash) == .alreadyReported)
        #expect(marker(canReport: false).verdict(in: boot, isRunning: notRunning, crashReport: noCrash) == .couldNotReport)
    }

    @Test("This process is running, as the kernel says, and this boot is itself")
    func theKernelsView() throws {
        let started = try #require(RunMarker.startTime(of: getpid()))
        #expect(RunMarker.isRunning(getpid(), started: started))
        #expect(!RunMarker.isRunning(getpid(), started: started.addingTimeInterval(-3600)))
        let current = BootIdentity.current()
        #expect(current.session != nil)
        #expect(current.isSame(as: .current()))
    }

    @Test("A marker is written, kept up to date, found by the next run and removed")
    func roundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("run-markers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = RunMarkerFile(marker(), in: directory)
        file.update {
            $0.state = .frozen
            $0.frozenSince = Date(timeIntervalSince1970: 1_796_300_100)
            $0.diagnostics = "/tmp/diagnostics/key-fairy-frozen"
        }
        let left = RunMarkerFile.leftovers(in: directory)
        #expect(left.count == 1)
        #expect(left.first?.marker == file.current)
        #expect(left.first?.marker.state == .frozen)
        // This process's own isn't a leftover.
        #expect(RunMarkerFile.leftovers(in: directory, excluding: 4242).isEmpty)
        file.remove()
        #expect(RunMarkerFile.leftovers(in: directory).isEmpty)
    }

    @Test("A crash report is told by the process it names")
    func crashReportOfAPid() {
        let head = "{\"app_name\":\"WrappTemplate\"}\n{\n  \"uptime\" : 24000,\n  \"pid\" : 4242,\n"
        #expect(CrashMarker.crashReport(head, isOf: 4242))
        #expect(!CrashMarker.crashReport(head, isOf: 424))
        #expect(!CrashMarker.crashReport(head, isOf: 42_421))
    }
}

@Suite("Game controllers")
struct GameControllersTests {
    @Test("A report names a controller by its ids and how it's connected, never its name")
    func reportWords() {
        let pad = GameControllers.Controller(name: "Nancy's Controller", vendorID: 0x054c, productID: 0x0ce6, transport: "Bluetooth")
        let usb = GameControllers.Controller(name: "", vendorID: 0x045e, productID: 0x0b12, transport: "USB")
        #expect(pad.reportDescription == "054c:0ce6 bluetooth")
        #expect(GameControllers.reportTag([pad, usb]) == "045e:0b12 usb, 054c:0ce6 bluetooth")
        #expect(GameControllers.reportTag([]) == "none")
        #expect(!GameControllers.reportTag([pad]).contains("Nancy"))
        #expect(GameControllers.Controller(name: "x", vendorID: 1, productID: 2, transport: "Bluetooth Low Energy").transportWord == "bluetooth-le")
        #expect(pad.logDescription == "Nancy's Controller (054c:0ce6, Bluetooth)")
    }
}
