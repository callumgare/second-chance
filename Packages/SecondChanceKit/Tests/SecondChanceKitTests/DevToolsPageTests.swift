//
//  DevToolsPageTests.swift
//  SecondChanceKitTests
//
//  DevToolsPage against a WebSocket server on this Mac that answers as
//  Chromium's DevTools does, except that it holds back its answer to any
//  expression containing "hold", as a page busy in a long call does.

import Foundation
import Network
import Synchronization
import Testing
@testable import SecondChanceKit

@Suite struct DevToolsPageTests {
    @Test func aPageThatDoesntAnswerTimesOutOnTime() async throws {
        let server = try await FakeDevTools.start()
        defer { server.stop() }
        let page = DevToolsPage(port: 0)
        await page.open(server.url)

        let started = ContinuousClock.now
        await #expect(throws: DevToolsPage.DevToolsError.timedOut) {
            try await page.evaluate("hold", as: Int.self, timeout: 0.5)
        }
        #expect(ContinuousClock.now - started < .seconds(5))
        #expect(await page.isConnected)
    }

    @Test func eachEvaluationGetsItsOwnAnswer() async throws {
        let server = try await FakeDevTools.start()
        defer { server.stop() }
        let page = DevToolsPage(port: 0)
        await page.open(server.url)

        // One held, then given up on; its answer comes after others have begun.
        await #expect(throws: DevToolsPage.DevToolsError.timedOut) {
            try await page.evaluate("hold", as: Int.self, timeout: 0.3)
        }
        server.releaseHeld()
        async let first = page.evaluate("1", as: Int.self, timeout: 5)
        async let second = page.evaluate("2", as: Int.self, timeout: 5)
        #expect(try await first == 1)
        #expect(try await second == 2)
    }

    @Test func aPageThatGoesAwayEndsTheWait() async throws {
        let server = try await FakeDevTools.start()
        let page = DevToolsPage(port: 0)
        await page.open(server.url)
        #expect(try await page.evaluate("3", as: Int.self, timeout: 5) == 3)

        let held = Task { try await page.evaluate("hold", as: Int.self, timeout: 30) }
        try await Task.sleep(for: .milliseconds(200))
        server.stop()
        await #expect(throws: DevToolsPage.DevToolsError.noPage) { try await held.value }
        #expect(await !page.isConnected)
    }
}

/// A WebSocket server on 127.0.0.1 answering `Runtime.evaluate` with the
/// expression's text as a number.
nonisolated private final class FakeDevTools: Sendable {
    let url: URL
    private let listener: NWListener
    private let queue: DispatchQueue
    private let state: Mutex<(connections: [NWConnection], held: [(NWConnection, Int)])>

    private init(listener: NWListener, queue: DispatchQueue, port: UInt16) {
        self.listener = listener
        self.queue = queue
        url = URL(string: "ws://127.0.0.1:\(port)/devtools/page/test")!  // swiftlint:disable:this force_unwrapping
        state = Mutex((connections: [], held: []))
    }

    static func start() async throws -> FakeDevTools {
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "FakeDevTools")
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let resumed = Mutex(false)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if resumed.withLock({ let was = $0; $0 = true; return !was }) {
                        continuation.resume(returning: listener.port?.rawValue ?? 0)
                    }
                case .failed(let error):
                    if resumed.withLock({ let was = $0; $0 = true; return !was }) { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.newConnectionHandler = { _ in }
            listener.start(queue: queue)
        }
        let server = FakeDevTools(listener: listener, queue: queue, port: port)
        listener.newConnectionHandler = { [server] connection in server.accept(connection) }
        return server
    }

    private func accept(_ connection: NWConnection) {
        state.withLock { $0.connections.append(connection) }
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [self] data, _, _, error in
            guard error == nil else { return }
            if let data,
               let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let id = request["id"] as? Int,
               let expression = (request["params"] as? [String: Any])?["expression"] as? String {
                if expression.contains("hold") {
                    state.withLock { $0.held.append((connection, id)) }
                } else {
                    answer(id, with: Int(expression) ?? 0, on: connection)
                }
            }
            receive(on: connection)
        }
    }

    private func answer(_ id: Int, with value: Int, on connection: NWConnection) {
        let reply: [String: Any] = ["id": id, "result": ["result": ["type": "number", "value": value]]]
        guard let data = try? JSONSerialization.data(withJSONObject: reply) else { return }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "reply", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
    }

    /// Answer every held evaluation, with -1.
    func releaseHeld() {
        let held = state.withLock { state in
            defer { state.held = [] }
            return state.held
        }
        for (connection, id) in held { answer(id, with: -1, on: connection) }
    }

    func stop() {
        listener.cancel()
        for connection in state.withLock({ $0.connections }) { connection.cancel() }
    }
}
