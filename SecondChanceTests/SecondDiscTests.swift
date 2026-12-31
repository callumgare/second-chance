//
//  SecondDiscTests.swift
//  SecondChanceTests

import Foundation
import GameCatalog
import SecondChanceKit
import Testing
@testable import SecondChance

@Suite("Disc 2")
@MainActor
struct SecondDiscTests {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("second-disc-\(UUID().uuidString)")

    private func disc(_ name: String, _ files: [String: Int]) throws -> URL {
        let folder = base.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (file, size) in files { try Data(count: size).write(to: folder.appendingPathComponent(file)) }
        return folder
    }

    @Test("An empty folder, Finder's own files aside, and disc 1 again can't be disc 2; another disc can")
    func problems() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let first = try disc("one", ["setup.exe": 10, "data1.cab": 20])
        let listing = SecondDiscProblem.listing(of: first)
        #expect(SecondDiscProblem.of(try disc("empty", [:]), firstDisc: listing) == .empty)
        #expect(SecondDiscProblem.of(try disc("finder", [".DS_Store": 5]), firstDisc: listing) == .empty)
        #expect(SecondDiscProblem.of(try disc("copy", ["setup.exe": 10, "data1.cab": 20]), firstDisc: listing) == .sameAsFirst)
        #expect(SecondDiscProblem.of(try disc("two", ["data2.cab": 20]), firstDisc: listing) == nil)
        // One that can't be read is left to the copy, whose error says why.
        #expect(SecondDiscProblem.of(base.appendingPathComponent("gone"), firstDisc: listing) == nil)
    }

    /// Gives each of `answers` in turn as disc 2, noting why it was asked.
    final class Answers: WrappBuildInput {
        var answers: [URL]
        var problems: [SecondDiscProblem?] = []
        init(_ answers: [URL], environment: [String: String] = [:]) {
            self.answers = answers
            super.init(environment: environment, viewModel: nil)
        }
        override func getDisk2Path(gameInfo: GameInfo, disk1: URL, problem: SecondDiscProblem?) async throws -> URL? {
            problems.append(problem)
            return answers.removeFirst()
        }
    }

    @Test("Disc 2 is asked for again, saying why, until it can be the second disc")
    func askedAgain() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let game = try #require(GameInfoProvider.shared.allGames().first { $0.id == "white-wolf" })
        let first = try disc("one", ["setup.exe": 10]), empty = try disc("empty", [:]), second = try disc("two", ["data2.cab": 20])
        let input = Answers([empty, first, second])
        #expect(try await input.secondDisc(of: game, disk1: first) { $0 } == second)
        #expect(input.problems == [nil, .empty, .sameAsFirst])
    }

    @Test("Named up front, a disc 2 that can't be it fails the build")
    func namedUpFront() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let game = try #require(GameInfoProvider.shared.allGames().first { $0.id == "white-wolf" })
        let first = try disc("one", ["setup.exe": 10]), empty = try disc("empty", [:])
        let input = WrappBuildInput(environment: ["DISK_2_PATH": empty.path], viewModel: nil)
        await #expect(throws: WrappBuildError.self) { try await input.secondDisc(of: game, disk1: first) { $0 } }
    }
}

@Suite("Staying awake")
@MainActor
struct StayAwakeTests {
    @Test("Held once however often it's asked, and let go")
    func holds() {
        let awake = StayAwake()
        awake.hold()
        awake.hold()
        #expect(awake.isHeld)
        awake.release()
        #expect(!awake.isHeld)
    }
}
