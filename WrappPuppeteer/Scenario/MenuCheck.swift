//
//  MenuCheck.swift
//  WrappPuppeteer
//
//  The check a scenario asks for at a program's menu (`check: menu`): the
//  picture framed rightly in its bars, and switching away and back as a
//  player would.

import Foundation
import AppKit
import CoreGraphics
import Logging
import PuppeteerCore
import SecondChanceKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.MenuCheck")

/// The menu, fully drawn, is what every run reaches, so its frame is checked
/// the first time it's found, and again after switching away from the game
/// and back.
struct MenuCheck {
    let session: Session

    /// What the check came to.
    enum Outcome {
        /// It looked again, or switched away and back: look at the screen
        /// afresh before going on.
        case lookAgain
        /// Nothing more to do this time.
        case done
        /// The check failed, ending the run.
        case failed(String)
    }

    /// How long switching away from the game, or back to it, may take.
    static let switchBackSeconds: TimeInterval = 15

    /// Light in a bar that comes and goes isn't the picture's framing. The
    /// corner Steam's overlay notice shows in is left out for a game started
    /// through Steam, so it doesn't hold the check up; for anything else
    /// that comes and goes (a cursor, a notice somewhere unexpected), a
    /// capture that fails is taken again, every second, for this long, and
    /// the framing is wrong only if none of them passes.
    static let pictureFrameRecheckSeconds: TimeInterval = 12

    /// Run the check on the menu captured at `shotPath`; `switchedAway` says
    /// whether this run has already switched away and back.
    func run(state: ControlledWindowState, shotPath: String, switchedAway: inout Bool) -> Outcome {
        var lookedAgain = false
        if let failure = pictureFrameFailure(capturePath: shotPath, windowSize: state.size, lookedAgain: &lookedAgain) {
            return .failed(failure)
        }
        // A picture framed wrongly at first, as a Direct3D game's is for a
        // moment after being switched back to, had its quit found where it
        // was drawn then: Ransom of the Seven Ships' was 80 points left of
        // where it settled, and the click opened its Save Game box, which
        // every click after it then missed. So the menu is looked at again.
        if lookedAgain { return .lookAgain }
        guard !switchedAway else { return .done }
        switchedAway = true
        if let failure = switchAwayAndBackFailure() {
            return .failed(failure)
        }
        // The menu again, to check its frame as it is now.
        return .lookAgain
    }

    /// Switch away from the game and back as a player would, and say why
    /// that went wrong, or nil. The game hands activation to the Finder,
    /// which is then activated, as Cmd-Tab to it does, so macOS slides off the
    /// game's fullscreen Space to the desktop; then WrappPuppeteer opens the
    /// wrapp as a click on its Dock icon does. The game has to be active
    /// again within `switchBackSeconds`: a Wine game's process has no Dock
    /// icon of its own, so the wrapp brings it forward. A Direct3D game
    /// whose mode Wine emulates once came back with its picture half a screen
    /// up; the caller checks the frame again once this returns. Not being
    /// able to switch away at all is the test's problem, not the game's, so
    /// it's only warned about.
    private func switchAwayAndBackFailure() -> String? {
        let game = session.game
        logger.notice("🔀 Switching away from the game to the Finder, then back by opening the game's app as its Dock icon would...")
        let switched = ProcessControl.switchTo(bundleIdentifier: "com.apple.finder") { pid in
            game.yieldActivation(to: pid)
        }
        // Away means inactive and off the screen: the slide to the desktop
        // takes a moment.
        let isAway = { (state: ControlledWindowState?) in state?.active == false && state?.onActiveSpace != true }
        let away = Date().addingTimeInterval(Self.switchBackSeconds)
        while switched, !isAway(game.state()), Date() < away {
            ProcessControl.handleEvents(for: 0.2)
        }
        guard game.state()?.active == false else {
            session.warnForTest("Couldn't switch away from the game, so coming back to it through the Dock wasn't checked")
            return nil
        }
        if game.state()?.onActiveSpace == true {
            session.warnForTest("The screen stayed on the game's Space after switching away, so coming back to it wasn't really checked")
        }
        logger.notice("   Switched away; opening the game's app...")
        ProcessControl.reopen(appPath: session.wrapp.appPath)
        // Back means active and on screen: an app made active needn't take
        // the screen to the Space its window is in. And focused as the rest
        // of the run judges it: a fullscreen window is briefly not, as it
        // moves back into its Space, and the run would take that for
        // something else having taken over the screen.
        let strategy = session.focusStrategy
        let windowPid = session.windowPid
        let isBack = { (state: ControlledWindowState?) in
            state?.active == true && state?.onActiveSpace != false && FocusDetector.isFocused(pid: windowPid, strategy: strategy)
        }
        let back = Date().addingTimeInterval(Self.switchBackSeconds)
        while !isBack(game.state()), Date() < back {
            ProcessControl.handleEvents(for: 0.2)
        }
        guard isBack(game.state()) else {
            logger.error("❌ Opening the game's app, as its Dock icon does, didn't bring the game back within \(Int(Self.switchBackSeconds))s")
            session.diagnosticCapture(prefix: "switch-back")
            session.optionalScreenshot(prefix: "switch-back")
            return "Clicking the game's app in the Dock didn't bring the game back after switching away"
        }
        logger.notice("   ✓ The game is back in front")
        return nil
    }

    /// Why the game's picture, in a capture of its menu, is framed wrongly
    /// — light in the bars beside it, either a bar left undrawn or the
    /// picture stretched over it — or nil. A failing capture is taken again
    /// until one passes or `pictureFrameRecheckSeconds` is up; the last one
    /// is kept, and its path logged. `windowSize` is the window's, in points.
    /// `lookedAgain` says whether the first capture failed, so what was found
    /// in it may have moved since.
    private func pictureFrameFailure(capturePath: String, windowSize: CGSize, lookedAgain: inout Bool) -> String? {
        guard var image = PictureFrameCheck.image(atPath: capturePath) else {
            logger.warning("⚠️  Couldn't read the menu's capture, so the picture's framing wasn't checked")
            return nil
        }
        var ignoring: [CGRect] = []
        if windowSize.width > 0, windowSize.height > 0 {
            // The title bar, should something have brought it up.
            ignoring.append(CGRect(x: 0, y: 0, width: 1, height: min(1, Wrapp.titleBarHeight / windowSize.height)))
            if session.wrapp.showsSteamOverlay {
                let notice = Wrapp.steamOverlayNoticeSize
                let width = min(1, notice.width / windowSize.width), height = min(1, notice.height / windowSize.height)
                ignoring.append(CGRect(x: 1 - width, y: 1 - height, width: width, height: height))
            }
        }
        let check = { (image: CGImage) in
            PictureFrameCheck.findings(in: image, pictureAspect: Wrapp.pictureAspect, ignoring: ignoring)
        }
        var findings = check(image)
        let deadline = Date().addingTimeInterval(Self.pictureFrameRecheckSeconds)
        if !findings.isEmpty {
            lookedAgain = true
            logger.notice("  ⏳ Something light where the picture's bars are — looking again in case it goes away")
        }
        while !findings.isEmpty, Date() < deadline {
            Thread.sleep(forTimeInterval: 1)
            guard session.game.capture(to: capturePath) != nil,
                  let again = PictureFrameCheck.image(atPath: capturePath) else { continue }
            image = again
            findings = check(image)
        }
        guard !findings.isEmpty else {
            logger.notice("  🖼️  The picture is framed rightly in \(image.width)x\(image.height): nothing light where the bars are")
            return nil
        }
        let described = findings.map { finding in
            if let colour = finding.flatColour {
                return "the \(finding.bar) bar is \(colour), not black"
            }
            let percent = Int((finding.lightFraction * 100).rounded())
            return "the picture reaches into the \(finding.bar) bar (\(percent)% of it isn't dark), so it's stretched or not 4:3"
        }.joined(separator: "; ")
        logger.error("❌ The game's picture is framed wrongly in \(image.width)x\(image.height): \(described)")
        let kept = "/tmp/picture-frame-\(Int(Date().timeIntervalSince1970)).png"
        if (try? FileManager.default.copyItem(atPath: capturePath, toPath: kept)) != nil {
            logger.notice("📸 Game window: \(kept)")
            session.journal.captured(kept)
        }
        return "The game's picture is framed wrongly: \(described)"
    }
}
