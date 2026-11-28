//
//  WineHostService.swift
//  WineKit
//
//  The Mach service a Wine program's windows come to when its Wine has the
//  Mac driver in host mode (app-embedded) and the program is one the
//  prefix sends (`HostWindows`): connections, the check on who may connect,
//  and messages each way. What's done with the windows is the host's
//  (`onMessage`); the protocol is wine-mac-binaries'
//  `docs/app-embedded-protocol.h`, copied as `app_embedded_protocol.h`.

import Darwin
import Foundation
import Logging
import Synchronization
import WineHostWire

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WineKit.WineHost")

/// One message from a connected program's driver.
public nonisolated struct WineHostMessage: Sendable {
    /// `WMH_KIND_*`.
    public let kind: UInt32
    /// Nonzero on a call, whose reply names it.
    public let serial: UInt32
    /// What follows the protocol's header.
    public let payload: Data
    /// Rights the message carried, now this process's: the host keeps or
    /// releases each (`WineHostService.release`).
    public let ports: [mach_port_t]

    /// The payload as the kind's struct, or nil when it's too short. A
    /// longer one is read up to the fields this side knows, as the protocol
    /// lets either side add fields at the end.
    public func read<T: BitwiseCopyable>(_ type: T.Type) -> T? {
        guard payload.count >= MemoryLayout<T>.size else { return nil }
        return payload.withUnsafeBytes { $0.loadUnaligned(as: T.self) }
    }
}

/// One Wine process connected: its driver's port to send to, and the port
/// of this connection's own that it sends to.
public final class WineHostConnection {
    public let pid: pid_t
    /// The program it runs, as AppDefaults names it ("Game.exe").
    public let exeName: String
    /// What the host takes from it (`WMH_FEATURE_*`).
    public let features: UInt32
    let driver: mach_port_t
    /// The port this connection sends to: its identity in the host.
    public let port: mach_port_t

    init(pid: pid_t, exeName: String, features: UInt32, driver: mach_port_t, port: mach_port_t) {
        self.pid = pid
        self.exeName = exeName
        self.features = features
        self.driver = driver
        self.port = port
    }

    /// Sends a message of `kind` with `payload`. A driver that has gone
    /// refuses it until its connection is dropped: that's quietly false.
    @discardableResult
    public func send<T: BitwiseCopyable>(_ kind: UInt32, serial: UInt32 = 0, _ payload: T) -> Bool {
        withUnsafeBytes(of: payload) { send(kind, serial: serial, bytes: $0) }
    }

    @discardableResult
    func send(_ kind: UInt32, serial: UInt32 = 0, bytes: UnsafeRawBufferPointer) -> Bool {
        let result = whw_send(driver, kind, serial, mach_port_t(MACH_PORT_NULL), 0, bytes.baseAddress, bytes.count, Self.sendTimeout)
        if result != KERN_SUCCESS, result != MACH_SEND_INVALID_DEST {
            logger.warning("[WineHost] Sending kind \(kind) to pid \(pid) failed: \(String(format: "%#x", result))")
        }
        return result == KERN_SUCCESS
    }

    /// An event (`struct wmh_event`).
    @discardableResult
    public func event(_ event: wmh_event) -> Bool { send(UInt32(WMH_KIND_EVENT), event) }

    /// The answer to call `serial`: OK with `payload`.
    @discardableResult
    public func reply<T: BitwiseCopyable>(to serial: UInt32, _ payload: T) -> Bool {
        var bytes = Data()
        withUnsafeBytes(of: wmh_reply(status: WMH_STATUS_OK, reserved: 0)) { bytes.append(contentsOf: $0) }
        withUnsafeBytes(of: payload) { bytes.append(contentsOf: $0) }
        return bytes.withUnsafeBytes { send(UInt32(WMH_KIND_REPLY), serial: serial, bytes: $0) }
    }

    /// The answer to call `serial` without a value: `WMH_STATUS_UNSUPPORTED`
    /// (the driver uses its own answer) or `WMH_STATUS_FAILED`.
    @discardableResult
    public func reply(to serial: UInt32, status: UInt32) -> Bool {
        send(UInt32(WMH_KIND_REPLY), serial: serial, wmh_reply(status: status, reserved: 0))
    }

    /// How long a send waits on a driver whose queue is full, in ms: the
    /// host is never held up for long by a program that has stopped
    /// reading.
    static let sendTimeout: mach_msg_timeout_t = 250
}

/// The service: checked in under `name`, given to Wine as
/// `WINEMAC_HOST_SERVICE` (`environment`), which passes it on to every
/// program it starts.
public final class WineHostService {
    public let name: String
    /// The features this host takes, of those a driver offers.
    public var features: UInt32 = WMH_FEATURE_GDI_SURFACES | WMH_FEATURE_INPUT | WMH_FEATURE_GL_VIEWS | WMH_FEATURE_CURSOR
    /// A program connected: called before any of its messages.
    public var onConnect: (WineHostConnection) -> Void = { _ in }
    /// One of a connected program's messages, in the order it sent them.
    /// Returns whether it was handled: a call that isn't is answered
    /// `WMH_STATUS_UNSUPPORTED`, so the driver uses its own answer.
    public var onMessage: (WineHostConnection, WineHostMessage) -> Bool = { _, _ in false }
    /// A program's connection is gone (it exited, or closed it).
    public var onDisconnect: (WineHostConnection) -> Void = { _ in }

    /// The connections, by the port each sends to.
    public private(set) var connections: [mach_port_t: WineHostConnection] = [:]

    private let trusts: @Sendable (pid_t, uid_t) -> Bool
    private var portSet = mach_port_t(MACH_PORT_NULL)
    private var servicePort = mach_port_t(MACH_PORT_NULL)
    private var receiver: Receiver?

    /// A service for the programs of the Wine in `engine` (the folder whose
    /// `bin/` holds `wine`): a process may connect only if it's this user's
    /// and runs a binary from inside it, as every one of that Wine's
    /// processes does. Not by parent (Wine re-parents its processes to
    /// launchd) nor by environment (Wine rewrites its processes' argument
    /// area, environment and all).
    public convenience init(name: String, engine: URL) {
        let folder = engine.resolvingSymlinksInPath().standardizedFileURL.path
        self.init(name: name) { pid, euid in
            euid == geteuid() && Self.executable(of: pid).map { Self.path($0, isInside: folder) } == true
        }
    }

    /// A service for the programs of a wrapp's Wine.
    public convenience init(name: String, wine: Wine) {
        self.init(name: name, engine: wine.wineDir)
    }

    /// A service whose connections `trusts` decides on, from the sender's
    /// pid and effective uid (the audit token's).
    public init(name: String, trusts: @escaping @Sendable (pid_t, uid_t) -> Bool) {
        self.name = name
        self.trusts = trusts
    }

    /// A name for one wrapp's service: unique to this process.
    public nonisolated static func uniqueName(prefix: String) -> String { "\(prefix).\(getpid())" }

    /// What Wine needs to find the service.
    public var environment: [String: String] { Self.environment(name: name) }

    /// What Wine needs to find the service named `name`, served by this
    /// process: and its pid, for code in a program's process that asks
    /// whether the app showing its windows is in front (the wine module's
    /// in-process helpers), as the program's own process never is.
    public nonisolated static func environment(name: String) -> [String: String] {
        ["WINEMAC_HOST_SERVICE": name, "WINE_HOST_PID": String(getpid())]
    }

    /// Checks the service in and starts taking connections.
    public func start() throws {
        guard receiver == nil else { return }
        var service = mach_port_t(MACH_PORT_NULL), set = mach_port_t(MACH_PORT_NULL)
        var result = whw_check_in(name, &service)
        guard result == KERN_SUCCESS else { throw WineHostError.checkIn(name: name, result: result) }
        result = whw_port_set(&set)
        if result == KERN_SUCCESS { result = whw_add_to_set(set, service) }
        guard result == KERN_SUCCESS else {
            whw_destroy_port(service)
            whw_destroy_set(set)
            throw WineHostError.portSet(result: result)
        }
        servicePort = service
        portSet = set
        let receiver = Receiver(set: set) { [weak self] message in self?.handle(message) }
        self.receiver = receiver
        receiver.start()
        logger.notice("[WineHost] Serving \(name)")
    }

    /// Stops taking messages and drops every connection, without telling
    /// `onDisconnect`: the host is going.
    public func stop() {
        guard let receiver else { return }
        receiver.stop()
        self.receiver = nil
        for connection in connections.values { drop(connection, tell: false) }
        whw_destroy_port(servicePort)
        whw_destroy_set(portSet)
        servicePort = mach_port_t(MACH_PORT_NULL)
        portSet = mach_port_t(MACH_PORT_NULL)
    }

    /// Drops a right a message carried that the host doesn't keep.
    public static func release(_ port: mach_port_t) { whw_release_right(port) }

    // MARK: - Messages (main actor, in the order received)

    private func handle(_ received: Received) {
        if received.msgID == UInt32(MACH_NOTIFY_NO_SENDERS) {
            if let connection = connections[received.local] { drop(connection, tell: true) }
            return
        }
        guard received.msgID == WMH_MSG_ID else {
            logger.warning("[WineHost] A message of id \(received.msgID) from pid \(received.pid): dropped")
            received.ports.forEach(whw_release_right)
            return
        }
        if received.local == servicePort {
            hello(received)
            return
        }
        guard let connection = connections[received.local] else {
            received.ports.forEach(whw_release_right)
            return
        }
        let message = WineHostMessage(kind: received.kind, serial: received.serial, payload: received.payload, ports: received.ports)
        if !onMessage(connection, message), received.serial != 0 {
            connection.reply(to: received.serial, status: WMH_STATUS_UNSUPPORTED)
        }
    }

    /// A program's hello: taken, with a port of its connection's own, or
    /// refused.
    private func hello(_ received: Received) {
        let message = WineHostMessage(kind: received.kind, serial: received.serial, payload: received.payload, ports: received.ports)
        let driver = received.ports.first ?? mach_port_t(MACH_PORT_NULL)
        received.ports.dropFirst().forEach(whw_release_right)
        guard received.kind == UInt32(WMH_KIND_HELLO), let hello = message.read(wmh_hello.self), driver != MACH_PORT_NULL else {
            logger.warning("[WineHost] Kind \(received.kind) from pid \(received.pid) on the service port: dropped")
            whw_release_right(driver)
            return
        }
        let exeName = Self.text(hello.exe_name)
        let taken = trusts(received.pid, received.euid) && hello.pid == received.pid && hello.protocol_version == WMH_PROTOCOL_VERSION
        guard taken else {
            logger.warning("[WineHost] \(exeName) (pid \(received.pid), protocol \(hello.protocol_version)) refused")
            let refusal = wmh_hello_reply(protocol_version: 0, features: 0, reserved: (0, 0))
            _ = withUnsafeBytes(of: refusal) {
                whw_send(driver, UInt32(WMH_KIND_HELLO_REPLY), 0, mach_port_t(MACH_PORT_NULL), 0, $0.baseAddress, $0.count, WineHostConnection.sendTimeout)
            }
            whw_release_right(driver)
            return
        }
        var port = mach_port_t(MACH_PORT_NULL)
        let made = whw_connection_port(portSet, &port)
        let reply = wmh_hello_reply(protocol_version: WMH_PROTOCOL_VERSION, features: hello.features & features, reserved: (0, 0))
        let sent = made == KERN_SUCCESS ? withUnsafeBytes(of: reply) {
            whw_send(driver, UInt32(WMH_KIND_HELLO_REPLY), 0, port, mach_msg_type_name_t(MACH_MSG_TYPE_MAKE_SEND),
                     $0.baseAddress, $0.count, WineHostConnection.sendTimeout)
        } : made
        guard sent == KERN_SUCCESS else {
            logger.warning("[WineHost] Answering \(exeName) (pid \(received.pid)) failed: \(String(format: "%#x", sent))")
            whw_destroy_port(port)
            whw_release_right(driver)
            return
        }
        let connection = WineHostConnection(pid: received.pid, exeName: exeName, features: reply.features, driver: driver, port: port)
        connections[port] = connection
        logger.notice("[WineHost] \(exeName) (pid \(received.pid)) connected")
        onConnect(connection)
    }

    private func drop(_ connection: WineHostConnection, tell: Bool) {
        connections[connection.port] = nil
        whw_destroy_port(connection.port)
        whw_release_right(connection.driver)
        logger.notice("[WineHost] \(connection.exeName) (pid \(connection.pid)) disconnected")
        if tell { onDisconnect(connection) }
    }

    // MARK: - The check on who may connect

    /// The executable a process runs, its links resolved.
    nonisolated static func executable(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        let length = Int(whw_pid_path(pid, &buffer, UInt32(buffer.count)))
        guard length > 0 else { return nil }
        let path = String(decoding: buffer.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    nonisolated static func path(_ path: String, isInside folder: String) -> Bool {
        let folder = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        return path.hasPrefix(folder + "/")
    }

    /// A fixed-size C string field as text.
    public nonisolated static func text<T>(_ field: T) -> String {
        withUnsafeBytes(of: field) { raw in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}

public nonisolated enum WineHostError: Error, CustomStringConvertible {
    case checkIn(name: String, result: kern_return_t)
    case portSet(result: kern_return_t)

    public var description: String {
        switch self {
        case .checkIn(let name, let result): "Checking in \(name) failed: \(String(format: "%#x", result))"
        case .portSet(let result): "Making the host's port set failed: \(String(format: "%#x", result))"
        }
    }
}

/// A message as it came off the queue, copied out of the receive buffer.
private nonisolated struct Received: Sendable {
    let pid: pid_t
    let euid: uid_t
    let local: mach_port_t
    let msgID: UInt32
    let kind: UInt32
    let serial: UInt32
    let payload: Data
    let ports: [mach_port_t]
}

/// The thread that waits on the port set and hands each message to the main
/// actor, in order. It looks for `stop` between waits of a quarter second.
private nonisolated final class Receiver: Sendable {
    private let set: mach_port_t
    private let deliver: @MainActor @Sendable (Received) -> Void
    private let stopped = Atomic<Bool>(false)

    init(set: mach_port_t, deliver: @escaping @MainActor @Sendable (Received) -> Void) {
        self.set = set
        self.deliver = deliver
    }

    func start() {
        let thread = Thread { [self] in run() }
        thread.name = "WineHost receive"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() { stopped.store(true, ordering: .relaxed) }

    private func run() {
        let capacity = Int(WHW_MAX_MESSAGE) + MemoryLayout<mach_msg_audit_trailer_t>.size
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 8)
        defer { buffer.deallocate() }
        while !stopped.load(ordering: .relaxed) {
            var message = whw_message()
            let result = whw_receive(set, buffer, capacity, 250, &message)
            if result == MACH_RCV_TIMED_OUT { continue }
            if stopped.load(ordering: .relaxed) {
                if result == KERN_SUCCESS { Self.ports(of: message).forEach(whw_release_right) }
                break
            }
            guard result == KERN_SUCCESS else {
                if result != KERN_INVALID_ARGUMENT {   // a malformed message is dropped; anything else is the set gone
                    logger.warning("[WineHost] Receiving failed: \(String(format: "%#x", result))")
                    if result == MACH_RCV_INVALID_NAME || result == MACH_RCV_PORT_DIED { break }
                }
                continue
            }
            let payload = message.payload.map { Data(bytes: $0, count: message.payload_size) } ?? Data()
            let received = Received(pid: message.pid, euid: message.euid, local: message.local, msgID: message.msg_id,
                                    kind: message.kind, serial: message.serial, payload: payload, ports: Self.ports(of: message))
            if WineHostAnswers.kinds.contains(received.kind) { WineHostAnswers.keep(received.payload, kind: received.kind, from: received.pid) }
            let deliver = self.deliver
            DispatchQueue.main.async { MainActor.assumeIsolated { deliver(received) } }
        }
    }

    private static func ports(of message: whw_message) -> [mach_port_t] {
        withUnsafeBytes(of: message.ports) { raw in Array(raw.bindMemory(to: mach_port_t.self).prefix(Int(message.port_count))) }
    }
}

/// Answers the main thread waits for while it holds its own queue up, kept
/// as they arrive on the receive thread as well as delivered as usual: a
/// live resize's size (RESIZE_SIZE_REPLY), asked for inside AppKit's
/// windowWillResize, where the main queue, which delivers everything else,
/// doesn't run till it returns.
public nonisolated enum WineHostAnswers {
    static let kinds: Set<UInt32> = [UInt32(WMH_KIND_RESIZE_SIZE_REPLY)]
    private static let kept = Mutex<[Key: Data]>([:])
    private struct Key: Hashable { let pid: pid_t, kind: UInt32 }

    static func keep(_ payload: Data, kind: UInt32, from pid: pid_t) {
        kept.withLock { $0[Key(pid: pid, kind: kind)] = payload }
    }

    /// The newest answer of `kind` from `pid`, taken: nil if none came since.
    public static func take(kind: UInt32, from pid: pid_t) -> WineHostMessage? {
        guard let payload = kept.withLock({ $0.removeValue(forKey: Key(pid: pid, kind: kind)) }) else { return nil }
        return WineHostMessage(kind: kind, serial: 0, payload: payload, ports: [])
    }

    /// Forgets any answer of `kind` from `pid`, before asking again.
    public static func forget(kind: UInt32, from pid: pid_t) {
        _ = kept.withLock { $0.removeValue(forKey: Key(pid: pid, kind: kind)) }
    }
}
