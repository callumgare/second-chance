import Foundation
@testable import ProcessKit
import Testing

@Suite("Disk images")
struct DiskImageTests {
    /// `hdiutil info -plist`'s shape: each attachment's image, owner and helper.
    static func info(_ images: [[String: Any]]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["images": images], format: .xml, options: 0)
    }

    @Test("A hung attach releases only this user's helpers for that image")
    func helpersOfImage() throws {
        let image = URL(fileURLWithPath: "/tmp/stuck.dmg")
        let plist = try Self.info([
            ["image-path": "/tmp/stuck.dmg", "owner-uid": 501, "hdid-pid": 10],
            ["image-path": "/tmp/stuck.dmg", "owner-uid": 502, "hdid-pid": 11],   // another user's
            ["image-path": "/tmp/other.dmg", "owner-uid": 501, "hdid-pid": 12],   // another image
            ["image-path": "/tmp/stuck.dmg", "owner-uid": 501],                    // no helper named
            ["image-path": "/tmp/stuck.dmg", "owner-uid": 501, "hdid-pid": 13,     // another build's, mounted
             "system-entities": [["dev-entry": "/dev/disk7", "mount-point": "/tmp/mounted"]]],
            ["image-path": "/tmp/stuck.dmg", "owner-uid": 501, "hdid-pid": 14,     // attached, nothing mounted
             "system-entities": [["dev-entry": "/dev/disk8"]]],
        ])
        #expect(DiskImage.helpers(of: image, infoPlist: plist, user: 501) == [10, 14])
        #expect(DiskImage.helpers(of: image, infoPlist: Data("not a plist".utf8), user: 501).isEmpty)
    }

    @Test("An attach hdiutil gave up on itself is told from one it turned down")
    func timedOutItself() {
        #expect(DiskImage.timedOutItself(ProcessOutput(status: 1, output: "", errorOutput: "hdiutil: attach failed - Operation timed out")))
        #expect(!DiskImage.timedOutItself(ProcessOutput(status: 1, output: "", errorOutput: "hdiutil: attach failed - image not recognized")))
        #expect(!DiskImage.timedOutItself(ProcessOutput(status: 0, output: "/dev/disk4\t/Volumes/X", errorOutput: "")))
    }
    @Test("A mounted image whose helper is gone, and a disk the disk service never took in, are stuck; nothing else is")
    func stuckImages() throws {
        let plist = try Self.info([
            ["image-path": "/tmp/orphan.iso", "owner-uid": 506, "hdid-pid": 20,         // helper gone, still mounted
             "system-entities": [["dev-entry": "/dev/disk11", "mount-point": "/tmp/orphan"]]],
            ["image-path": "/tmp/lost.dmg", "owner-uid": 501, "hdid-pid": 21,           // old, unmounted, unknown
             "system-entities": [["dev-entry": "/dev/disk16"], ["dev-entry": "/dev/disk16s2"]]],
            ["image-path": "/tmp/arriving.dmg", "owner-uid": 501, "hdid-pid": 22,       // unknown, but just started
             "system-entities": [["dev-entry": "/dev/disk17"]]],
            ["image-path": "/tmp/nomount.iso", "owner-uid": 501, "hdid-pid": 23,        // -nomount, known
             "system-entities": [["dev-entry": "/dev/disk18"]]],
            ["image-path": "/tmp/fine.iso", "owner-uid": 501, "hdid-pid": 24,           // mounted, helper running
             "system-entities": [["dev-entry": "/dev/disk19", "mount-point": "/tmp/fine"]]],
            ["image-path": "/System/kernel.dmg",                                         // served by the kernel
             "system-entities": [["dev-entry": "/dev/disk4", "mount-point": "/tmp/k"]]],
        ])
        let attachments = DiskImage.attachments(infoPlist: plist)
        #expect(attachments.count == 6)
        #expect(attachments[1].devices == ["/dev/disk16", "/dev/disk16s2"] && attachments[1].mountPoints.isEmpty)
        let helpers: [pid_t: DiskImage.Helper] = [21: .init(owner: 501, age: .seconds(600)), 22: .init(owner: 501, age: .seconds(5)),
                                                  23: .init(owner: 501, age: .seconds(600)), 24: .init(owner: 501, age: .seconds(600))]
        let stuck = DiskImage.stuck(attachments, helper: { helpers[$0] }, known: { $0.hasPrefix("/dev/disk18") || $0 == "/dev/disk19" })
        #expect(stuck == [.orphanedMount(attachments[0]), .lostDisk(attachments[1])])
        #expect(DiskImage.attachments(infoPlist: Data("not a plist".utf8)).isEmpty)
        // Where an image is mounted, by whoever attached it; nothing for one that isn't.
        for attachment in attachments {
            #expect(DiskImage.mountPoints(of: URL(fileURLWithPath: attachment.image), attachments).map(\.path)
                == attachments.filter { $0.image == attachment.image }.flatMap(\.mountPoints))
        }
        #expect(DiskImage.mountPoints(of: URL(fileURLWithPath: "/nowhere/disc.iso"), attachments).isEmpty)

        // What an administrator is told to run, in the error an attach fails with.
        #expect(stuck[0].command == "sudo umount -f '/tmp/orphan'")
        #expect(stuck[1].command == "sudo kill -9 21")
        let message = DiskImage.StuckError(stuck: stuck).errorDescription ?? ""
        #expect(message.contains("orphan.iso (sudo umount -f '/tmp/orphan')") && message.contains("lost.dmg (sudo kill -9 21)"))
    }

    @Test("The disk service has no description of a disk it doesn't know")
    func unknownDisk() {
        #expect(!DiskImage.knownToDiskService("/dev/disk999"))
        #expect(DiskImage.knownToDiskService("/dev/disk0"))
    }

    @Test("An attach's disk is lost on arrival when its devices are unknown to the disk service and nothing is mounted")
    func lostOnArrival() {
        let image = URL(fileURLWithPath: "/store/disc-2.iso")
        func attachment(_ path: String = "/store/disc-2.iso", owner: uid_t = 501, devices: [String] = ["/dev/disk20"],
                        mounted: [String] = []) -> DiskImage.Attachment {
            DiskImage.Attachment(image: path, owner: owner, helper: 4242, devices: devices, mountPoints: mounted)
        }
        let unknown: (String) -> Bool = { _ in false }
        #expect(DiskImage.lostOnArrival(image, [attachment()], user: 501, known: unknown))
        // Probed by the service: only slow.
        #expect(!DiskImage.lostOnArrival(image, [attachment()], user: 501, known: { _ in true }))
        // Not arrived yet, already mounted, another account's or another image.
        #expect(!DiskImage.lostOnArrival(image, [attachment(devices: [])], user: 501, known: unknown))
        #expect(!DiskImage.lostOnArrival(image, [attachment(mounted: ["/Volumes/X"])], user: 501, known: unknown))
        #expect(!DiskImage.lostOnArrival(image, [attachment(owner: 502)], user: 501, known: unknown))
        #expect(!DiskImage.lostOnArrival(image, [attachment("/store/disc-1.iso")], user: 501, known: unknown))
    }

    /// A probe the disk service started a week ago is named; a fresh one,
    /// and another program's long-running child, aren't.
    @Test func hungProbesAreTheDiskServicesOldChildren() {
        let list = ProcessList(entries: [
            .init(pid: 421, parent: 1, elapsedSeconds: 1_200_000, command: "/usr/libexec/diskarbitrationd", uid: 0),
            .init(pid: 9001, parent: 421, elapsedSeconds: 1_100_000,
                  command: "/System/Library/Filesystems/cd9660.fs/Contents/Resources/cd9660.util", uid: 0),
            .init(pid: 9002, parent: 421, elapsedSeconds: 2,
                  command: "/System/Library/Filesystems/msdos.fs/Contents/Resources/msdos.util", uid: 0),
            .init(pid: 9003, parent: 500, elapsedSeconds: 1_100_000, command: "/usr/bin/caffeinate", uid: 501),
        ])
        #expect(DiskImage.hungProbes(list).map(\.pid) == [9001])
    }
}
