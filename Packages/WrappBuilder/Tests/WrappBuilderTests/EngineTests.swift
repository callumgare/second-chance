import Darwin
import Foundation
import Testing
@testable import WrappBuilder

struct EngineTreeTests {
    private func tree() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("engine-tree-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("SharedSupport/wine/bin"), withIntermediateDirectories: true)
        try Data("wine".utf8).write(to: folder.appendingPathComponent("SharedSupport/wine/bin/wine"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("SharedSupport/wine/bin/wine").path)
        try Data("dll".utf8).write(to: folder.appendingPathComponent("SharedSupport/wine/d3d9.dll"))
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("SharedSupport/wine/current").path,
                                                   withDestinationPath: "bin")
        return folder
    }

    @Test("The hash ignores times and attributes a download or copy adds")
    func ignoresTimesAndOtherAttributes() throws {
        let folder = try tree()
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try EngineTree.hash(of: folder)
        let dll = folder.appendingPathComponent("SharedSupport/wine/d3d9.dll")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: dll.path)
        #expect(setxattr(dll.path, "com.apple.quarantine", "0081;0;x;", 9, 0, 0) == 0)
        #expect(try EngineTree.hash(of: folder) == before)
    }

    @Test("The hash changes with a file's contents, its executable bit, a link's target and a signature attribute")
    func changesWithWhatMatters() throws {
        let folder = try tree()
        defer { try? FileManager.default.removeItem(at: folder) }
        var seen = [try EngineTree.hash(of: folder)]
        let dll = folder.appendingPathComponent("SharedSupport/wine/d3d9.dll")

        try Data("other".utf8).write(to: dll)
        seen.append(try EngineTree.hash(of: folder))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dll.path)
        seen.append(try EngineTree.hash(of: folder))
        let link = folder.appendingPathComponent("SharedSupport/wine/current")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "lib")
        seen.append(try EngineTree.hash(of: folder))
        #expect(setxattr(dll.path, "com.apple.cs.CodeDirectory", "abc", 3, 0, 0) == 0)
        seen.append(try EngineTree.hash(of: folder))
        #expect(Set(seen).count == seen.count)
    }

    @Test("A file that can't be read is named, with why, as a read")
    func unreadableFile() throws {
        let folder = try tree()
        defer { try? FileManager.default.removeItem(at: folder) }
        let dll = folder.appendingPathComponent("SharedSupport/wine/d3d9.dll")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: dll.path)
        let error = #expect(throws: EngineFileError.self) { try EngineTree.hash(of: folder) }
        #expect(error == EngineFileError(path: "SharedSupport/wine/d3d9.dll", code: EACCES))
        #expect(error?.isRefused == true)
        #expect(error?.description == "couldn't read the engine's SharedSupport/wine/d3d9.dll: Permission denied (errno 13)")
        // What a security program's refusal gives, and a file that has gone.
        #expect(EngineFileError(path: "a", code: EPERM).isRefused)
        #expect(!EngineFileError(path: "a", code: ENOENT).isRefused)
    }

    @Test("A tree's list names its files and links, and itself, not its folders")
    func list() throws {
        let folder = try tree()
        defer { try? FileManager.default.removeItem(at: folder) }
        try EngineTree.writeList(module: "wine", in: folder)
        let list = try String(contentsOf: folder.appendingPathComponent("Resources/engines/wine.files"), encoding: .utf8)
        #expect(list == """
            Resources/engines/wine.files
            SharedSupport/wine/bin/wine
            SharedSupport/wine/current
            SharedSupport/wine/d3d9.dll

            """)
    }
}

struct EnginePackageTests {
    @Test("Each engine module's newest version has a package with its prepared hash and the sources its Swift asks for",
          arguments: [("wine", ["wine-mac-builds", "cabextract"]), ("scummvm", ["scummvm"]), ("dosbox", ["dosbox"])])
    func shippedPackages(module id: String, sources: [String]) throws {
        let module = try #require(try ModuleLoader(root: modulesRoot).module(id))
        let (_, package) = try #require(module.manifest.package())
        #expect(package.prepared != nil)
        #expect(package.sources.map(\.id) == sources)
        for source in package.sources {
            #expect(source.request.urls.count == source.urls.count, "\(source.id): a URL doesn't parse")
        }
    }

    @Test("What an engine version has comes from its module.yaml; a version that says nothing has nothing")
    func has() throws {
        let module = try #require(try ModuleLoader(root: modulesRoot).module("wine"))
        #expect(module.manifest.has(version: "11.22-macfixes.1")
                == ["activation-policy", "app-embedded", "cocoa-start-wait", "color-depth", "gdi-scaled-centred",
                    "gl-backing-raw-size", "msync", "plugin-hook", "rosetta-fs-addr32", "rosetta-softice-probes"])
        #expect(module.manifest.has(version: "no-such-version").isEmpty)
    }

    @Test("A preview version is picked only where a constraint names it exactly")
    func previewVersions() {
        #expect(WrappfileChecker.picks("11.21-macfixes.1", preview: true, for: "11.21-macfixes.1"))
        #expect(!WrappfileChecker.picks("11.21-macfixes.1", preview: true, for: nil))
        #expect(!WrappfileChecker.picks("11.21-macfixes.1", preview: true, for: "11"))
        #expect(!WrappfileChecker.picks("11.21-macfixes.1", preview: true, for: ">=11"))
        #expect(WrappfileChecker.picks("11.21", preview: false, for: "11"))
        #expect(WrappfileChecker.picks("11.21", preview: false, for: nil))
    }

    @Test("With no version named, the package is the newest version's, wherever the file lists it and never a preview's")
    func newestPackage() throws {
        let module = try #require(try ModuleLoader(root: modulesRoot).module("wine"))
        let released = module.manifest.versions.filter { $0.preview != true && $0.withdrawn != true }.map(\.version)
        let newest = try #require(released.max { WrappfileChecker.compare($0, $1) == .orderedAscending })
        #expect(released.first != newest, "the module lists its oldest first, which is what this guards")
        #expect(module.manifest.package()?.version == newest)
    }

    @Test("A module with no engine has no package")
    func noPackage() throws {
        let module = try #require(try ModuleLoader(root: modulesRoot).module("steam"))
        #expect(module.manifest.package() == nil)
    }
}
