//
//  NewProcessReadTests.swift
//  PictureMatchingTests
//
//  Handing a picture's reading to a new process, once Vision has failed in
//  this one.

import CoreGraphics
import Foundation
import Testing
@testable import PictureMatching

@Suite("Reading text in a new process")
struct NewProcessReadTests {
    private let query = TextQuery(texts: ["Exit"], wholeLines: [], wholeWords: ["Exit"], imagePath: "/menu.png", logsLines: true)

    /// Runs a shell script in the new process's place: `$1` is the query's
    /// path and `$2` the answer's.
    private func find(_ script: String, timeout: TimeInterval = 30) -> [String: CGRect]? {
        TextRecognizer.findInNewProcess(query, program: URL(filePath: "/bin/sh"),
                                        arguments: ["-c", script, "sh"], timeout: timeout)
    }

    @Test("Its answer comes back, from the query it was given")
    func answer() throws {
        let rect = CGRect(x: 1, y: 2, width: 3, height: 4)
        let json = String(decoding: try JSONEncoder().encode(["Exit": rect]), as: UTF8.self)
        #expect(find("grep -q menu.png \"$1\" && printf '%s' '\(json)' > \"$2\"") == ["Exit": rect])
    }

    @Test("A failure, no answer or a hang is nil, not nothing found")
    func failures() {
        #expect(find("exit 1") == nil)
        #expect(find("exit 0") == nil)
        #expect(find("exec sleep 20", timeout: 0.5) == nil)
    }

    @Test("A query survives the trip")
    func roundTrip() throws {
        #expect(try JSONDecoder().decode(TextQuery.self, from: JSONEncoder().encode(query)) == query)
    }
}
