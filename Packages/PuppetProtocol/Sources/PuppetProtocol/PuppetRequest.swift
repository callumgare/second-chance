//
//  PuppetRequest.swift
//  PuppetProtocol
//
//  What a client may ask the in-process helper (game-<pid>.sock) and the
//  wrapp (wrapp.sock), as the line each is sent as. One request per
//  connection: a line in, a reply out, starting `ok` or `error`. Points are
//  in the game window, in points from its top left — a capture's pixels
//  divided by its scale. Options are `name=value` words after the arguments.
//  docs/wine-in-process-helpers.md#puppet-control has the table.

import CoreGraphics
import Foundation
import KeyNotation

/// The helper's protocol version, as `hello` says it: 1 (no `hello`), 2
/// (`hello`, `windows`, `down`/`up`/`drag`, `key`, `type`, `focus`), 3
/// (`scroll`), 4 (`audio`), 5 (`key` takes a key sequence's step: `*N`,
/// `:hold=`, and `gap=`), 6 (`key` takes a whole key sequence in canonical
/// form, its waits between presses spelled out; no `gap=`), 7 (`pointer`).
nonisolated public enum PuppetProtocolVersion {
    public static let current = 7
}

nonisolated public enum MouseButton: String, Sendable, CaseIterable {
    case left, right
}

/// Which way a scroll action turns the wheel.
nonisolated public enum ScrollDirection: String, Sendable, CaseIterable {
    case up, down, left, right
}

/// A request to the in-process helper, which answers for the game's window
/// from inside the game's process.
nonisolated public enum PuppetRequest: Sendable, Equatable {
    /// `ok version=<n> pid=<n> exe=<name> commands=<list> [shownby=<pid>]`.
    case hello
    /// The game window: its number, size, scale, fullscreen, focus and cursor.
    case state
    /// Every window the process has, a line each after `ok <n> windows`.
    case windows
    /// A PNG of the game window at `path`, or of `region` of it (in points),
    /// at `scale` pixels a point rather than the window's own.
    case capture(path: String, region: CGRect? = nil, scale: Double? = nil)
    /// A move, a pause for the game to see it, then the button held for
    /// `hold` ms (100), `count` times.
    case click(CGPoint, button: MouseButton? = nil, count: Int? = nil, hold: Int? = nil)
    case move(CGPoint)
    case down(CGPoint, button: MouseButton? = nil)
    case up(CGPoint, button: MouseButton? = nil)
    /// A press at `from`, `steps` moves (10) along the line, a release at `to`.
    case drag(from: CGPoint, to: CGPoint, steps: Int? = nil, hold: Int? = nil)
    /// A scroll wheel's turn at a point: `lines` down (negative: up), and
    /// `across` right (negative: left). Protocol 3.
    case scroll(CGPoint, lines: Int, across: Int? = nil)
    /// A key sequence in canonical form
    /// (`KeySequence.canonical(defaultGapMilliseconds:)`), done in turn by
    /// the helper: each key by its name (`escape`, `return`, `f5`, `a`),
    /// modifiers first (`cmd+s`), pressed and held `hold` ms (60), or held
    /// `:hold=<ms>ms`, repeating as a held Mac key does, and `wait=<ms>ms`
    /// from one's release to the next's press (protocol 6). `keys(_:hold:)`
    /// makes one from what people write.
    case key(String, hold: Int? = nil)
    /// Each character as its key, shift where it needs it.
    case type(String)
    /// The app active and the game window key.
    case focus
    /// Hand activation to the app with this pid.
    case yield(pid: Int32)
    /// Quit as the app's Quit menu item does.
    case quit
    /// Listen for `seconds` (at most 60) to the samples the game hands Core
    /// Audio, and say how loud they were (`PuppetAudio`). A Wine game only.
    /// Protocol 4.
    case audio(seconds: Double)
    /// Where the wrapp holds the pointer and which cursor shows, for a game
    /// whose windows are the wrapp's own: `ok held=<0|1> hold=<x,y,w,h|none>
    /// under=<picture|window|other> mode=<window|fullScreen> active=<0|1>
    /// cursor=<program|arrow|leave> system=<hidden|arrow|other> at=<x,y>`, in
    /// screen points, y up. Protocol 7.
    case pointer

    /// Its first word.
    public var verb: String {
        switch self {
        case .hello: "hello"
        case .state: "state"
        case .windows: "windows"
        case .capture: "capture"
        case .click: "click"
        case .move: "move"
        case .down: "down"
        case .up: "up"
        case .drag: "drag"
        case .scroll: "scroll"
        case .key: "key"
        case .type: "type"
        case .focus: "focus"
        case .yield: "yield"
        case .quit: "quit"
        case .audio: "audio"
        case .pointer: "pointer"
        }
    }

    /// The line it's sent as, without its newline.
    public var line: String {
        var words = [verb]
        var options: [(String, String)] = []
        func point(_ p: CGPoint) { words += [Self.number(p.x), Self.number(p.y)] }
        func option(_ name: String, _ value: CustomStringConvertible?) {
            if let value { options.append((name, value.description)) }
        }
        switch self {
        case .hello, .state, .windows, .focus, .quit, .pointer:
            break
        case let .capture(path, region, scale):
            words.append(path)
            option("region", region.map { [$0.minX, $0.minY, $0.width, $0.height].map(Self.number).joined(separator: ",") })
            option("scale", scale.map { String(format: "%.3f", $0) })
        case let .click(at, button, count, hold):
            point(at)
            option("button", button?.rawValue)
            option("count", count)
            option("hold", hold)
        case let .move(at):
            point(at)
        case let .down(at, button), let .up(at, button):
            point(at)
            option("button", button?.rawValue)
        case let .drag(from, to, steps, hold):
            point(from)
            point(to)
            option("steps", steps)
            option("hold", hold)
        case let .scroll(at, lines, across):
            point(at)
            words.append(String(lines))
            option("across", across)
        case let .key(keys, hold):
            words += keys.split(separator: " ").map(String.init)
            option("hold", hold)
        case let .type(text):
            words.append(Self.encoded(text))
        case let .yield(pid):
            words.append(String(pid))
        case let .audio(seconds):
            words.append(Self.number(CGFloat(seconds)))
        }
        return (words + options.map { "\($0.0)=\($0.1)" }).joined(separator: " ")
    }

    /// A request from an action's words, as `sc puppet do` is given them:
    /// `click 120 340`, `key cmd+s`, `type hello there`, `scroll 400 300 -3`.
    /// Options a person gives apart (`--button`) are passed in. Throws, saying
    /// what's wrong, for an action it doesn't know or the wrong arguments.
    public static func action(_ words: [String], button: MouseButton? = nil, count: Int? = nil,
                              hold: Int? = nil) throws -> PuppetRequest {
        guard let verb = words.first else { throw PuppetProtocolError("Say what to do: \(actionVerbs.joined(separator: ", ")).") }
        let arguments = Array(words.dropFirst())
        func numbers(_ wanted: Int) throws -> [Double] {
            let values = arguments.compactMap(Double.init)
            guard arguments.count == wanted, values.count == wanted else {
                throw PuppetProtocolError("\(verb) takes \(wanted) numbers: \(usage[verb] ?? verb).")
            }
            return values
        }
        switch verb {
        case "click":
            let n = try numbers(2)
            return .click(CGPoint(x: n[0], y: n[1]), button: button, count: count, hold: hold)
        case "move":
            let n = try numbers(2)
            return .move(CGPoint(x: n[0], y: n[1]))
        case "down", "up":
            let n = try numbers(2)
            let at = CGPoint(x: n[0], y: n[1])
            return verb == "down" ? .down(at, button: button) : .up(at, button: button)
        case "drag":
            let n = try numbers(4)
            return .drag(from: CGPoint(x: n[0], y: n[1]), to: CGPoint(x: n[2], y: n[3]), hold: hold)
        case "scroll":
            // A direction in words, not a sign: a command line takes `-3` for an option.
            let amount = arguments.count == 4 ? Int(arguments[3]) : 3
            guard arguments.count == 3 || arguments.count == 4, let x = Double(arguments[0]), let y = Double(arguments[1]),
                  let amount, amount > 0, let direction = ScrollDirection(rawValue: arguments[2]) else {
                throw PuppetProtocolError("scroll takes a point, a direction and whole lines: \(usage["scroll"] ?? "scroll").")
            }
            let at = CGPoint(x: x, y: y)
            switch direction {
            case .down: return .scroll(at, lines: amount)
            case .up: return .scroll(at, lines: -amount)
            case .right: return .scroll(at, lines: 0, across: amount)
            case .left: return .scroll(at, lines: 0, across: -amount)
            }
        case "key":
            return try keys(arguments.joined(separator: " "), hold: hold)
        case "type":
            guard !arguments.isEmpty else { throw PuppetProtocolError("type takes the text: \(usage["type"] ?? "type").") }
            return .type(arguments.joined(separator: " "))
        case "focus":
            guard arguments.isEmpty else { throw PuppetProtocolError("focus takes nothing more.") }
            return .focus
        default:
            throw PuppetProtocolError("Unknown action \(verb): \(actionVerbs.joined(separator: ", ")).")
        }
    }

    /// The actions `action(_:)` knows, in the order they're told.
    public static let actionVerbs = ["click", "move", "drag", "down", "up", "scroll", "key", "type", "focus"]

    /// How each action is written.
    public static let usage: [String: String] = [
        "click": "click <x> <y>",
        "move": "move <x> <y>",
        "down": "down <x> <y>",
        "up": "up <x> <y>",
        "drag": "drag <x> <y> <x2> <y2>",
        "scroll": "scroll <x> <y> up|down|left|right [<lines>, 3 unless given]",
        "key": "key <keys>, as up return*2, cmd+s, escape:hold=2s, escape wait=1s return or gap=100ms up up return",
        "type": "type <text>",
        "focus": "focus",
    ]

    /// From one press's release to the next's, unless the keys say
    /// (`gap=`, `wait=`).
    public static let keyGapMilliseconds = 300

    /// The request that presses keys as people write them
    /// (docs/wrappfile.md#key-sequences): the whole sequence, in canonical
    /// form, `keyGapMilliseconds` between presses unless it says otherwise.
    /// A press is held `hold` ms. Throws, naming the bad part, for keys the
    /// notation refuses.
    public static func keys(_ text: String, hold: Int? = nil) throws -> PuppetRequest {
        let sequence: KeySequence
        do {
            sequence = try KeySequence(parsing: text)
        } catch {
            throw PuppetProtocolError("\(error)")
        }
        return .key(sequence.canonical(defaultGapMilliseconds: keyGapMilliseconds), hold: hold)
    }

    /// How long to wait for its reply: keys are answered once they've all
    /// been pressed, held and waited between, a hold for frames at most
    /// `KeySequence.longestFramesHoldMilliseconds`.
    public var timeout: TimeInterval {
        guard case let .key(text, hold) = self, let sequence = try? KeySequence(parsing: text) else { return 45 }
        let milliseconds = sequence.presses(defaultGapMilliseconds: 0).reduce(0) { total, press in
            let held = press.step.holdFrames != nil ? KeySequence.longestFramesHoldMilliseconds : press.step.holdMilliseconds
            return total + (press.gapMilliseconds ?? 0) + (held ?? hold ?? 60)
        }
        return 20 + Double(milliseconds) / 1000
    }

    /// A region as people write it, `x,y,w,h` in points; nil unless it's four numbers.
    public static func region(_ text: String) -> CGRect? {
        let n = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return n.count == 4 ? CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) : nil
    }

    /// A coordinate as the helper reads it: whole numbers without a fraction.
    public static func number(_ value: CGFloat) -> String {
        value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String(Double(value))
    }

    /// Text in one word, as `type` and window titles carry it.
    static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text
    }
}

/// A request to the wrapp's own socket, wrapp.sock, about its info window.
nonisolated public enum WrappRequest: String, Sendable {
    /// `ok open=0|1 warning=0|1 [quiet=<s>]`: whether the info window and its
    /// save warning show, and while the game loads, the seconds since its
    /// launch last showed a sign of progress.
    case info
    /// Click I Understand on the save warning: `ok clicked`, or `ok pressed`
    /// when the click didn't take and the wrapp did what the button does.
    case confirm

    public var line: String { rawValue }
}

nonisolated public struct PuppetProtocolError: Error, CustomStringConvertible, Sendable {
    public let description: String
    public init(_ description: String) { self.description = description }
}
