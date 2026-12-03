//
//  GameControllers.swift
//  SecondChanceKit
//
//  The game controllers connected to the Mac (gamepads, joysticks), from
//  IOKit's HID devices: each one's name, vendor and product ids and how it
//  is connected, at the start and whenever one comes or goes. A freeze was
//  met with a Bluetooth gamepad in use, so the log, a freeze's diagnostics
//  and its report say what was connected. Gamepads need no permission to
//  be listed (only keyboards ask for Input Monitoring), and nothing is read
//  from them. docs/wrapp-launch.md#a-game-that-freezes

import Foundation
import IOKit.hid

nonisolated public final class GameControllers: @unchecked Sendable {
    /// One controller.
    public struct Controller: Equatable, Sendable {
        /// Its maker's name for it, for the log and the bundle only.
        public let name: String
        public let vendorID: Int
        public let productID: Int
        /// IOKit's transport: `Bluetooth`, `USB`, `Bluetooth Low Energy`…
        public let transport: String

        public init(name: String, vendorID: Int, productID: Int, transport: String) {
            self.name = name
            self.vendorID = vendorID
            self.productID = productID
            self.transport = transport
        }

        /// The vendor and product ids, as `054c:0ce6`.
        public var ids: String { String(format: "%04x:%04x", vendorID, productID) }

        /// How it's connected, in one fixed word.
        public var transportWord: String {
            switch transport.lowercased() {
            case "bluetooth": return "bluetooth"
            case "bluetooth low energy", "bluetoothlowenergy", "ble": return "bluetooth-le"
            case "usb": return "usb"
            case "": return "unknown"
            default: return "other"
            }
        }

        /// For a report: ids and transport only, never a name.
        public var reportDescription: String { "\(ids) \(transportWord)" }

        /// For the log.
        public var logDescription: String { "\(name.isEmpty ? "Unnamed" : name) (\(ids), \(transport.isEmpty ? "unknown" : transport))" }
    }

    /// A report tag's value for `controllers`: `none`, or each one's ids and
    /// transport, in order.
    public static func reportTag(_ controllers: [Controller]) -> String {
        controllers.isEmpty ? "none" : controllers.map(\.reportDescription).sorted().joined(separator: ", ")
    }

    /// For the log and a bundle: `none`, or each one's description.
    public static func logDescription(_ controllers: [Controller]) -> String {
        controllers.isEmpty ? "none" : controllers.map(\.logDescription).joined(separator: "; ")
    }

    private let lock = NSLock()
    private var devices: [IOHIDDevice: Controller] = [:]
    private var manager: IOHIDManager?
    private var onChange: ((_ change: String, _ now: [Controller]) -> Void)?

    public init() {}

    /// What's connected now.
    public var connected: [Controller] {
        lock.withLock { Array(devices.values) }.sorted { $0.ids < $1.ids }
    }

    /// Start listing, on the main run loop: `onChange` hears of each that
    /// connects (those already connected first) or goes, with what's
    /// connected after it.
    @MainActor
    public func start(onChange: @escaping (_ change: String, _ now: [Controller]) -> Void) {
        guard manager == nil else { return }
        self.onChange = onChange
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let usages = [kHIDUsage_GD_Joystick, kHIDUsage_GD_GamePad, kHIDUsage_GD_MultiAxisController]
        let matching = usages.map { usage -> [String: Any] in
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: usage]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<GameControllers>.fromOpaque(context).takeUnretainedValue().added(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<GameControllers>.fromOpaque(context).takeUnretainedValue().removed(device)
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        // Those connected already, now rather than at the run loop's next
        // turn, so `connected` says them from the start.
        if let present = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> {
            for device in present { added(device) }
        }
    }

    private func added(_ device: IOHIDDevice) {
        let controller = Self.controller(device)
        let new = lock.withLock { devices.updateValue(controller, forKey: device) == nil }
        if new { onChange?("connected: \(controller.logDescription)", connected) }
    }

    private func removed(_ device: IOHIDDevice) {
        guard let controller = lock.withLock({ devices.removeValue(forKey: device) }) else { return }
        onChange?("disconnected: \(controller.logDescription)", connected)
    }

    private static func controller(_ device: IOHIDDevice) -> Controller {
        func property(_ key: String) -> Any? { IOHIDDeviceGetProperty(device, key as CFString) }
        return Controller(name: property(kIOHIDProductKey) as? String ?? "",
                          vendorID: (property(kIOHIDVendorIDKey) as? NSNumber)?.intValue ?? 0,
                          productID: (property(kIOHIDProductIDKey) as? NSNumber)?.intValue ?? 0,
                          transport: property(kIOHIDTransportKey) as? String ?? "")
    }
}
