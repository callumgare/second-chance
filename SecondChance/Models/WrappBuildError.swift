//
//  WrappBuildError.swift
//  SecondChance
//
//  Errors thrown while building a wrapp.
//
//  Two texts for each: `playerMessage` is what the error screen shows, in
//  plain words with nothing technical in it, and `errorDescription` is what
//  the log, `sc` and a headless run print, which may say more. Any error at
//  all becomes one of these through `WrappBuildError(_:)`, so nothing reaches
//  the error screen without a plain message.

import Foundation
import GameCatalog
import SecondChanceKit
import WineExecutor
import WrappBuilder

enum WrappBuildError: LocalizedError, Equatable, ReportTaggedError {
    case unsupportedEngine
    /// The game's bundle can't be planned, or its plan has a step this
    /// builder can't run; the detail is for the log.
    case buildRecipeProblem(String)
    /// A step of the build was tried and failed (`StepFailure.failed`): an
    /// installer that failed, an automation that didn't finish. The detail
    /// is for the log.
    case stepFailed(String)
    /// The signed-in Steam account doesn't own the game.
    case steamGameNotOwned(title: String)
    /// The signed-in Steam account owns none of the games on Steam, though
    /// it owns `apps` others.
    case steamNoGamesOwned(apps: Int)
    /// Steam needs someone to sign in, and nobody can: a headless build
    /// with no saved session.
    case steamSignInRequired
    /// Nobody signed in to the window Steam showed, in time.
    case steamSignInTimedOut
    /// Steam neither signed in nor asked for credentials: it went quiet
    /// again after being started again (and, from the app, after signing in
    /// afresh), or kept at it for too long without getting anywhere.
    case steamStoppedResponding
    /// Steam exited before it signed in, twice: once is started again.
    case steamExited
    /// Steam exited while it was installing the game.
    case steamExitedWhileInstalling
    /// Steam's download of the game got nowhere for too long.
    case steamDownloadStalled
    /// Steam's own install of the game failed, for `reason` (in Steam's words).
    case steamInstallFailed(reason: String)
    /// Another wrapp, or another build, is running Steam. The error screen
    /// offers to quit it, as a fallback.
    case steamInUse(SteamLockHolder)
    /// Big Fish's Game Manager couldn't be downloaded or installed.
    case bigFishGameManagerInstallFailed
    /// The Game Manager needs someone to sign in, and nobody can: a headless
    /// build without the test harness's sign-in.
    case bigFishSignInRequired
    /// Nobody signed in to the Game Manager's window in time.
    case bigFishSignInTimedOut
    /// The Game Manager quit partway through the build.
    case bigFishGameManagerQuit
    /// The signed-in Big Fish account owns none of the games.
    case bigFishNoGamesOwned
    /// The only ones of the games it owns are the Mac versions Big Fish
    /// used to sell, which its Game Manager for Windows can't install.
    case bigFishOnlyMacVersions
    /// The signed-in Big Fish account doesn't own the game.
    case bigFishGameNotOwned(title: String)
    /// The Game Manager couldn't download the game.
    case bigFishDownloadFailed
    /// The Game Manager couldn't install the game it downloaded.
    case bigFishInstallFailed
    /// The Game Manager installed the game, but couldn't activate it (Big
    /// Fish's DRM unlocking it for this computer).
    case bigFishActivationFailed
    case installerNotFound
    /// The folder chosen holds a program that's already installed, rather
    /// than what installs it (`GameDetector.installedCopy`): the program's
    /// title, nil if its bundle has no game in the catalogue.
    case installedGameNotInstaller(title: String?)
    /// Nothing recognises the disc or download, so there's nothing to
    /// build it by, and nobody was there to choose another: a headless
    /// build (the app asks, `WrappBuildInput.askAboutUnrecognisedGame`).
    case programNotRecognised(source: WrappSource)
    /// A game's app was chosen to be updated, and it can only be built
    /// afresh from its `source`, for `reason` (for the log).
    case updateNeedsSource(reason: String, source: WrappSource = .disk)
    /// The game's app chosen to update has nothing to update, and a
    /// headless run can't ask whether to install it again.
    case alreadyUpToDate(title: String)
    /// The person chose to install an up-to-date app's game again, from a
    /// source the update can't take them to yet.
    case reinstallNeedsSource(source: WrappSource)
    /// None of the places a free game's bundle names had its file, or
    /// none answered (each is in the log and reported).
    case downloadUnavailable(title: String)
    /// What the game runs in (Wine, ScummVM), or the Mac ROM a Debug build
    /// fetches, couldn't be fetched from any of the places its module names
    /// (each is in the log; why, in fixed words, in the report).
    case engineUnavailable(EngineDownloadFailure)
    /// macOS refused to let a file of what the game runs in be opened just
    /// after it was unpacked: a security program, as a rule, that takes the
    /// file for malware.
    case engineFileBlocked(EngineFileRefusal)
    /// A classic Mac program needs an old Mac's ROM, and there's none kept.
    case macROMNeeded
    case gameExecutableNotFound
    case userCancelled
    case userCancelledBeforeStart
    case diskNotFound
    case autoItNotAvailable
    case autoItScriptNotFound
    /// A headless run left out a setting it needs (an environment variable).
    case missingRequiredParameter(String)
    case invalidPath(String)
    /// Something that shouldn't happen, or an error of a kind with no plain
    /// explanation: `detail` is for the log only.
    case internalError(String)
    /// The installer exited cleanly but its own record of finishing is
    /// missing (`InstallCompletion`), so the install was cut short.
    case installIncomplete(reason: String)
    /// An unattended install stopped showing any sign of progress, in a
    /// build that can't hand the person the installer's wizard instead
    /// (`InstallStallWatch`).
    case installStalled
    /// The finished wrapp couldn't be moved to where it was meant to go.
    case saveFailed(destination: String, reason: String)
    /// The disc is a different game from the one asked for (game slugs).
    case wrongGame(expected: String, detected: String)
    /// A Her Interactive Mac download Second Chance can't take the game
    /// from: not a Cider installer, one that isn't laid out as expected, or
    /// a disc with no Windows installer beside its Cider one.
    case unsupportedMacDownload(reason: String)
    /// This Mac can't run Wine because Rosetta isn't installed, in a build
    /// with nobody to offer it to (`WrappBuildInput.ensureRosetta`).
    case rosettaMissing
    /// The person agreed to install Rosetta, but it didn't install.
    case rosettaInstallFailed
    /// A disc image that wouldn't mount, and why (`ISOMounter.diagnoseImage`).
    case discImage(DiscImageError)
    /// The disc stopped being readable partway: scratched, or its drive
    /// disconnected.
    case discUnreadable(DiscReadError)
    /// Second Chance's own files have gone from where it was opened: it was
    /// moved or deleted while open (`AppFiles`). Opening it again fixes it.
    case secondChanceMoved
    /// The Mac ran out of space, or would have: `needed` and `available`
    /// in bytes when the build checked beforehand (`FreeSpace`).
    case notEnoughSpace(needed: Int64?, available: Int64?)
    /// Part of Second Chance itself, the game app template, is missing or
    /// damaged: `detail` says what, for the log.
    case templateDamaged(String)
    /// Files in the template have lost the code signatures they keep in
    /// extended attributes (`verifyTemplateSignatures`).
    case templateSignaturesLost(String)
    /// Copying files into the game's app failed; `detail` holds the command
    /// and its output, for the log.
    case copyFailed(String)
    /// Signing the finished app failed, with codesign's output.
    case signingFailed(String)
    /// A cached build (a developer aid) is of a different game.
    case cachedGameMismatch

    /// `error` as a build error: itself if it is one, or what it means.
    init(_ error: Error) {
        switch error {
        case let buildError as WrappBuildError:
            self = buildError
        case is CancellationError:
            self = .userCancelled
        case let discImage as DiscImageError:
            self = .discImage(discImage)
        case let disc as DiscReadError:
            self = .discUnreadable(disc)
        case let step as StepFailure:
            self.init(stepFailure: step)
        default:
            self = ErrorChain.isOutOfSpace(error)
                ? .notEnoughSpace(needed: nil, available: nil)
                : .internalError(ErrorChain.describe(error))
        }
    }

    /// A step's failure as a build error: one the Wrappfile or a module
    /// says can't be done is a problem with the recipe; one tried that
    /// failed is a failed step, which trying again may get past.
    init(stepFailure: StepFailure) {
        switch stepFailure {
        case .recipe(let message): self = .buildRecipeProblem(message)
        case .failed(let message): self = .stepFailed(message)
        }
    }

    /// Whether the disc or download chosen is itself what's wrong, so
    /// trying again with it would fail the same way (and send the same
    /// report again): the error screen's Try Again asks for another.
    var isAboutChosenInstaller: Bool {
        switch self {
        case .installerNotFound, .installedGameNotInstaller, .programNotRecognised, .wrongGame,
             .unsupportedMacDownload, .diskNotFound:
            true
        default:
            false
        }
    }

    private static var tryAgain: String {
        String(localized: "Something went wrong while installing the game. Try again, and if it happens again, the failure report helps get it fixed.")
    }
    private static var damaged: String {
        String(localized: "Part of Second Chance is damaged. Download Second Chance again and try once more.")
    }

    /// What the error screen says: plain words, nothing technical.
    var playerMessage: String {
        switch self {
        case .internalError, .missingRequiredParameter, .copyFailed, .signingFailed, .cachedGameMismatch:
            return Self.tryAgain
        case .invalidPath:
            return String(localized: "Second Chance can't install the game from that. Choose the game's disc, or the file you downloaded from Her Interactive.")
        case .installIncomplete:
            return String(localized: "The game didn't install completely. Try again.")
        case .buildRecipeProblem:
            return Self.recipeProblem
        case .stepFailed:
            return String(localized: "Part of setting up the game didn't work. Try again, and if it happens again, the failure report helps get it fixed.")
        case .steamInstallFailed:
            return String(localized: "Steam couldn't install the game. Try again.")
        case .bigFishSignInRequired:
            return Self.tryAgain
        case .unsupportedMacDownload:
            return String(localized: """
                Second Chance can't use this Mac download. It may not have finished downloading: download it again, \
                or download the Windows version from Her Interactive instead.
                """)
        case .saveFailed(let destination, _):
            let folder = URL(fileURLWithPath: destination).deletingLastPathComponent().lastPathComponent
            return String(localized: "Couldn't save the game's app in \(folder). Try again, and choose another folder, such as Applications.")
        case .wrongGame(let expected, let detected):
            let provider = GameInfoProvider.shared
            let disc = provider.gameInfo(for: detected).title, wanted = provider.gameInfo(for: expected).title
            return String(localized: "This disc is \(disc), not \(wanted).")
        case .templateDamaged, .templateSignaturesLost:
            return Self.damaged
        case .discUnreadable:
            return String(localized: "Your Mac stopped being able to read the disc. Clean it, check the drive's cable, then try again.")
        default:
            return errorDescription ?? Self.tryAgain
        }
    }

    private static var recipeProblem: String {
        String(localized: "Second Chance's instructions for building this game have a problem. Updating Second Chance may fix it.")
    }

    var errorDescription: String? {
        switch self {
        case .unsupportedEngine:
            return String(localized: "Second Chance doesn't know how to run this game yet.")
        case .buildRecipeProblem(let detail):
            // The detail, for the log and sc: what in the instructions is wrong.
            return "\(Self.recipeProblem) (\(detail))"
        case .steamGameNotOwned(let title):
            return String(localized: "Your Steam account doesn't own \(title)")
        case .steamNoGamesOwned:
            return String(localized: """
                The Steam account you signed in to doesn't own any of the Nancy Drew games on Steam. \
                If your games are on another account, choose Sign Out of Steam from the Second Chance menu, then try again.
                """)
        case .steamSignInRequired:
            // Only a headless build (sc) says this, so it needn't be plain.
            return "Steam needs you to sign in, which a headless build can't do. Build once from the app to sign in."
        case .steamSignInTimedOut:
            return String(localized: "Steam waited for you to sign in, but nobody did. Try again when you're ready, and sign in when Steam's window appears.")
        case .steamStoppedResponding:
            return String(localized: """
                Steam kept getting stuck while it was signing in. Check that this Mac is connected to the internet.

                Trying again signs you out of Steam to start afresh: you'll need to sign in once more, \
                and your other Nancy Drew games from Steam will ask you to sign in again once too.
                """)
        case .steamExited:
            return String(localized: "Steam closed unexpectedly while it was starting up. Try again.")
        case .steamExitedWhileInstalling:
            return String(localized: "Steam closed unexpectedly while it was downloading the game. Try again.")
        case .steamDownloadStalled:
            return String(localized: "Steam stopped downloading the game. Check that this Mac is connected to the internet, then try again.")
        case .steamInstallFailed(let reason):
            return "Steam couldn't install the game: \(reason)"
        case .steamInUse(let holder):
            if holder.isBuild {
                return String(localized: "Second Chance is already adding a game from Steam, and only one game can use Steam at a time. Wait for it to finish and try again.")
            }
            guard let name = holder.name.map(SteamLockHolder.quoted) else {
                return String(localized: "Another game is using Steam, and only one game can use it at a time. Quit it and try again.")
            }
            return String(localized: "\(name) is using Steam, and only one game can use it at a time. Save your game in \(name) and quit it, then click Try Again.")
        case .bigFishGameManagerInstallFailed:
            return String(localized: """
                Big Fish's Game Manager, which downloads the game, couldn't be set up. \
                Check that this Mac is connected to the internet, then try again.
                """)
        case .bigFishSignInRequired:
            // Only a headless build (sc) says this, so it needn't be plain.
            return "Big Fish's Game Manager needs you to sign in, which a headless build can't do. "
                + "Build from the app, or set BIG_FISH_TEST_SIGN_IN=1 with BIG_FISH_EMAIL and BIG_FISH_PASSWORD."
        case .bigFishSignInTimedOut:
            return String(localized: """
                Big Fish's Game Manager waited for you to sign in, but nobody did. \
                Try again when you're ready, and sign in when its window appears.
                """)
        case .bigFishGameManagerQuit:
            return String(localized: "Big Fish's Game Manager closed unexpectedly. Try again.")
        case .bigFishNoGamesOwned:
            return String(localized: "Your Big Fish Games account doesn't have any of the Nancy Drew games that Second Chance can install.")
        case .bigFishOnlyMacVersions:
            return String(localized: """
                The Nancy Drew games on your Big Fish Games account are the Mac versions, and Second Chance can only install the Windows versions.
                """)
        case .bigFishGameNotOwned(let title):
            return String(localized: "Your Big Fish Games account doesn't have \(title).")
        case .bigFishDownloadFailed:
            return String(localized: """
                Big Fish's Game Manager couldn't download the game. \
                Check that this Mac is connected to the internet, then try again.
                """)
        case .bigFishInstallFailed:
            return String(localized: "Big Fish's Game Manager couldn't install the game. Try again.")
        case .bigFishActivationFailed:
            return String(localized: """
                Big Fish's Game Manager installed the game, but couldn't unlock it to play on this Mac. \
                Check that this Mac is connected to the internet, then try again.
                """)
        case .secondChanceMoved:
            return String(localized: "Second Chance was moved while it was open, so it can't find parts of itself. Quit it, open it again, then add the game.")
        case .installerNotFound:
            return String(localized: "Couldn't find the game's installer. Check that it's the first disc of a Nancy Drew game, or the file you downloaded from Her Interactive.")
        case .installedGameNotInstaller(let title?):
            return String(localized: """
                This is \(title) already installed, not what installs it. Second Chance needs to install it itself: \
                choose its disc, or the installer you downloaded, instead.
                """)
        case .installedGameNotInstaller(nil):
            return String(localized: """
                This is a program that's already installed, not what installs it. Second Chance needs to install it itself: \
                choose its disc, or the installer you downloaded, instead.
                """)
        case .programNotRecognised(.disk):
            return String(localized: """
                Second Chance doesn't recognise this disc. It may be the wrong disc, \
                or one Second Chance can't install yet.
                """)
        case .programNotRecognised:
            return String(localized: """
                Second Chance doesn't recognise this download. It may be the wrong file, \
                or one Second Chance can't install yet.
                """)
        case .updateNeedsSource(_, .disk):
            return String(localized: """
                This game's app can't be brought up to date without the game's disc. \
                Choose the game's first disc instead, and Second Chance will make the app again.
                """)
        case .updateNeedsSource(_, .herDownload):
            return String(localized: """
                This game's app can't be brought up to date by itself. Choose the file you downloaded \
                from Her Interactive instead, and Second Chance will make the app again.
                """)
        case .updateNeedsSource(_, .download):
            return String(localized: """
                This game's app can't be brought up to date by itself. Download the game again, \
                and Second Chance will make the app again.
                """)
        case .updateNeedsSource(_, .steam):
            return String(localized: """
                This game's app can't be brought up to date by itself. Add the game from Steam again, \
                and Second Chance will make the app again.
                """)
        case .updateNeedsSource(_, .bigFish):
            return String(localized: """
                This game's app can't be brought up to date by itself. Add the game from Big Fish Games again, \
                and Second Chance will make the app again.
                """)
        case .alreadyUpToDate(let title):
            return String(localized: "The app for \(title) is already up to date.")
        case .reinstallNeedsSource(.disk):
            return String(localized: "To install the game again, choose its first disc.")
        case .reinstallNeedsSource(.herDownload):
            return String(localized: "To install the game again, choose the file you downloaded from Her Interactive.")
        case .reinstallNeedsSource(.download):
            return String(localized: "To install the game again, download it again.")
        case .reinstallNeedsSource(.steam):
            return String(localized: "To install the game again, add it from Steam again.")
        case .reinstallNeedsSource(.bigFish):
            return String(localized: "To install the game again, add it from Big Fish Games again.")
        case .downloadUnavailable(let title):
            return String(localized: """
                \(title) can't be downloaded right now. The places that had it don't have it any more, \
                or aren't answering. Try again later.
                """)
        case .macROMNeeded:
            return String(localized: """
                To run Mac games, Second Chance needs the contents of the ROM chip from an old Mac \
                (a Quadra 650 or 800 works best). Try again, and choose its ROM file when Second Chance asks.
                """)
        case .engineUnavailable:
            return String(localized: """
                Second Chance couldn't download what the game needs to run. Check that you're connected \
                to the internet, then try again.
                """)
        case .engineFileBlocked:
            return String(localized: """
                Something on this Mac is stopping Second Chance from opening a file it needs to run the game. \
                This is usually an antivirus app that has mistaken the file for something harmful.

                If you have an antivirus app, set it to allow Second Chance, or pause it while the game installs. \
                Then try again.
                """)
        case .gameExecutableNotFound:
            return String(localized: "The installer finished, but the game wasn't installed. Try again, and if the installer asks you questions, choose the options it suggests.")
        case .userCancelled:
            return String(localized: "You cancelled installing the game.")
        case .userCancelledBeforeStart:
            return String(localized: "You cancelled before installing started.")
        case .diskNotFound:
            return String(localized: "Couldn't find the files copied from the game disc. Try again.")
        case .autoItNotAvailable, .autoItScriptNotFound:
            return String(localized: "Part of Second Chance is missing. Download Second Chance again and try once more.")
        case .missingRequiredParameter(let param):
            return "Missing required parameter: \(param)"
        case .invalidPath(let message):
            return "Second Chance can't install from that: \(message)"
        case .internalError(let detail):
            return detail
        case .stepFailed(let detail):
            return "A step of the build failed: \(detail)"
        case .saveFailed(let destination, let reason):
            return "Couldn't save the game's app to \(destination): \(reason)"
        case .wrongGame(let expected, let detected):
            return "This disc is \(detected), not \(expected)"
        case .installIncomplete(let reason):
            return "The game didn't install completely: \(reason)"
        case .installStalled:
            return String(localized: "The game's installer stopped responding, so installing was stopped. Try again.")
        case .unsupportedMacDownload(let reason):
            return "Second Chance can't use this Mac download: \(reason). Download the Windows version from Her Interactive instead."
        case .rosettaMissing:
            return String(localized: "This Mac doesn't have Rosetta, which the games need. Install it with: softwareupdate --install-rosetta --agree-to-license")
        case .rosettaInstallFailed:
            return String(localized: "Rosetta, which the games need, couldn't be installed. Check that your Mac is connected to the internet, then try again.")
        case .discUnreadable(let error):
            return error.errorDescription
        case .discImage(let error):
            return error.errorDescription
        case .notEnoughSpace(let needed, let available):
            guard let needed, let available else {
                return String(localized: "Your Mac ran out of space while installing the game. Free up some space, then try again.")
            }
            let neededText = FreeSpace.describe(needed), availableText = FreeSpace.describe(available)
            return String(localized: """
                There isn't enough free space on your Mac to install the game. It needs about \(neededText), \
                and \(availableText) is free. Free up some space, then try again.
                """)
        case .templateDamaged(let detail):
            return "Part of Second Chance (the game app template) is damaged: \(detail)"
        case .templateSignaturesLost:
            return "Second Chance's copy of the game template is damaged: some of its files have lost their code signatures, "
                + "so no game could be signed. This happens when Second Chance is copied with a tool that leaves out "
                + "extended attributes. Download Second Chance again, or copy it with Finder."
        case .copyFailed(let detail):
            return "Copying files into the game's app failed: \(detail)"
        case .signingFailed(let output):
            return "Code signing failed: \(output)"
        case .cachedGameMismatch:
            return "Cached wrapp belongs to a different game"
        }
    }

    var isIncompleteInstall: Bool {
        if case .installIncomplete = self { return true }
        return false
    }
}

extension WrappBuildError {
    /// What a failure report can carry about the error beyond its case.
    nonisolated var reportTags: [String: String] {
        switch self {
        case .engineUnavailable(let failure): failure.reportTags
        case .engineFileBlocked(let refusal): refusal.reportTags
        case .discUnreadable(let error): error.reportTags
        case .discImage(let error): error.reportTags
        case .steamNoGamesOwned(let apps): ["steam_apps": Self.roughCount(apps)]
        default: [:]
        }
    }
}

extension WrappBuildError {
    /// About how many, for a report: enough to tell an account with no
    /// licences to speak of, perhaps not all here yet, from one with a
    /// library that has none of the games.
    nonisolated static func roughCount(_ count: Int) -> String {
        switch count {
        case ..<1: "0"
        case ..<10: "1-9"
        case ..<100: "10-99"
        default: "100+"
        }
    }
}

/// An engine's download that failed at every URL its module names, as a
/// report can carry it: what was being fetched, and why each URL didn't
/// give it, in fixed words (`Download.FailureKind`), never a URL or a
/// message. Several `offline`s are the person's Mac; a `http-4xx` where
/// others got through is a URL of ours that has gone.
nonisolated struct EngineDownloadFailure: Equatable, Sendable {
    /// `engine`, or `mac-rom` for the ROM a Debug build fetches.
    let download: String
    /// The engine's module (`wine`, `scummvm`) and the version wanted.
    let module: String
    let version: String?
    /// Why each URL tried didn't give the file, in the order tried.
    let reasons: [Download.FailureKind]

    init(download: String = "engine", module: String, version: String?, failures: [Download.Failure]) {
        self.download = download
        self.module = module
        self.version = version
        reasons = failures.map(\.kind)
    }

    var reportTags: [String: String] {
        var tags = ["download": download, "engine_module": module,
                    "download_failures": reasons.isEmpty ? "none" : reasons.map(\.rawValue).joined(separator: " ")]
        if let version { tags["engine_version"] = version }
        return tags
    }
}

/// A file of an engine's that macOS refused to let be opened, as a report
/// can carry it: which file, by its path in the engine (ours, so the same
/// on every Mac), and which security programs were running, in fixed words
/// (`SecurityPrograms`).
nonisolated struct EngineFileRefusal: Equatable, Sendable {
    let module: String
    let version: String
    let file: EngineFileError
    /// Nil when the processes couldn't be listed.
    let securityPrograms: [String]?

    var reportTags: [String: String] {
        var tags = ["engine_module": module, "engine_version": version, "blocked_file": file.path,
                    "security_programs": securityPrograms.map { $0.isEmpty ? "none-known" : $0.joined(separator: " ") } ?? "unknown"]
        if let code = file.code { tags["errno"] = String(code) }
        return tags
    }
}
