import Testing
import Foundation
@testable import SecondChance
@testable import SecondChanceKit
@testable import WineKit

@Suite("Moving the app to Applications")
struct AppMoverTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("app-mover-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A stand-in app bundle, quarantined as a download is.
    private func makeDownloadedApp(at url: URL) throws {
        let macOS = url.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let executable = macOS.appendingPathComponent("Second Chance")
        try Data("binary".utf8).write(to: executable)
        for path in [url.path, executable.path] {
            let value = "0081;00000000;Safari;"
            #expect(setxattr(path, "com.apple.quarantine", value, value.utf8.count, 0, 0) == 0)
        }
    }

    private func isQuarantined(_ path: String) -> Bool {
        getxattr(path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
    }

    @Test("A renamed download goes in under the app's own name")
    func destinationName() {
        let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
        #expect(AppMover.destination(in: applications, bundleName: "Second Chance").path == "/Applications/Second Chance.app")
    }

    @Test("Moving replaces an older copy and takes the quarantine off everything")
    func moves() throws {
        let work = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let downloads = work.appendingPathComponent("Downloads", isDirectory: true)
        let applications = work.appendingPathComponent("Applications", isDirectory: true)
        let original = downloads.appendingPathComponent("Second Chance 2.app", isDirectory: true)
        try makeDownloadedApp(at: original)
        let older = applications.appendingPathComponent("Second Chance.app", isDirectory: true)
        try FileManager.default.createDirectory(at: older, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: older.appendingPathComponent("marker"))

        let moved = try AppMover.move(original, to: applications, bundleName: "Second Chance")

        #expect(moved.path == older.path)
        #expect(!FileManager.default.fileExists(atPath: original.path))
        #expect(!FileManager.default.fileExists(atPath: moved.appendingPathComponent("marker").path))
        let executable = moved.appendingPathComponent("Contents/MacOS/Second Chance").path
        #expect(FileManager.default.fileExists(atPath: executable))
        #expect(!isQuarantined(moved.path))
        #expect(!isQuarantined(executable))
    }

    @Test("An app already in place only loses its quarantine")
    func alreadyInPlace() throws {
        let work = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let applications = work.appendingPathComponent("Applications", isDirectory: true)
        let app = applications.appendingPathComponent("Second Chance.app", isDirectory: true)
        try makeDownloadedApp(at: app)

        let moved = try AppMover.move(app, to: applications, bundleName: "Second Chance")

        #expect(moved.path == app.path)
        #expect(FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/MacOS/Second Chance").path))
        #expect(!isQuarantined(app.path))
    }

    @Test("This build isn't translocated")
    func notTranslocated() {
        #expect(!AppTranslocation.isTranslocated())
        #expect(AppTranslocation.isTranslocated(URL(fileURLWithPath: "/nonexistent")) == false)
    }
}

@Suite("Second Chance moved while open")
struct AppFilesTests {
    private func makeCopy(in folder: URL) throws -> URL {
        let app = folder.appendingPathComponent("Second Chance.app")
        for file in AppFiles.needed {
            let path = app.appendingPathComponent("Contents/Resources").appendingPathComponent(file)
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: path)
        }
        return app
    }

    @Test("Its files are there in the running app, and gone once it's moved; one missing isn't a move")
    func gone() throws {
        #expect(!AppFiles.haveGone(from: Bundle.main.resourceURL))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("app-files-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let resources = try makeCopy(in: work).appendingPathComponent("Contents/Resources")
        #expect(!AppFiles.haveGone(from: resources))
        try FileManager.default.removeItem(at: resources.appendingPathComponent("Modules"))
        #expect(!AppFiles.haveGone(from: resources))
        try FileManager.default.moveItem(at: work.appendingPathComponent("Second Chance.app"), to: work.appendingPathComponent("Moved.app"))
        #expect(AppFiles.haveGone(from: resources))
    }

    @Test("A build that failed because it was moved says so; any other failure, and cancelling, stay as they were")
    func explains() {
        let nowhere = URL(fileURLWithPath: "/nowhere/Second Chance.app/Contents/Resources")
        let missing = CocoaError(.fileReadNoSuchFile)
        #expect(AppFiles.explaining(missing, resources: nowhere) as? WrappBuildError == .secondChanceMoved)
        #expect(AppFiles.explaining(missing) is CocoaError)
        #expect(AppFiles.explaining(CancellationError(), resources: nowhere) is CancellationError)
        #expect(AppFiles.explaining(WrappBuildError.userCancelled, resources: nowhere) as? WrappBuildError == .userCancelled)
    }

    @Test("It's reopened from Applications sooner than elsewhere, never from the Trash or where it no longer is")
    func newHome() throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("app-files-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let trashed = try makeCopy(in: work.appendingPathComponent(".Trash"))
        let elsewhere = try makeCopy(in: work.appendingPathComponent("Desktop"))
        let applications = try makeCopy(in: work.appendingPathComponent("Applications"))
        let old = work.appendingPathComponent("Downloads/Second Chance.app")
        #expect(AppFiles.newHome(among: [old, trashed, elsewhere, applications]) == applications)
        #expect(AppFiles.newHome(among: [old, trashed, elsewhere]) == elsewhere)
        #expect(AppFiles.newHome(among: [old, trashed]) == nil)
    }
}
