import Foundation
import Testing
import WineHostWire
@testable import WineKit

/// The host's service, with this test standing in for a Wine process's
/// driver: hello, the connection's own port, messages in order, calls no one
/// answers, refusals, and a connection dropped when the driver goes.
@Suite(.serialized)
struct WineHostServiceTests {
    @Test("A trusted driver is taken, gets a port of its own, and its messages arrive in order")
    func connects() async throws {
        let service = WineHostService(name: Self.name()) { _, _ in true }
        var connected: [String] = []
        var kinds: [UInt32] = []
        service.onConnect = { connected.append($0.exeName) }
        service.onMessage = { _, message in
            kinds.append(message.kind)
            return true
        }
        try service.start()
        defer { service.stop() }

        let driver = try FakeDriver(service: service.name)
        defer { driver.close() }
        let reply = try #require(await driver.hello(exe: "Game.exe", features: WMH_FEATURE_GDI_SURFACES | WMH_FEATURE_INPUT))
        #expect(reply.version == WMH_PROTOCOL_VERSION)
        #expect(reply.features == WMH_FEATURE_GDI_SURFACES | WMH_FEATURE_INPUT)
        #expect(driver.connection != mach_port_t(MACH_PORT_NULL))

        var create = wmh_window_create()
        create.window = 1
        create.frame = wmh_rect(x: 10, y: 20, width: 640, height: 480)
        driver.send(UInt32(WMH_KIND_WINDOW_CREATE), create)
        driver.send(UInt32(WMH_KIND_WINDOW_ORDER), wmh_window_order(window: 1, relative: 0, position: WMH_ORDER_ABOVE, activate: 1))
        driver.send(UInt32(WMH_KIND_WINDOW_DESTROY), wmh_window_ref(window: 1, reserved: 0))

        try await Self.waitUntil { kinds.count == 3 }
        #expect(connected == ["Game.exe"])
        #expect(kinds == [UInt32(WMH_KIND_WINDOW_CREATE), UInt32(WMH_KIND_WINDOW_ORDER), UInt32(WMH_KIND_WINDOW_DESTROY)])
        #expect(service.connections.count == 1)
    }

    @Test("The payload reads as its kind's struct; a short one doesn't, a longer one does")
    func readsPayloads() {
        var frame = wmh_window_frame()
        frame.window = 7
        frame.frame = wmh_rect(x: 1, y: 2, width: 3, height: 4)
        let bytes = withUnsafeBytes(of: frame) { Data($0) }
        #expect(WineHostMessage(kind: 0, serial: 0, payload: bytes, ports: []).read(wmh_window_frame.self)?.window == 7)
        #expect(WineHostMessage(kind: 0, serial: 0, payload: bytes + Data([1, 2, 3, 4]), ports: []).read(wmh_window_frame.self)?.frame.height == 4)
        #expect(WineHostMessage(kind: 0, serial: 0, payload: bytes.prefix(8), ports: []).read(wmh_window_frame.self) == nil)
    }

    @Test("A call nothing answers is answered unsupported, so the driver uses its own answer")
    func unansweredCall() async throws {
        let service = WineHostService(name: Self.name()) { _, _ in true }
        try service.start()
        defer { service.stop() }
        let driver = try FakeDriver(service: service.name)
        defer { driver.close() }
        _ = try #require(await driver.hello(exe: "Game.exe", features: 0))

        driver.send(UInt32(WMH_KIND_DISPLAYS_GET), serial: 42, wmh_window_ref(window: 0, reserved: 0))
        let answer = try #require(await driver.receive())
        #expect(answer.kind == UInt32(WMH_KIND_REPLY))
        #expect(answer.serial == 42)
        #expect(answer.payload.withUnsafeBytes { $0.loadUnaligned(as: wmh_reply.self) }.status == WMH_STATUS_UNSUPPORTED)
    }

    @Test("A driver the host doesn't trust, or one that lies about its pid, is refused without a port")
    func refuses() async throws {
        let distrusting = WineHostService(name: Self.name()) { _, _ in false }
        try distrusting.start()
        defer { distrusting.stop() }
        let driver = try FakeDriver(service: distrusting.name)
        defer { driver.close() }
        let reply = try #require(await driver.hello(exe: "Game.exe", features: 1))
        #expect(reply.version == 0)
        #expect(driver.connection == mach_port_t(MACH_PORT_NULL))
        #expect(distrusting.connections.isEmpty)

        let trusting = WineHostService(name: Self.name()) { _, _ in true }
        try trusting.start()
        defer { trusting.stop() }
        let liar = try FakeDriver(service: trusting.name)
        defer { liar.close() }
        #expect(try #require(await liar.hello(exe: "Game.exe", features: 1, pid: getpid() + 1)).version == 0)
    }

    @Test("A driver that goes drops its connection, and the host is told")
    func disconnects() async throws {
        let service = WineHostService(name: Self.name()) { _, _ in true }
        var gone: [pid_t] = []
        service.onDisconnect = { gone.append($0.pid) }
        try service.start()
        defer { service.stop() }
        let driver = try FakeDriver(service: service.name)
        _ = try #require(await driver.hello(exe: "Game.exe", features: 0))
        try await Self.waitUntil { service.connections.count == 1 }

        driver.close()
        try await Self.waitUntil { !gone.isEmpty }
        #expect(gone == [getpid()])
        #expect(service.connections.isEmpty)
    }

    @Test("Only a binary inside the engine's folder passes the check on who may connect")
    func engineFolder() {
        #expect(WineHostService.path("/E/wine/bin/wine-preloader", isInside: "/E/wine"))
        #expect(WineHostService.path("/E/wine/lib/wine/x86_64-unix/wineserver", isInside: "/E/wine/"))
        #expect(!WineHostService.path("/E/wine-other/bin/wine", isInside: "/E/wine"))
        #expect(!WineHostService.path("/E/wine", isInside: "/E/wine"))
        // This process (the test runner) isn't Wine's.
        let service = WineHostService(name: Self.name(), engine: URL(fileURLWithPath: "/nonexistent-engine"))
        #expect(service.connections.isEmpty)
        #expect(WineHostService.executable(of: getpid()) != nil)
    }

    // MARK: - Helpers

    @Test("A resize's size answer can be taken while the main thread is held up, without the main queue")
    func answersWithoutMainQueue() async throws {
        let service = WineHostService(name: Self.name()) { _, _ in true }
        service.onMessage = { _, _ in true }
        try service.start()
        defer { service.stop() }
        let driver = try FakeDriver(service: service.name)
        defer { driver.close() }
        _ = try #require(await driver.hello(exe: "Game.exe", features: WMH_FEATURE_INPUT))

        let kind = UInt32(WMH_KIND_RESIZE_SIZE_REPLY)
        WineHostAnswers.forget(kind: kind, from: getpid())
        driver.send(kind, wmh_resize_size_reply(serial: 7, reserved: 0, frame: wmh_rect(x: 1, y: 2, width: 640, height: 480)))
        // Waited for on the main thread without letting the main queue run,
        // as askResizeSize does inside windowWillResize.
        let deadline = Date().addingTimeInterval(2)
        var reply: wmh_resize_size_reply?
        while reply == nil, Date() < deadline {
            reply = WineHostAnswers.take(kind: kind, from: getpid())?.read(wmh_resize_size_reply.self)
            if reply == nil { usleep(1000) }
        }
        #expect(reply?.serial == 7)
        #expect(reply?.frame.width == 640)
        #expect(WineHostAnswers.take(kind: kind, from: getpid()) == nil)
    }

    private static func name() -> String { "au.gare.callum.second-chance.test.wine-host.\(getpid()).\(UUID().uuidString)" }

    /// Until `condition` holds, for up to 5 s: the service hands messages to
    /// the main actor, which this test frees by awaiting.
    private static func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else { throw WaitTimedOut() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private struct WaitTimedOut: Error {}
}

/// This test's side of a connection, as a driver has it: the service's port
/// looked up, a receive port of its own sent in hello, and the connection's
/// port from hello_reply.
private nonisolated final class FakeDriver: @unchecked Sendable {
    private let service: mach_port_t
    private let own: mach_port_t
    private(set) var connection = mach_port_t(MACH_PORT_NULL)

    struct Message {
        let kind: UInt32
        let serial: UInt32
        let payload: Data
        let ports: [mach_port_t]
    }

    init(service name: String) throws {
        var service = mach_port_t(MACH_PORT_NULL), own = mach_port_t(MACH_PORT_NULL)
        guard whw_look_up(name, &service) == KERN_SUCCESS, whw_receive_port(&own) == KERN_SUCCESS else { throw Failed() }
        self.service = service
        self.own = own
    }

    /// Sends hello and waits for the answer: its version and features.
    func hello(exe: String, features: UInt32, pid: pid_t = getpid()) async -> (version: UInt32, features: UInt32)? {
        var hello = wmh_hello()
        hello.protocol_version = WMH_PROTOCOL_VERSION
        hello.features = features
        hello.pid = pid
        withUnsafeMutableBytes(of: &hello.exe_name) { raw in
            for (index, byte) in exe.utf8.prefix(raw.count - 1).enumerated() { raw[index] = byte }
        }
        let sent = withUnsafeBytes(of: hello) {
            whw_send(service, UInt32(WMH_KIND_HELLO), 0, own, mach_msg_type_name_t(MACH_MSG_TYPE_MAKE_SEND), $0.baseAddress, $0.count, 1000)
        }
        guard sent == KERN_SUCCESS, let reply = await receive(), reply.kind == UInt32(WMH_KIND_HELLO_REPLY) else { return nil }
        connection = reply.ports.first ?? mach_port_t(MACH_PORT_NULL)
        let answer = reply.payload.withUnsafeBytes { $0.loadUnaligned(as: wmh_hello_reply.self) }
        return (answer.protocol_version, answer.features)
    }

    func send<T: BitwiseCopyable>(_ kind: UInt32, serial: UInt32 = 0, _ payload: T) {
        _ = withUnsafeBytes(of: payload) {
            whw_send(connection, kind, serial, mach_port_t(MACH_PORT_NULL), 0, $0.baseAddress, $0.count, 1000)
        }
    }

    /// The next message the host sends, waited for off the main actor so the
    /// service can run meanwhile; nil after 5 s.
    func receive() async -> Message? {
        let own = self.own
        return await Task.detached { () -> Message? in
            let capacity = Int(WHW_MAX_MESSAGE) + MemoryLayout<mach_msg_audit_trailer_t>.size
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 8)
            defer { buffer.deallocate() }
            var message = whw_message()
            guard whw_receive(own, buffer, capacity, 5000, &message) == KERN_SUCCESS else { return nil }
            let payload = message.payload.map { Data(bytes: $0, count: message.payload_size) } ?? Data()
            let ports = withUnsafeBytes(of: message.ports) { Array($0.bindMemory(to: mach_port_t.self).prefix(Int(message.port_count))) }
            return Message(kind: message.kind, serial: message.serial, payload: payload, ports: ports)
        }.value
    }

    /// Goes, as a driver's process exiting does: its rights dropped.
    func close() {
        whw_release_right(connection)
        connection = mach_port_t(MACH_PORT_NULL)
        whw_destroy_port(own)
        whw_release_right(service)
    }

    private struct Failed: Error {}
}
