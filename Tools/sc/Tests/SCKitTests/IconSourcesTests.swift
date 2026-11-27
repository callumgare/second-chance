import Foundation
import Testing
@testable import SCKit

@Suite("What sc generate's icons were compiled from")
struct IconSourcesTests {
    /// A scratch `.icon` folder with `files` (path within it → contents).
    private func icon(_ files: [String: String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("icon-sources-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("test.icon", isDirectory: true)
        for (path, contents) in files {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: file)
        }
        return folder
    }

    private func remove(_ icon: URL) {
        do {
            try FileManager.default.removeItem(at: icon.deletingLastPathComponent())
        } catch {
            Issue.record("Couldn't remove \(icon.path): \(error)")
        }
    }

    @Test("The same files hash the same, whatever order they were made in, and Finder's .DS_Store is no part of it")
    func sameFilesSameHash() throws {
        let a = try icon(["icon.json": "{}", "Assets/a.png": "A", "Assets/b.png": "B"])
        let b = try icon(["Assets/b.png": "B", "Assets/a.png": "A", "icon.json": "{}", ".DS_Store": "x", "Assets/.DS_Store": "y"])
        defer { remove(a); remove(b) }
        #expect(try IconSources.hash(of: a, name: "test") == IconSources.hash(of: b, name: "test"))
    }

    @Test("A changed file, a renamed one, an added one or another name each change the hash")
    func changesChangeTheHash() throws {
        let base = try icon(["icon.json": "{}", "Assets/a.png": "A"])
        let edited = try icon(["icon.json": "{}", "Assets/a.png": "A2"])
        let renamed = try icon(["icon.json": "{}", "Assets/c.png": "A"])
        let added = try icon(["icon.json": "{}", "Assets/a.png": "A", "Assets/b.png": ""])
        defer { [base, edited, renamed, added].forEach(remove) }
        let hash = try IconSources.hash(of: base, name: "test")
        #expect(try IconSources.hash(of: edited, name: "test") != hash)
        #expect(try IconSources.hash(of: renamed, name: "test") != hash)
        #expect(try IconSources.hash(of: added, name: "test") != hash)
        #expect(try IconSources.hash(of: base, name: "other") != hash)
    }

    @Test("The record reads back as written, and no file is an empty record")
    func recordRoundTrips() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("icon-sources-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record("Couldn't remove \(folder.path): \(error)") }
        }
        let file = folder.appendingPathComponent("icon-sources.json")
        #expect(try IconSources.load(file) == IconSources())
        let record = IconSources(hashes: ["Bundles/b/x/assets/x.icns": "11", "Modules/m/assets/m.icns": "22"])
        try record.encoded.write(to: file)
        #expect(try IconSources.load(file) == record)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("\"Bundles/b/x/assets/x.icns\""))
        #expect(text.hasSuffix("}\n"))
    }
}
