//
//  ScenarioRunner.swift
//  WrappPuppeteer
//
//  Runs a test's scenario on a program that's up: on every look at its
//  window, each handler whose tag shows does what it says, until the
//  scenario's goal is reached (docs/testing.md#scenarios). Launching,
//  bringing the program up and seeing it end are ProgramRun's.

import Foundation
import AppKit
import CoreGraphics
import Logging
import SecondChanceKit
import PuppeteerCore
import WrappBuilder

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.ScenarioRunner")

final class ScenarioRunner {
    let session: Session
    let test: ProgramTest
    var scenario: Scenario { test.scenario }

    init(session: Session, test: ProgramTest) {
        self.session = session
        self.test = test
        firstClickToCheck = session.wrapp.runsInWine && session.wrapp.graphics.mayUseCncDdraw
    }

    /// The tag a handler waits on for a screen with nothing on it.
    static let blankTag = "blank"
    /// How many unrecognised pictures any launch shows before its menu (the
    /// Her logo, the menu fading in) without a splash screen having been up:
    /// a launch that saw no more isn't warned about recognising none. Kapu
    /// Cave's second launch, its intros over before the first look, saw four.
    static let unrecognisedLooksAllowed = 5

    // MARK: - What the run has done so far

    /// Whether the first click is still to come, and must be checked: only
    /// cnc-ddraw swallows a first click, so only a Wine game that may draw
    /// through it has one to check.
    var firstClickToCheck: Bool
    /// The click (or quit) that should end the program has been made.
    var ended = false
    var reachedMenu = false
    var switchedAway = false

    /// What each handler has done so far, by id.
    struct Memory {
        var actedAt = Date.distantPast
        var actedOn: ImageFingerprint?
        var acted = false
        /// Where its needle was last found, in window points.
        var lastSeen: CGPoint?
    }
    var memory: [String: Memory] = [:]
    /// The screens a whole-screen handler recognised, by name, whether
    /// it clicked them or another handler did while it waited on the
    /// cursor lock: none at all, when some are known, is warned about once
    /// the menu is up.
    var screensRecognised: Set<String> = []
    /// Looks before the menu at a picture (not a blank screen) that no
    /// recorded screen matched. A few are any launch's (the Her logo, the
    /// menu fading in); only more than that means a splash screen was up
    /// to be recognised. A launch whose first look came after its intros
    /// had played has seen none.
    var unrecognisedLooks = 0
    var loggedLockWait: String?

    // MARK: - Running

    /// Run the scenario. Nil when it reached its goal: the program has
    /// ended, or been asked to end (the caller waits for it to); else why
    /// it failed, the wrapp already ended.
    func run() -> String? {
        let wrapp = session.wrapp
        if wrapp.runsInWine && !firstClickToCheck {
            logger.notice("  ℹ️  \(wrapp.gameExeName) draws with \(wrapp.graphics.logDescription): no cnc-ddraw to swallow its first click")
        }
        for stage in scenario.stages {
            currentStage = stage
            session.journal.stageStarted(stage.id)
            let started = Date()
            let failure = runStage(stage)
            session.journal.stageEnded(stage.id, reached: failure == nil, seconds: Date().timeIntervalSince(started))
            if let failure { return failure }
            if stage.goal == .programEnds { return nil }
            // A new stage's handlers start afresh.
            memory = [:]
        }
        return nil
    }

    /// The stage running now.
    private(set) var currentStage: Scenario.Stage?

    /// What a failure to find what the stage waits for says: for a
    /// scenario of one stage, its menu never appearing, as every such
    /// scenario waits for a menu to quit from.
    var notFound: String {
        guard let stage = currentStage, scenario.stages.count > 1 else { return "The game's menu, with its Exit, never appeared" }
        return "The scenario's \(stage.id) stage didn't get as far as \(stage.goal.description)"
    }

    /// The program's state and capture at one look at its window.
    struct Look {
        let state: ControlledWindowState
        let shotPath: String
        /// Capture pixels per window point.
        let scale: Double
        let fingerprint: ImageFingerprint?
        /// The cursor lock is still working, so the first click can't be
        /// made yet.
        let lockPending: Bool
        let elapsed: String
    }

    /// Run a stage's handlers until its goal is reached: on every look at
    /// the game's window, each handler that waits for a whole-screen tag or
    /// a blank screen is tried in order, then the window is read for the
    /// rest's needles, which run in order on what was found
    /// (docs/testing.md#scenarios). Nil when the goal was reached: for
    /// `program-ends`, when the game ended as it should.
    ///
    /// The first click, whichever it is, must reach the game: a Wine game's
    /// cnc-ddraw swallows it unless the wrapp's cursor lock took the cursor
    /// first, and on a splash screen — which any click skips — nothing else
    /// would show it.
    private func runStage(_ stage: Scenario.Stage) -> String? {
        let wrapp = session.wrapp
        let stageName = scenario.stages.count > 1 ? " \(stage.id) stage" : ""
        logger.notice("🎮 Running \(scenario.id)\(stageName): handlers \(stage.handlers.map(\.id).joined(separator: ", ")), until \(stage.goal.description)")

        let handlers = stage.handlers.filter { handler in
            let applies = handler.applies(with: scenario.parameters)
            if !applies { logger.notice("  ℹ️  Handler \(handler.id) is off for \(wrapp.gameSlug) (\(handler.condition ?? ""))") }
            return applies
        }
        /// Each whole-screen tag's screens, fingerprinted once.
        var screens: [String: [SplashScreen]] = [:]
        let goalTag: String? = if case .seen(let tag) = stage.goal { tag } else { nil }
        for tag in handlers.map(\.when) + [goalTag].compactMap({ $0 }) where tag != Self.blankTag {
            let found = SplashScreen.screens(tagged: tag, in: test.needles)
            if !found.isEmpty { screens[tag] = found }
        }
        let fastHandlers = handlers.filter { $0.when == Self.blankTag || screens[$0.when] != nil }
        let readHandlers = handlers.filter { $0.when != Self.blankTag && screens[$0.when] == nil }
        let readTags = readHandlers.map(\.when) + [goalTag].compactMap { $0 }.filter { screens[$0] == nil }
        let readNeedles = Set(readTags).sorted().flatMap { test.needles.tagged($0) }.filter { $0.spec.kind != .screen }
        for (tag, list) in screens.sorted(by: { $0.key < $1.key }) {
            logger.notice("  ℹ️  \(list.count) screen(s) tagged \(tag) for \(wrapp.gameSlug): \(list.map(\.name).joined(separator: ", "))")
        }
        if let goalTag, screens[goalTag] == nil, readNeedles.allSatisfy({ !$0.spec.tags.contains(goalTag) }) {
            return "The scenario's \(stage.id) stage waits for \(goalTag), but \(wrapp.gameSlug) has no needle tagged so"
        }
        let watch = GoalWatch(goal: stage.goal, session: session)

        var clock = StageClock()
        var attempt = 0

        attemptLoop: while clock.elapsed() < stage.timeout {
            attempt += 1
            let iterationStartTime = Date()
            if attempt == 1, stage.id == scenario.stages.first?.id { NSSound.beep() }

            // A goal that doesn't need the window: a handler having acted, a
            // line logged, a file written.
            if watch.reached(memory: memory) {
                logger.notice("  🏁 [\(String(format: "%.1f", clock.elapsed()))s] \(stage.id): \(stage.goal.description)")
                return nil
            }

            // Losing focus after the ending click means the game is shutting
            // down; losing it before means something else took over the screen.
            if let front = session.lostFocus() {
                if ended { return nil }
                logger.error("❌ The game lost focus before its goal (in front: \(front))")
                return notFound
            }
            logger.notice("  → Attempt \(attempt) (elapsed: \(String(format: "%.1f", clock.elapsed()))s)")

            // The game window alone, captured by the game: nothing in front
            // of it reaches the OCR, and once the game has closed its window
            // there is nothing to capture, rather than another app's text.
            let shotPath = "\(session.directory)/attempt.png"
            guard let state = session.game.state(), state.size.width > 0,
                  let pixels = session.game.capture(to: shotPath) else {
                // No window to capture: the game may have gone. Its own
                // process, not the wrapp's, which stays up to show a failed
                // quit's alert and would keep this loop polling to its timeout.
                if !ProcessControl.isAlive(session.gamePid) {
                    if ended {
                        logger.notice("✅ Game exited")
                        return nil
                    }
                    logger.error("❌ The game exited before the scenario's goal was reached")
                    return "The game quit before the scenario reached its goal"
                }
                Thread.sleep(forTimeInterval: 0.2)
                continue
            }
            defer { try? FileManager.default.removeItem(atPath: shotPath) }
            // Until the cursor lock has finished, the first click can't be
            // made, and by then the screen may have gone: look again.
            let look = Look(state: state, shotPath: shotPath, scale: pixels.width / state.size.width,
                            fingerprint: ImageFingerprint(imageAt: shotPath),
                            lockPending: firstClickToCheck && state.cursorLock == "waiting",
                            elapsed: String(format: "%.1f", clock.elapsed()))

            if let goalTag, let fingerprint = look.fingerprint, let screensOfGoal = screens[goalTag],
               SplashScreen.match(fingerprint, among: screensOfGoal) != nil {
                logger.notice("  🏁 [\(look.elapsed)s] \(stage.id): \(goalTag) is seen")
                return nil
            }
            switch runWholeScreenHandlers(fastHandlers, screens: screens, look: look) {
            case .lookAgain, .startHandlerAgain: continue attemptLoop
            case .finished(let failure): return failure
            case .next: break
            }
            if look.fingerprint != nil, !reachedMenu { unrecognisedLooks += 1 }

            let searchStartTime = Date()
            let found = MainMenuScreen.analyze(screenshotPath: shotPath, needles: readNeedles, app: session.app)
            let searchTime = Date().timeIntervalSince(searchStartTime)
            logger.notice("    ⏱️  Search took \(String(format: "%.2f", searchTime))s")
            let setAside = clock.looked(for: searchTime)
            if setAside > 0 {
                logger.warning("⚠️  Reading the screen held the test up: \(Int(setAside)) s of it isn't counted against the program")
            }
            if let goalTag, found[goalTag] != nil {
                logger.notice("  🏁 [\(look.elapsed)s] \(stage.id): \(goalTag) is seen")
                return nil
            }

            for handler in readHandlers {
                switch runReadHandler(handler, found: found, look: look, screens: screens) {
                case .lookAgain, .startHandlerAgain: continue attemptLoop
                case .finished(let failure): return failure
                case .next: break
                }
            }

            let remainingTime = 0.2 - Date().timeIntervalSince(iterationStartTime)
            if remainingTime > 0 { Thread.sleep(forTimeInterval: remainingTime) }
        }

        // Each attempt's screenshot is deleted once analysed, so without this
        // a menu that never appeared leaves no trace of what was on screen.
        logger.error("❌ The scenario's\(stageName) goal (\(stage.goal.description)) wasn't reached within \(Int(stage.timeout))s")
        session.diagnosticCapture(prefix: "exit-not-found")
        session.optionalScreenshot(prefix: "exit-not-found")
        WindowFinder.logAllWindows()
        return notFound
    }

    /// What one handler, or one of its actions, came to.
    enum Step {
        /// Go on to the next action, or handler.
        case next
        /// Look at the screen afresh.
        case lookAgain
        /// Look at the screen afresh, the handler not having acted: its
        /// keys were given up, to start again from its screen.
        case startHandlerAgain
        /// The scenario is over: nil when it ended as it should, else why
        /// not (the wrapp already ended).
        case finished(String?)
    }

    /// Whole screens are recognised in milliseconds, where reading the
    /// window takes most of a second, so their handlers are tried first. A
    /// screen still showing after its click is clicked again only after the
    /// handler's `retry-after`: some take a click only once they have
    /// finished appearing. A different one is clicked at once. The first
    /// that acts ends the look.
    private func runWholeScreenHandlers(_ handlers: [Scenario.Handler], screens: [String: [SplashScreen]], look: Look) -> Step {
        let state = look.state
        for handler in handlers where !ended {
            var remembered = memory[handler.id, default: Memory()]
            let retry = handler.retryAfter ?? 0
            let point: CGPoint
            let name: String
            if handler.when == Self.blankTag {
                guard look.fingerprint == nil, !look.lockPending, Date().timeIntervalSince(remembered.actedAt) >= retry else { continue }
                guard case .clickAt(let fraction) = handler.actions.first(where: { if case .clickAt = $0 { true } else { false } }) else { continue }
                point = CGPoint(x: state.size.width * fraction.x, y: state.size.height * fraction.y)
                name = "blank screen"
                logger.notice("  ✓ [\(look.elapsed)s] Blank screen, which \(handler.id) clicks: clicking...")
            } else {
                guard let fingerprint = look.fingerprint, let match = SplashScreen.match(fingerprint, among: screens[handler.when] ?? []) else { continue }
                screensRecognised.insert(match.screen.name)
                if look.lockPending {
                    if loggedLockWait != match.screen.name {
                        logger.notice("  ⏳ [\(look.elapsed)s] Screen '\(match.screen.name)' — waiting for the wrapp's cursor lock before clicking")
                        loggedLockWait = match.screen.name
                    }
                    Thread.sleep(forTimeInterval: 0.2)
                    return .lookAgain
                }
                // The screen moving on from the one clicked is the click
                // having taken; until it has, only a retry.
                let unchanged = remembered.actedOn.map { fingerprint.distance(to: $0) <= SplashScreen.matchDistance } ?? false
                guard !unchanged || Date().timeIntervalSince(remembered.actedAt) >= retry else { continue }
                let fraction = match.clickFraction
                point = CGPoint(x: fraction.x * state.size.width, y: fraction.y * state.size.height)
                name = match.screen.name
                logger.notice("  ✓ [\(look.elapsed)s] Screen '\(name)' (distance \(String(format: "%.3f", match.distance))), \(handler.id) clicking...")
                remembered.actedOn = fingerprint
            }
            if let failure = click(at: point, untilEnded: !ended) {
                session.journal.failed(inHandler: handler.id)
                return .finished(failure)
            }
            screensRecognised.insert(name)
            remembered.actedAt = Date()
            remembered.acted = true
            memory[handler.id] = remembered
            return .lookAgain
        }
        return .next
    }

    /// A handler whose needles are read off the window: act on what was
    /// found, its actions in turn.
    private func runReadHandler(_ handler: Scenario.Handler, found: [String: FoundNeedle], look: Look,
                                screens: [String: [SplashScreen]]) -> Step {
        var remembered = memory[handler.id, default: Memory()]
        let quits = handler.actions.lazy.compactMap { if case .quit(let times) = $0 { times } else { nil } }.first
        let ends = handler.actions.contains(.expectEnd) || quits != nil
        guard !ended || ends else { return .next }
        if handler.once, remembered.acted { return .next }
        // Acted a moment ago: its screen may not have moved on yet.
        if let retry = handler.retryAfter, remembered.acted, Date().timeIntervalSince(remembered.actedAt) < retry { return .next }
        var target = found[handler.when].map { found in
            CGPoint(x: found.clickPoint.x / look.scale, y: found.clickPoint.y / look.scale)
        }
        if target != nil, ends, !ended, !reachedMenu {
            reachedMenu = true
            let known = screens.values.reduce(0) { $0 + $1.count }
            if known > 0, screensRecognised.isEmpty, unrecognisedLooks > Self.unrecognisedLooksAllowed {
                session.warnForTest("No splash screen was recognised: none of the \(known) recorded for \(session.wrapp.gameSlug) "
                    + "was recognised, so the recordings may no longer match the game (docs/testing.md#splash-screens)")
            }
        }
        if let seen = target {
            remembered.lastSeen = seen
        } else if let seen = remembered.lastSeen, let after = handler.repeatWhereLastSeen,
                  Date().timeIntervalSince(remembered.actedAt) >= after {
            // On a loaded machine the game can miss the click, and
            // with its own cursor then drawn over the label it may
            // never be found again.
            logger.notice("  ↻ \(handler.id): its \(handler.when) wasn't found this time — clicking where it was found before")
            target = seen
        }
        guard let point = target else { return .next }
        // As for a whole screen: not while the cursor lock is still
        // working, unless the run has already clicked its ending.
        if look.lockPending, !ended { return .next }
        // Asked to quit through the game's Quit menu item instead
        // (--quit-from-menu): at once, as that is what is tested.
        if ends, !ended, session.options.quitFromMenu, found[handler.when] != nil {
            logger.notice("  ✓ At the menu: quitting through the game's Quit menu item, as ⌘⌥Q does...")
            if let failure = pressQuit(times: quits ?? 1) {
                session.journal.failed(inHandler: handler.id)
                return .finished(failure)
            }
            return .finished(nil)
        }

        for action in handler.actions {
            let step = perform(action, handler: handler, at: point, found: found[handler.when] != nil, look: look, remembered: &remembered)
            switch step {
            case .next: continue
            case .lookAgain:
                memory[handler.id] = remembered
                return .lookAgain
            case .startHandlerAgain:
                return .startHandlerAgain
            case .finished(let failure):
                if failure != nil { session.journal.failed(inHandler: handler.id) }
                return step
            }
        }
        memory[handler.id] = remembered
        return .next
    }
}
