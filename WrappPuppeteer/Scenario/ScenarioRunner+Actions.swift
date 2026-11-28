//
//  ScenarioRunner+Actions.swift
//  WrappPuppeteer
//
//  What each of a handler's actions does (`Scenario.Action`): clicks, keys,
//  checks, listening, quitting and expecting the end.

import Foundation
import AppKit
import CoreGraphics
import Logging
import SecondChanceKit
import PuppeteerCore
import WrappBuilder

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.ScenarioRunner")

extension ScenarioRunner {
    /// Do one of `handler`'s actions, its needle found at window point
    /// `point` (or where it was last found, when `found` is false).
    func perform(_ action: Scenario.Action, handler: Scenario.Handler, at point: CGPoint, found: Bool, look: Look,
                 remembered: inout Memory) -> Step {
        let state = look.state
        switch action {
        case .check(let check):
            guard !ended, found else { return .next }
            guard check == "menu" else {
                session.forceQuit()
                return .finished("The scenario asks for a check called \(check), which WrappPuppeteer doesn't have")
            }
            switch MenuCheck(session: session).run(state: state, shotPath: look.shotPath, switchedAway: &switchedAway) {
            case .lookAgain:
                // The menu is looked at again because the picture may not
                // have settled (framed wrongly, or coming back from being
                // switched away), so where its quit was seen is forgotten:
                // clicked there blind when a look mid-change missed it,
                // Waverly Academy's quit then ignored every click.
                remembered.lastSeen = nil
                return .lookAgain
            case .done: return .next
            case .failed(let failure):
                session.forceQuit()
                return .finished(failure)
            }

        case .click, .clickAt:
            if let front = session.lostFocus() {
                if ended { return .finished(nil) }
                logger.error("❌ The game lost focus before \(handler.id)'s click (in front: \(front))")
                session.forceQuit()
                return .finished(notFound)
            }
            var clickAt = point
            if case .clickAt(let fraction) = action {
                clickAt = CGPoint(x: state.size.width * fraction.x, y: state.size.height * fraction.y)
            }
            logger.notice(remembered.acted ? "  ✓ \(handler.id): clicking its \(handler.when) again..." : "  ✓ \(handler.id): found its \(handler.when), clicking...")
            if let failure = click(at: clickAt, untilEnded: !ended) {
                session.forceQuit()
                return .finished(failure)
            }
            remembered.acted = true
            remembered.actedAt = Date()
            return .next

        case .key(let keys):
            let step = press(keys, handler: handler)
            if case .next = step {
                remembered.acted = true
                remembered.actedAt = Date()
            }
            return step

        case .type(let text):
            logger.notice("  ✓ \(handler.id): typing \"\(text)\"...")
            let step = press(Scenario.keys(typing: text), handler: handler, typing: true)
            if case .next = step {
                remembered.acted = true
                remembered.actedAt = Date()
            }
            return step

        case .expectSound:
            guard !ended else { return .next }
            logger.notice("  ✓ \(handler.id): found its \(handler.when), listening for its sound...")
            if let failure = soundFailure() {
                session.diagnosticCapture(prefix: "no-sound")
                session.forceQuit()
                return .finished(failure)
            }
            remembered.acted = true
            remembered.actedAt = Date()
            return .next

        case .quit(let times):
            logger.notice("  ✓ \(handler.id): found its \(handler.when), quitting the program as its app's Quit does...")
            if let failure = pressQuit(times: times) {
                session.forceQuit()
                return .finished(failure)
            }
            return .finished(nil)

        case .expectEnd:
            ended = true
            memory[handler.id] = remembered
            Thread.sleep(forTimeInterval: 1)
            // The game draws its own cursor into the frame, so
            // left on the button it hides part of the label (or
            // hover-highlights it) and a retry can't find it.
            // Parked against the left edge, clear of the centred
            // menu text and of the bottom-right corner.
            session.game.move(to: CGPoint(x: 20, y: state.size.height / 2))
            if !ProcessControl.isAlive(session.gamePid) {
                logger.notice("✅ Game exited successfully")
                return .finished(nil)
            }
            return .next
        }
    }

    // MARK: - Clicks

    /// Click a window point, checking the first click wasn't swallowed;
    /// the failure if it was. Only cnc-ddraw swallows a first click, so
    /// only a Wine game that may draw through it has one to check.
    /// `untilEnded`: nothing has yet been done to end the game, so a click
    /// it has gone before is a game that quit by itself.
    func click(at point: CGPoint, untilEnded: Bool) -> String? {
        var heldBefore: Bool?
        if firstClickToCheck {
            firstClickToCheck = false
            let before = cursorBeforeFirstClick()
            if let failure = before.failure { return failure }
            heldBefore = before.held
        }
        // A click that can't land because the game has already gone, before
        // anything was done to end it, means the game quit by itself, which
        // waiting for it to exit would take for its Quit working. The
        // Deadly Device on Wine 11.22 quit 2 s after being switched away
        // from, as the menu's Quit was about to be clicked.
        if !session.game.click(at: point), untilEnded, !ProcessControl.isAlive(session.gamePid) {
            logger.error("❌ The game had quit by itself before it could be clicked")
            return "The game quit by itself before it could be clicked"
        }
        session.showClick(at: point)
        if heldBefore == false, firstClickWasSwallowed() {
            logger.error(
                "❌ The first click is what took the cursor: cnc-ddraw swallowed it, so the wrapp's cursor lock didn't take hold — see '[CursorLock]' in the wrapp's log"
            )
            session.diagnosticCapture(prefix: "first-click-swallowed")
            return "The game's first click was swallowed: cnc-ddraw took the cursor on it rather than from the wrapp's cursor lock"
        }
        return nil
    }

    /// Whether the game held the cursor just before WrappPuppeteer's first
    /// click, once the wrapp's cursor lock has finished: nil for a game that
    /// doesn't say (one built before it could), or whose lock never finished
    /// — the reason, then, in `failure`. A cursor lock that is `off` still
    /// counts: unarmed in a cnc-ddraw game, the first click is swallowed, and
    /// in a ScummVM game nothing ever holds the cursor.
    private func cursorBeforeFirstClick() -> (held: Bool?, failure: String?) {
        let start = Date()
        var lastLog = Date.distantPast
        while true {
            guard let state = session.game.state() else {
                // A loaded Mac can miss one reply; a game that never answers
                // has bigger problems, which the clicks will show.
                if Date().timeIntervalSince(start) >= 30 {
                    logger.warning("⚠️  The game didn't say whether it held the cursor; not checking the first click")
                    return (nil, nil)
                }
                Thread.sleep(forTimeInterval: 0.5)
                continue
            }
            switch state.cursorLock {
            case nil:
                return (nil, nil)
            case "waiting":
                if Date().timeIntervalSince(start) >= session.options.cursorLockSettleTimeout {
                    let waited = Int(session.options.cursorLockSettleTimeout)
                    return (nil, "The wrapp's cursor lock was still waiting \(waited)s before the first click — see '[CursorLock]' in the wrapp's log")
                }
                if Date().timeIntervalSince(lastLog) >= 10 {
                    logger.notice("  ⏳ Waiting for the wrapp's cursor lock to finish before clicking...")
                    lastLog = Date()
                }
                Thread.sleep(forTimeInterval: 0.5)
            default:
                logger.notice("  ℹ️  Before the first click: cursor lock \(state.cursorLock ?? "?"), cursor \(state.cursorHeld ? "held" : "free")")
                return (state.cursorHeld, nil)
            }
        }
    }

    /// Whether the first click is what got cnc-ddraw to take the cursor —
    /// which it does on the first button release in its window, eating that
    /// click. Only asked when the cursor was free before it. A Direct3D game
    /// never takes it, and a game that quit has nothing to ask.
    private func firstClickWasSwallowed() -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            guard let state = session.game.state() else { return false }
            // The app was deactivated and the cursor lock has started over:
            // a lock now may be its middle click's, not ours.
            if state.cursorLock == "waiting" {
                logger.warning("⚠️  The wrapp's cursor lock started again during the first click; can't tell whether it was swallowed")
                return false
            }
            if state.cursorHeld { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    // MARK: - Keys

    /// Keys in the notation (docs/wrappfile.md#key-sequences), done in turn
    /// (a program's own menu, for one that ignores ⌘Q), a press at a time:
    /// between two, the `wait=` or `gap=` the keys give, or else until the
    /// screen changes; a held step is held by the helper.
    /// `typing`: text into a box, which, like keys with a `gap=` of their own,
    /// changes the picture too little to wait on, so nothing is waited for
    /// but the gaps the keys give.
    private func press(_ keys: String, handler: Scenario.Handler, typing: Bool = false) -> Step {
        let sequence: KeySequence
        do {
            sequence = try KeySequence(parsing: keys)
        } catch {
            session.forceQuit()
            return .finished("The scenario's keys \(keys) can't be pressed: \(error)")
        }
        // Keys that give their own pace (`gap=`, or typing) change the picture
        // too little to wait on: only their gaps are waited for.
        let paced = typing || sequence.gapMilliseconds != nil
        var before: ImageFingerprint?
        var last: String?
        for press in sequence.presses() {
            let pressing = press.step.notation
            if let last {
                if let gap = press.gapMilliseconds {
                    Thread.sleep(forTimeInterval: Double(gap) / 1000)
                } else {
                    session.waitForChange(from: before, after: last)
                }
            }
            // A key reaches only the app in front: one pressed
            // while something else is (a build's installer
            // starting beside the test) is lost, and the rest of
            // the sequence would land somewhere it wasn't meant
            // for. So the sequence is given up, the game brought
            // back, and the handler starts it again from its
            // screen, not having acted.
            guard session.isFocused else {
                switch session.regainFocus(before: pressing) {
                case .focused: return .startHandlerAgain
                case .timedOut, .blocked:
                    session.forceQuit()
                    return .finished(notFound)
                }
            }
            if !paced {
                logger.notice("  ✓ \(handler.id): found its \(handler.when), pressing \(pressing)...")
                before = session.pictureProbe()
            }
            guard session.game.press(pressing) else {
                session.forceQuit()
                return .finished("Couldn't press \(pressing) in the program (its helper may predate keys)")
            }
            last = pressing
        }
        if let last, !paced { session.waitForChange(from: before, after: last) }
        if paced { logger.notice("  ✓ \(handler.id): pressed \(keys)") }
        return .next
    }

    // MARK: - Quitting

    /// How long after a Quit that should only ask the program is checked to
    /// be still running, before the next Quit.
    static let askedQuitCheck: TimeInterval = 1

    /// Ask the program to quit as its app's Quit does, `times` times. Once,
    /// it's a single Quit, as before. More, for a launch whose first Quit
    /// only asks (`--wine.quit-confirm-key`): each Quit but the last is
    /// checked to have left the program running a second later, then the
    /// last is pressed, and the caller waits for the program to end as
    /// usually (its bound allows for confirm keys pressed in turn, 2.5 s apart).
    /// The failure, if a Quit couldn't be asked or ended the program early.
    func pressQuit(times: Int) -> String? {
        for press in 1...max(1, times) {
            if times > 1 { logger.notice("    Quit \(press) of \(times)") }
            guard session.game.quitApp() else { return "Couldn't ask the program to quit" }
            guard press < times else { break }
            Thread.sleep(forTimeInterval: Self.askedQuitCheck)
            guard ProcessControl.isAlive(session.gamePid) else {
                logger.error("❌ Quit \(press) of \(times) ended the program; with --wine.quit-confirm-key it should only ask")
                return "Quit \(press) of \(times) ended the program; with --wine.quit-confirm-key it should only ask"
            }
            logger.notice("    ✓ still running \(Int(Self.askedQuitCheck))s after Quit \(press) of \(times), as a Quit that asks should be")
        }
        if times > 1 { logger.notice("    expecting it to end after Quit \(times) of \(times)") }
        return nil
    }

    // MARK: - Sound

    /// How long a program has to be heard (`expect-sound`), and how long each
    /// listen is: a game's music can start a few seconds after its screen.
    static let soundWait: TimeInterval = 15
    static let soundListen: TimeInterval = 3

    /// Listen until the program is heard, for at most `soundWait`: nil once a
    /// 0.1 s window is above -60 dBFS, else the failure. Measured inside the
    /// game's process by its helper (docs/wine-in-process-helpers.md#audio-levels),
    /// so it needs no permission and hears nothing else on the Mac.
    private func soundFailure() -> String? {
        let started = Date()
        var last: PuppetAudio?
        while Date().timeIntervalSince(started) < Self.soundWait {
            switch session.game.listen(seconds: Self.soundListen) {
            case .failure(let error):
                logger.error("❌ Couldn't measure the program's sound: \(error)")
                return "Couldn't measure the program's sound (\(error)); its helper may predate the audio measure"
            case .success(let audio):
                last = audio
                let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
                logger.notice("    🔊 [\(elapsed)s] \(audio.summary)")
                for row in AudioLevel.rows(audio.levels) { logger.notice("       \(row)") }
                if audio.verdict != .silent {
                    logger.notice("  ✅ The program is heard")
                    return nil
                }
            }
        }
        let why = last.map { $0.hooked ? "every 0.1 s window under -60 dBFS" : "it never opened its sound output" } ?? "nothing measured"
        logger.error("❌ The program made no sound in \(Int(Self.soundWait))s (\(why))")
        return "The program made no sound in \(Int(Self.soundWait)) s (\(why)): its sound isn't working"
    }
}
