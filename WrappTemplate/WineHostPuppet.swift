//
//  WineHostPuppet.swift
//  WrappTemplate
//
//  Puppet control for a Wine game whose windows the wrapp shows as its own
//  (docs/wine.md): the in-process helper still serves WrappPuppeteer's
//  game-<pid>.sock, but the game has no window of its own, so the helper
//  (the wine module's InProcessHelpers/wine_host_screen.m) asks this for the
//  picture and hands it the input, one line each way on the socket
//  WINE_HOST_PUPPET names. Points are the window's content's, top-left
//  origin; a picture is one pixel a point. Only when WrappPuppeteer started
//  the wrapp: a player's launch never sets the variable.

import AppKit
import Foundation
import ImageIO
import Logging
import ScreenCaptureKit
import SecondChanceKit
import UniformTypeIdentifiers

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.WineHostPuppet")

nonisolated enum WineHostPuppet {
    /// The socket's path, in WrappPuppeteer's directory.
    static func socketPath(in directory: String) -> String {
        (directory as NSString).appendingPathComponent("wine-host-\(getpid()).sock")
    }

    /// The variables that point the game's helper here.
    static func variables(socket: String) -> [String: String] {
        ["WINE_HOST_PUPPET": socket, "WINE_HOST_PUPPET_PID": String(getpid())]
    }

    /// Serves `host`'s windows on `path`, on a thread of its own.
    static func start(path: String, host: WineWindowHost) {
        let box = HostBox(host: host)
        let thread = Thread { serve(path: path, box: box) }
        thread.name = "WineHostPuppet"
        thread.start()
    }

    /// The host, reached only on the main thread.
    private final class HostBox: @unchecked Sendable {
        let host: WineWindowHost
        init(host: WineWindowHost) { self.host = host }
    }

    private static func serve(path: String, box: HostBox) {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
            logger.error("[Puppet] Can't listen on \(path): too long for a Unix socket")
            return
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8)
            buffer[path.utf8.count] = 0
        }
        unlink(path)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard server >= 0, bound == 0, listen(server, 8) == 0 else {
            logger.error("[Puppet] Can't listen on \(path): \(String(cString: strerror(errno)))")
            return
        }
        logger.notice("[Puppet] The game's windows are answered for on \(path)")
        while true {
            let client = accept(server, nil, nil)
            guard client >= 0 else { continue }
            // One connection at a time is enough: the helper asks one thing at once.
            var buffer = [UInt8](repeating: 0, count: 2048)
            let count = read(client, &buffer, buffer.count - 1)
            if count > 0 {
                let request = String(decoding: buffer[0..<count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let reply = handle(request, box: box)
                _ = (reply + "\n").withCString { write(client, $0, strlen($0)) }
            }
            close(client)
        }
    }

    private static func handle(_ request: String, box: HostBox) -> String {
        let words = request.split(separator: " ", maxSplits: 3).map(String.init)
        guard words.count >= 2, let pid = pid_t(words[1]) else { return "error bad request: \(request)" }
        let numbers = words.dropFirst(2).flatMap { $0.split(separator: " ") }.compactMap { Double($0) }
        switch words[0] {
        case "size":
            return onMain {
                guard let window = box.host.mainWindow(ofProcess: pid) else { return "error no window" }
                let size = window.contentRect(forFrameRect: window.frame).size
                return "ok \(Int(size.width)) \(Int(size.height))"
            }
        case "picture":
            guard words.count >= 3 else { return "error no path" }
            return picture(pid: pid, path: words.dropFirst(2).joined(separator: " "), box: box)
        case "mouse" where numbers.count >= 2:
            return onMain {
                guard let window = box.host.mainWindow(ofProcess: pid) else { return "error no window" }
                box.host.postMouse(to: CGPoint(x: numbers[0], y: numbers[1]), in: window)
                return "ok"
            }
        case "button" where numbers.count >= 2:
            return onMain {
                guard let window = box.host.mainWindow(ofProcess: pid) else { return "error no window" }
                box.host.postButton(Int(numbers[0]), down: numbers[1] != 0, in: window)
                return "ok"
            }
        case "key" where numbers.count >= 2:
            return onMain {
                guard let window = box.host.mainWindow(ofProcess: pid) else { return "error no window" }
                box.host.postKey(UInt16(numbers[0]), down: numbers[1] != 0, in: window)
                return "ok"
            }
        case "state":
            return onMain {
                guard let window = box.host.mainWindow(ofProcess: pid) else { return "error no window" }
                let size = window.contentRect(forFrameRect: window.frame).size
                let fullscreen = window.styleMask.contains(.fullScreen)
                    || (!window.styleMask.contains(.titled) && window.screen.map { window.frame.contains($0.frame) } == true)
                return "ok \(fullscreen ? 1 : 0) \(window.isKeyWindow ? 1 : 0) \(NSApp.isActive ? 1 : 0) \(Int(size.width)) \(Int(size.height))"
            }
        case "focus":
            return onMain {
                guard let window = box.host.mainWindow(ofProcess: pid) else { return "error no window" }
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
                return "ok"
            }
        case "yield" where numbers.count >= 1:
            return onMain {
                guard let app = NSRunningApplication(processIdentifier: pid_t(numbers[0])) else { return "error no app \(Int(numbers[0]))" }
                NSApp.yieldActivation(to: app)
                return "ok"
            }
        case "quit":
            // The wrapp's own Quit, as its menu item: the game's quit keys, or
            // its Wine's quit request (`WineRuntime.quitInWrapp`).
            return onMain {
                NSApp.terminate(nil)
                return "ok"
            }
        default:
            return "error unknown request: \(request)"
        }
    }

    /// The window's content as it's shown, one pixel a point, written as a
    /// PNG: captured by ScreenCaptureKit, which a process may do to its own
    /// windows with no permission.
    private static func picture(pid: pid_t, path: String, box: HostBox) -> String {
        let target: (number: CGWindowID, content: CGRect)? = onMain {
            guard let window = box.host.mainWindow(ofProcess: pid) else { return nil }
            let content = window.contentRect(forFrameRect: window.frame)
            // The content in the window, top-left origin, in points.
            let rect = CGRect(x: content.minX - window.frame.minX, y: window.frame.maxY - content.maxY,
                              width: content.width, height: content.height)
            return (CGWindowID(window.windowNumber), rect)
        }
        guard let target else { return "error no window" }
        let result = Blocking.wait { () -> String in
            do {
                // The app's own windows, which needs no permission (macOS 14.4).
                let content = try await SCShareableContent.currentProcess
                guard let window = content.windows.first(where: { $0.windowID == target.number }) else {
                    return "error the window isn't among the app's"
                }
                let configuration = SCStreamConfiguration()
                configuration.sourceRect = target.content
                configuration.width = Int(target.content.width)
                configuration.height = Int(target.content.height)
                configuration.showsCursor = false
                configuration.ignoreShadowsSingleWindow = true
                let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window),
                                                                       configuration: configuration)
                guard let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                                        UTType.png.identifier as CFString, 1, nil) else {
                    return "error can't write \(path)"
                }
                CGImageDestinationAddImage(destination, image, nil)
                return CGImageDestinationFinalize(destination) ? "ok" : "error can't write \(path)"
            } catch {
                return "error capture failed: \(error.localizedDescription)"
            }
        }
        if !result.hasPrefix("ok") { logger.warning("[Puppet] Capturing the game's window: \(result)") }
        return result
    }

    /// Runs `work` on the main thread and waits for it.
    private static func onMain<T: Sendable>(_ work: @MainActor () -> T) -> T {
        DispatchQueue.main.sync { MainActor.assumeIsolated(work) }
    }
}
