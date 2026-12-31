import Testing
import Foundation
import SecondChanceKit
@testable import SecondChance

@Suite("ISO image diagnosis")
struct ISOImageDiagnosisTests {

    private func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("iso-\(UUID().uuidString).iso")
        try data.write(to: url)
        return url
    }

    /// A header for an image of `blocks` 2048-byte blocks, cut to `length` bytes.
    private func isoHeader(blocks: UInt32, length: Int) -> Data {
        var data = Data(count: max(length, 16 * 2048 + 2048))
        let pvd = 16 * 2048
        data[pvd] = 1
        data.replaceSubrange((pvd + 1)..<(pvd + 6), with: Array("CD001".utf8))
        withUnsafeBytes(of: blocks.littleEndian) { data.replaceSubrange((pvd + 80)..<(pvd + 84), with: $0) }
        withUnsafeBytes(of: UInt16(2048).littleEndian) { data.replaceSubrange((pvd + 128)..<(pvd + 130), with: $0) }
        return data.prefix(length)
    }

    @Test("A truncated image says how much of it is there")
    func truncated() throws {
        let url = try write(isoHeader(blocks: 1_000, length: 100 * 2048))
        defer { try? FileManager.default.removeItem(at: url) }
        let diagnosis = ISOMounter.diagnoseImage(at: url)
        #expect(diagnosis.problem == .incomplete(.init()))
        #expect(diagnosis.description.hasPrefix("it is truncated"))
    }

    @Test("A file without an ISO 9660 header isn't a CD image")
    func notAnImage() throws {
        let url = try write(Data(repeating: 0x5A, count: 50_000))
        defer { try? FileManager.default.removeItem(at: url) }
        let diagnosis = ISOMounter.diagnoseImage(at: url)
        #expect(diagnosis.problem == .notADiscImage(.init()))
        #expect(diagnosis.description.contains("no ISO 9660 header"))
    }

    @Test("A raw CD image (a BIN) is told from a file that isn't one")
    func rawImage() throws {
        // Each 2352-byte sector starts with the 12-byte sync pattern.
        var sector = Data([0x00] + Array(repeating: 0xFF, count: 10) + [0x00])
        sector.append(Data(count: 2352 - sector.count))
        let url = try write(Data((0..<20).flatMap { _ in sector }))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(ISOMounter.diagnoseImage(at: url).problem == .rawCDImage)
    }

    @Test("A complete image is described as one")
    func complete() throws {
        let url = try write(isoHeader(blocks: 20, length: 20 * 2048))
        defer { try? FileManager.default.removeItem(at: url) }
        let diagnosis = ISOMounter.diagnoseImage(at: url)
        #expect(diagnosis.problem == .wontOpen(.init()))
        #expect(diagnosis.description.contains("ISO 9660 image"))
    }

    @Test("Each mounter attaches an image as a copy of its own: a shadow file, read-only, under its own folder")
    func attachOptions() {
        let root = URL(fileURLWithPath: "/tmp/discs"), shadow = URL(fileURLWithPath: "/tmp/discs/a.shadow")
        let iso = ISOMounter.attachOptions(dmg: false, root: root, shadow: shadow)
        #expect(iso == ["-readonly", "-shadow", "/tmp/discs/a.shadow", "-nobrowse", "-mountroot", "/tmp/discs"])
        #expect(ISOMounter.attachOptions(dmg: true, root: root, shadow: shadow).last == "-noverify")
        let unmounted = ISOMounter.attachOptions(dmg: false, root: root, shadow: shadow, mount: false)
        #expect(unmounted.contains("-nomount") && !unmounted.contains("-mountroot"))
    }

    @Test("Two builds mounting one disc image at once each get their own, named as the disc, and one leaving doesn't take the other's")
    @MainActor
    func twoMountsOfOneImage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("disc-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("on the disc".utf8).write(to: folder.appendingPathComponent("SETUP.TXT"))
        let image = FileManager.default.temporaryDirectory.appendingPathComponent("disc-\(UUID().uuidString.prefix(8)).iso")
        defer { try? FileManager.default.removeItem(at: image) }
        let made = try await Process.output(of: "/usr/bin/hdiutil", ["makehybrid", "-iso", "-joliet", "-default-volume-name", "TESTDISC",
                                                                     "-o", image.path, folder.path])
        try #require(made.succeeded, "hdiutil makehybrid: \(made.errorOutput)")

        let first = ISOMounter(), second = ISOMounter()
        do {
            let one = try await first.mount(image)
            let two = try await second.mount(image)
            #expect(one != two)
            #expect(one.lastPathComponent == "TESTDISC")
            #expect(two.lastPathComponent == "TESTDISC")
            #expect(try await first.mount(image) == one)

            await first.unmountAll()
            #expect(!FileManager.default.fileExists(atPath: one.path))
            #expect(!FileManager.default.fileExists(atPath: one.deletingLastPathComponent().path))
            #expect(try String(contentsOf: two.appendingPathComponent("SETUP.TXT"), encoding: .utf8) == "on the disc")

            await second.unmountAll()
            #expect(!FileManager.default.fileExists(atPath: two.deletingLastPathComponent().path))
        } catch {
            // A mount that fails (an attach timing out on a slow Mac) would
            // otherwise leave the other mounted, its image deleted under it.
            await first.unmountAll()
            await second.unmountAll()
            throw error
        }
    }
}

/// A disc image the person opened themselves, as a double-click in Finder
/// does: macOS won't attach it a second time (SECOND-CHANCE-15).
@Suite("Disc image open already")
@MainActor
struct OpenDiscImageTests {
    @Test("It's read where it's mounted, or from a mount of its own, and the person's is never taken away")
    func usesTheirMount() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("open-image-\(UUID().uuidString)")
        let files = base.appendingPathComponent("files"), image = base.appendingPathComponent("disc.iso")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data("hello".utf8).write(to: files.appendingPathComponent("setup.txt"))
        let made = try await Process.output(of: "/usr/bin/hdiutil", [
            "makehybrid", "-quiet", "-iso", "-joliet", "-default-volume-name", "OPENDISC", "-o", image.path, files.path
        ])
        try #require(made.succeeded)
        // As Finder's own mount on macOS 27; `hdiutil`'s where there's no `diskutil image`.
        var attach = try await Process.output(of: "/usr/sbin/diskutil", ["image", "attach", image.path])
        if !attach.succeeded { attach = try await Process.output(of: "/usr/bin/hdiutil", ["attach", image.path]) }
        try #require(attach.succeeded)
        let theirs = try #require(await DiskImage.mountPoints(of: image).first)

        let mounter = ISOMounter()
        let mounted: Result<URL, Error>
        do { mounted = .success(try await mounter.mount(image)) } catch { mounted = .failure(error) }
        let readable = try? FileManager.default.contentsOfDirectory(atPath: mounted.get().path)
        await mounter.unmountAll()
        let still = await DiskImage.mountPoints(of: image)
        // This test's own attachment, by its image's unique path.
        _ = try await DiskImage.detach(theirs.path)

        #expect(throws: Never.self) { try mounted.get() }
        #expect(readable?.isEmpty == false)
        #expect(still.contains(theirs))
    }

    @Test("In use and not mounted is a problem of its own, with what the file is in its tags")
    func inUse() {
        let error = DiscImageError.inUse(.init(image: "iso9660", location: "internal"))
        #expect(error.reportTags == ["image_kind": "iso9660", "image_location": "internal"])
        #expect(WrappBuildError(error) == .discImage(error))
    }
}
