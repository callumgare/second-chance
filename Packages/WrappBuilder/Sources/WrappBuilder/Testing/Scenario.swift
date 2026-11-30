//
//  Scenario.swift
//  WrappBuilder
//
//  How a test drives a program, as a module describes it: stages of
//  handlers, each waiting for a needle's tag, rather than a list of steps.

import Foundation
import KeyNotation

/// A scenario (`<module>/scenarios/<name>.yaml`): stages, each a set of
/// handlers that wait for a tag and say what to do when it shows, with a
/// goal that moves the scenario on and a time limit; and parameters a
/// bundle can set (docs/testing.md#scenarios). It names tags, never files,
/// so an edition with another title screen adds a needle and leaves the
/// scenario alone.
///
/// A scenario with one stage can be written without `stages:`: its
/// `handlers`, `goal` and `timeout` at the top.
public nonisolated struct Scenario: Sendable, Equatable {
    /// `nancy-drew/quit-from-menu`.
    public let id: String
    /// The scenario's parameters, with the bundle's values over its own.
    public let parameters: [String: String]
    public let stages: [Stage]
    /// The modules whose fragments it includes, in the order first included,
    /// with the tags those fragments' handlers wait for: those of the
    /// module's needles are the scenario's too.
    public var includedTags: [(module: String, tags: Set<String>)] = []

    public static func == (lhs: Scenario, rhs: Scenario) -> Bool {
        lhs.id == rhs.id && lhs.parameters == rhs.parameters && lhs.stages == rhs.stages
            && lhs.includedTags.map(\.module) == rhs.includedTags.map(\.module) && lhs.includedTags.map(\.tags) == rhs.includedTags.map(\.tags)
    }

    /// Every stage's handlers, in turn.
    public var handlers: [Handler] { stages.flatMap(\.handlers) }
    /// The seconds every stage has, together.
    public var timeout: Double { stages.reduce(0) { $0 + $1.timeout } }

    /// A part of the scenario with a goal of its own: its handlers run until
    /// it's reached, then the next stage's do.
    public struct Stage: Sendable, Equatable {
        public let id: String
        /// Seconds its handlers have to reach its goal.
        public let timeout: Double
        public let goal: Goal
        public let handlers: [Handler]
    }

    /// What ends a stage.
    public enum Goal: Sendable, Equatable {
        /// The program ends, after a handler's click or quit meant to end
        /// it (`expect-end`, `quit`): the last stage's goal.
        case programEnds
        /// A needle with this tag is found on the program's window.
        case seen(String)
        /// This handler has acted.
        case after(String)
        /// A line matching `matches` is added to a file in one of the
        /// program's stores; its first group, if any, is the scene the
        /// program says it loaded.
        case log(store: String, path: String, matches: String)
        /// A file in one of the program's stores matching `path` (a glob) is
        /// made or changed.
        case file(store: String, path: String)

        /// As a log reads it.
        public var description: String {
            switch self {
            case .programEnds: "the program ends"
            case .seen(let tag): "\(tag) is seen"
            case .after(let handler): "\(handler) has acted"
            case .log(let store, let path, let matches): "\(store)/\(path) logs /\(matches)/"
            case .file(let store, let path): "\(store)/\(path) is written"
            }
        }
    }

    public struct Handler: Sendable, Equatable {
        public let id: String
        /// The tag it waits for, or `blank` for a screen with nothing on it.
        public let when: String
        /// A parameter that must be true for it to run.
        public let condition: String?
        /// Whether it runs only once.
        public let once: Bool
        /// Seconds before it acts again on a screen it acted on that hasn't
        /// changed; nil acts again at once.
        public let retryAfter: Double?
        /// Seconds after which, when its needle isn't found, it clicks where
        /// it was last found: a menu drawn over by the program's own cursor.
        public let repeatWhereLastSeen: Double?
        public let actions: [Action]

        /// Whether its condition holds with `parameters`.
        /// On when its condition's parameter is set: `true`, or any other
        /// value but `false` or nothing (a key to press, say).
        public func applies(with parameters: [String: String]) -> Bool {
            guard let condition else { return true }
            guard let value = parameters[condition] else { return false }
            return !value.isEmpty && value != "false"
        }
    }

    public enum Action: Sendable, Equatable {
        /// Click the needle's click point.
        case click
        /// Click a point of the window, as fractions of it.
        case clickAt(Needle.Point)
        /// Run a named check the test runner offers (`menu`).
        case check(String)
        /// The click before it should end the program: nothing else runs
        /// once it has.
        case expectEnd
        /// Ask the program to quit, as its app's Quit (⌘Q) does, and expect
        /// it to end: for a program with nothing to click to quit. Pressed
        /// that many times: twice for a launch whose first Quit only asks
        /// (`--wine.quit-confirm-key`), each Quit but the last checked to
        /// have left the program running. `quit` alone is once.
        case quit(Int)
        /// Press keys, as a program waiting at a keyboard prompt needs, in
        /// the key notation (docs/wrappfile.md#key-sequences): `escape`,
        /// `cmd+q`, `up return*2`, `f12:hold=2s`, `escape wait=1s return`.
        /// Between two presses, the test runner waits for the screen to
        /// change, unless the keys give a `wait=` or `gap=`.
        case key(String)
        /// Type text into the program, a character at a time, as into a
        /// box asking for a saved game's name.
        case type(String)
        /// Listen to the program until it is heard (a 0.1 s window above
        /// -60 dBFS), and fail if it isn't within the test runner's bound:
        /// a program whose sound has stopped working.
        case expectSound
    }

    /// The scenario at `file`, with `overrides` (the bundle's parameters)
    /// over its own. `include:`s name `<module>/<fragment>`, a module's
    /// `scenarios/fragments/<fragment>.yaml`, found in `modulesRoot`: by
    /// default the folder holding the module whose scenario this is.
    public static func load(id: String, file: URL, overrides: [String: String] = [:], modulesRoot: URL? = nil) throws -> Scenario {
        let raw: Raw = try decode(file, id: id)
        let modules = modulesRoot ?? file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

        // Its handlers as written, each stage's includes laid in, and every
        // fragment's parameters under the scenario's own.
        var parameters: [String: Manifest.TestValue] = [:]
        var includedTags: [(module: String, tags: Set<String>)] = []
        func expand(_ entries: [Raw.Entry], in place: String, seen: Set<String>) throws -> [Raw.RawHandler] {
            try entries.flatMap { entry throws -> [Raw.RawHandler] in
                switch entry {
                case .handler(let handler): return [handler]
                case .include(let fragmentID):
                    guard !seen.contains(fragmentID) else {
                        throw ScenarioError(description: "\(place): \(fragmentID) includes itself")
                    }
                    let parts = fragmentID.split(separator: "/", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { throw ScenarioError(description: "\(place): include \(fragmentID) isn't <module>/<fragment>") }
                    let fragmentFile = modules.appendingPathComponent(parts[0]).appendingPathComponent("scenarios/fragments/\(parts[1]).yaml")
                    let fragment: Raw.Fragment = try decode(fragmentFile, id: fragmentID)
                    let tags = Set(fragment.handlers.compactMap { if case .handler(let handler) = $0 { handler.when } else { nil } })
                    if let index = includedTags.firstIndex(where: { $0.module == parts[0] }) {
                        includedTags[index].tags.formUnion(tags)
                    } else {
                        includedTags.append((parts[0], tags))
                    }
                    for (name, value) in fragment.parameters ?? [:] where parameters[name] == nil { parameters[name] = value }
                    return try expand(fragment.handlers, in: fragmentID, seen: seen.union([fragmentID]))
                }
            }
        }
        let written: [(id: String, timeout: Double, goal: Raw.RawGoal?, handlers: [Raw.RawHandler])]
        if let stages = raw.stages {
            guard raw.handlers == nil, raw.goal == nil else {
                throw ScenarioError(description: "\(id) has stages, so its handlers and goal go in them")
            }
            guard !stages.isEmpty else { throw ScenarioError(description: "\(id) has no stages") }
            written = try stages.map { stage in
                guard let timeout = stage.timeout ?? raw.timeout else {
                    throw ScenarioError(description: "\(id) \(stage.id): no timeout, and the scenario has none to share")
                }
                return (stage.id, timeout, stage.until, try expand(stage.handlers, in: "\(id) \(stage.id)", seen: []))
            }
        } else {
            guard let handlers = raw.handlers, let timeout = raw.timeout else {
                throw ScenarioError(description: "\(id) has neither stages nor handlers and a timeout")
            }
            if let goal = raw.goal, goal != "program-ends" {
                throw ScenarioError(description: "\(id): its goal is \(goal), but a scenario without stages can only have program-ends")
            }
            written = [("main", timeout, nil, try expand(handlers, in: id, seen: []))]
        }
        for (name, value) in raw.parameters ?? [:] { parameters[name] = value }

        var resolved = parameters.mapValues(\.text)
        for (name, value) in overrides {
            guard resolved[name] != nil else {
                throw ScenarioError(description: "\(id) has no parameter called \(name)")
            }
            resolved[name] = value
        }

        var stageIDs = Set<String>()
        let stages = try written.enumerated().map { index, stage throws -> Stage in
            guard stageIDs.insert(stage.id).inserted else { throw ScenarioError(description: "\(id) has two stages called \(stage.id)") }
            let place = "\(id) \(stage.id)"
            let handlers = try stage.handlers.map { try handler($0, parameters: resolved, in: id) }
            var handlerIDs = Set<String>()
            for handler in handlers where !handlerIDs.insert(handler.id).inserted {
                throw ScenarioError(description: "\(place) has two handlers called \(handler.id)")
            }
            let isLast = index == written.count - 1
            let writtenGoal = try stage.goal.map { try goal($0, parameters: resolved, in: place) }
            // Named apart from goal(_:parameters:in:), which a local of the
            // same name hides from Xcode 26's compiler.
            guard let stageGoal = writtenGoal ?? (isLast ? Goal.programEnds : nil) else {
                throw ScenarioError(description: "\(place): only the last stage can go without a goal (until:)")
            }
            if case .after(let handlerID) = stageGoal, !handlerIDs.contains(handlerID) {
                throw ScenarioError(description: "\(place) ends after \(handlerID), which isn't one of its handlers")
            }
            if isLast, stageGoal != .programEnds {
                throw ScenarioError(description: "\(place) is the last stage, so its goal is that the program ends, not that \(stageGoal.description)")
            }
            return Stage(id: stage.id, timeout: stage.timeout, goal: stageGoal, handlers: handlers)
        }
        return Scenario(id: id, parameters: resolved, stages: stages, includedTags: includedTags)
    }

    private static func decode<T: Decodable>(_ file: URL, id: String) throws -> T {
        do {
            return try Manifest.decodeKebab(T.self, from: YAML12.load(String(contentsOf: file, encoding: .utf8)))
        } catch let error as ScenarioError {
            throw error
        } catch {
            throw ScenarioError(description: "\(id): \(error)")
        }
    }

    private static func handler(_ handler: Raw.RawHandler, parameters: [String: String], in id: String) throws(ScenarioError) -> Handler {
        func number(_ value: Manifest.TestValue?) throws(ScenarioError) -> Double? {
            guard let value else { return nil }
            let text = try substitute(value.text, parameters: parameters, in: "\(id) \(handler.id)")
            guard let number = Double(text) else {
                throw ScenarioError(description: "\(id) \(handler.id): \(text) isn't a number of seconds")
            }
            return number
        }
        if let condition = handler.if, parameters[condition] == nil {
            throw ScenarioError(description: "\(id) \(handler.id): no parameter called \(condition)")
        }
        let place = "\(id) \(handler.id)"
        let actions = try handler.do.map { raw throws(ScenarioError) -> Action in
            switch raw.action {
            case .ready(.key(let written)):
                // Checked here, so a bundle's keys the notation
                // refuses fail its check, not its test.
                let keys = try substitute(written, parameters: parameters, in: place)
                if !keys.isEmpty {
                    do {
                        _ = try KeySequence(parsing: keys)
                    } catch {
                        throw ScenarioError(description: "\(place): key \(keys): \(error) (docs/wrappfile.md#key-sequences)")
                    }
                }
                return .key(keys)
            case .ready(.type(let written)):
                let text = try substitute(written, parameters: parameters, in: place)
                if let unknown = text.first(where: { key(typing: $0) == nil }) {
                    throw ScenarioError(description: "\(place): type can't type \(unknown)")
                }
                return .type(text)
            case .ready(let action):
                return action
            case .quitTimes(let text):
                let value = try substitute(text, parameters: parameters, in: place)
                guard let times = Int(value), (1...5).contains(times) else {
                    throw ScenarioError(description: "\(place): quit \(value) times isn't a whole number from 1 to 5")
                }
                return .quit(times)
            }
        }
        return Handler(id: handler.id, when: try substitute(handler.when, parameters: parameters, in: place), condition: handler.if,
                       once: handler.once ?? false, retryAfter: try number(handler.retryAfter),
                       repeatWhereLastSeen: try number(handler.repeatWhereLastSeen), actions: actions)
    }

    private static func goal(_ raw: Raw.RawGoal, parameters: [String: String], in place: String) throws(ScenarioError) -> Goal {
        switch raw {
        case .programEnds: return .programEnds
        case .seen(let tag): return .seen(try substitute(tag, parameters: parameters, in: place))
        case .after(let handler): return .after(handler)
        case .log(let store, let path, let matches):
            let pattern = try substitute(matches, parameters: parameters, in: place)
            do {
                _ = try NSRegularExpression(pattern: pattern)
            } catch {
                throw ScenarioError(description: "\(place): /\(pattern)/ isn't a regular expression: \(error.localizedDescription)")
            }
            return .log(store: try substitute(store, parameters: parameters, in: place),
                        path: try substitute(path, parameters: parameters, in: place), matches: pattern)
        case .file(let store, let path):
            return .file(store: try substitute(store, parameters: parameters, in: place),
                         path: try substitute(path, parameters: parameters, in: place))
        }
    }

    /// The key that types `character`, in the key notation: `space` for a
    /// space, else the character itself; nil for one no key types.
    static func key(typing character: Character) -> String? {
        character == " " ? "space" : KeySequence.keyName(String(character))
    }

    /// `text` as keys to press in turn, in the key notation, a short gap
    /// between each rather than waiting for the picture to change: a
    /// letter typed into a box changes little.
    public static func keys(typing text: String) -> String {
        "gap=120ms " + text.compactMap { key(typing: $0) }.joined(separator: " ")
    }

    static func substitute(_ text: String, parameters: [String: String], in place: String) throws(ScenarioError) -> String {
        guard text.hasPrefix("${"), text.hasSuffix("}") else { return text }
        let name = String(text.dropFirst(2).dropLast())
        guard let value = parameters[name] else { throw ScenarioError(description: "\(place): no parameter called \(name)") }
        return value
    }

    // MARK: - As written

    /// An action as written: one ready as it is, or a quit whose count may be a parameter.
    enum RawKind: Equatable {
        case ready(Action)
        case quitTimes(String)
    }

    struct Raw: Decodable {
        let goal: String?
        let timeout: Double?
        let parameters: [String: Manifest.TestValue]?
        let handlers: [Entry]?
        let stages: [RawStage]?

        struct RawStage: Decodable {
            let id: String
            let timeout: Double?
            let until: RawGoal?
            let handlers: [Entry]
        }

        /// A fragment of handlers (`<module>/scenarios/fragments/<name>.yaml`),
        /// which a stage includes: its handlers, and parameters they use.
        struct Fragment: Decodable {
            let parameters: [String: Manifest.TestValue]?
            let handlers: [Entry]
        }

        /// A handler, or `{ include: <module>/<fragment> }`.
        enum Entry: Decodable {
            case handler(RawHandler)
            case include(String)

            init(from decoder: Decoder) throws {
                let keyed = try decoder.container(keyedBy: Update.AnyKey.self)
                if let key = Update.AnyKey(stringValue: "include"), keyed.contains(key) {
                    guard keyed.allKeys.count == 1 else {
                        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "an include has nothing beside it"))
                    }
                    self = .include(try keyed.decode(String.self, forKey: key))
                } else {
                    self = .handler(try RawHandler(from: decoder))
                }
            }
        }

        /// `program-ends`, `{ seen: <tag> }`, `{ after: <handler> }`,
        /// `{ log: { store, path, matches } }` or `{ file: { store, path } }`.
        enum RawGoal: Decodable {
            case programEnds
            case seen(String)
            case after(String)
            case log(store: String, path: String, matches: String)
            case file(store: String, path: String)

            struct LogSpec: Decodable {
                let store: String
                let path: String
                let matches: String
            }

            struct FileSpec: Decodable {
                let store: String
                let path: String
            }

            init(from decoder: Decoder) throws {
                if let word = try? decoder.singleValueContainer().decode(String.self) {
                    guard word == "program-ends" else {
                        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no goal called \(word)"))
                    }
                    self = .programEnds
                    return
                }
                let keyed = try decoder.container(keyedBy: Update.AnyKey.self)
                func key(_ name: String) -> Update.AnyKey? {
                    Update.AnyKey(stringValue: name).flatMap { keyed.contains($0) ? $0 : nil }
                }
                if let seen = key("seen") {
                    self = .seen(try keyed.decode(String.self, forKey: seen))
                } else if let after = key("after") {
                    self = .after(try keyed.decode(String.self, forKey: after))
                } else if let log = key("log") {
                    let spec = try keyed.decode(LogSpec.self, forKey: log)
                    self = .log(store: spec.store, path: spec.path, matches: spec.matches)
                } else if let file = key("file") {
                    let spec = try keyed.decode(FileSpec.self, forKey: file)
                    self = .file(store: spec.store, path: spec.path)
                } else {
                    let goals = "program-ends, { seen: … }, { after: … }, { log: { store, path, matches } } or { file: { store, path } }"
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a goal is \(goals)"))
                }
            }
        }

        struct RawHandler: Decodable {
            let id: String
            let when: String
            let `if`: String?
            let once: Bool?
            let retryAfter: Manifest.TestValue?
            let repeatWhereLastSeen: Manifest.TestValue?
            let `do`: [RawAction]
        }

        /// `click`, `expect-end`, `quit`, `expect-sound`, `{ click: { x, y } }`, `{ check: menu }`,
        /// `{ key: escape }`, `{ type: "SC TEST" }` or `{ quit: 2 }` (`"${quits}"`).
        struct RawAction: Decodable {
            let action: RawKind

            init(from decoder: Decoder) throws {
                if let word = try? decoder.singleValueContainer().decode(String.self) {
                    switch word {
                    case "click": action = .ready(.click)
                    case "expect-end": action = .ready(.expectEnd)
                    case "quit": action = .ready(.quit(1))
                    case "expect-sound": action = .ready(.expectSound)
                    default:
                        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no action called \(word)"))
                    }
                    return
                }
                let keyed = try decoder.container(keyedBy: Update.AnyKey.self)
                if let key = Update.AnyKey(stringValue: "click"), keyed.contains(key) {
                    action = .ready(.clickAt(try keyed.decode(Needle.Point.self, forKey: key)))
                } else if let key = Update.AnyKey(stringValue: "check"), keyed.contains(key) {
                    action = .ready(.check(try keyed.decode(String.self, forKey: key)))
                } else if let key = Update.AnyKey(stringValue: "key"), keyed.contains(key) {
                    action = .ready(.key(try keyed.decode(String.self, forKey: key)))
                } else if let key = Update.AnyKey(stringValue: "type"), keyed.contains(key) {
                    action = .ready(.type(try keyed.decode(String.self, forKey: key)))
                } else if let key = Update.AnyKey(stringValue: "quit"), keyed.contains(key) {
                    action = .quitTimes(try keyed.decode(Manifest.TestValue.self, forKey: key).text)
                } else {
                    let actions = "click, expect-end, quit, expect-sound, { click: … }, { check: … }, { key: … }, { type: … } or { quit: <times> }"
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "an action is \(actions)"))
                }
            }
        }
    }
}

public nonisolated struct ScenarioError: Error, CustomStringConvertible, Equatable {
    public let description: String

    public init(description: String) { self.description = description }
}
