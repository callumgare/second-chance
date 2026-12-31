import Testing
import Foundation
@testable import SecondChance
import WineExecutor
import WrappBuilder
import WrappFormat

/// Every error a build can end with reaches the error screen as plain words.
@Suite("Build errors")
struct WrappBuildErrorTests {
    private struct Unexpected: Error {}

    @Test("Any error becomes a build error that says what it means")
    func mapping() {
        #expect(WrappBuildError(WrappBuildError.installStalled) == .installStalled)
        #expect(WrappBuildError(CancellationError()) == .userCancelled)
        #expect(WrappBuildError(DiscImageError.rawCDImage) == .discImage(.rawCDImage))
        #expect(WrappBuildError(CocoaError(.fileWriteOutOfSpace)) == .notEnoughSpace(needed: nil, available: nil))
        #expect(WrappBuildError(POSIXError(.ENOSPC)) == .notEnoughSpace(needed: nil, available: nil))
        guard case .internalError = WrappBuildError(Unexpected()) else {
            Issue.record("An unexpected error should be an internal one")
            return
        }
    }

    @Test("A disc that stopped being readable says so, and a report says whether it had gone")
    func discUnreadable() {
        let lost = DiscReadError(path: "/Volumes/GAME/data2.cab", code: ENOENT, gone: true)
        let error = WrappBuildError(lost)
        #expect(error == .discUnreadable(lost))
        #expect(error.playerMessage.contains("stopped being able to read the disc"))
        #expect(!error.playerMessage.contains("data2.cab"))
        #expect(error.reportTags == ["disc_state": "gone", "errno": "2"])
        // The same disc, cleaned or plugged back in, may well work.
        #expect(!error.isAboutChosenInstaller)
        #expect(DiskWrappBuilder.posixCode(of: CocoaError(.fileReadUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(.EIO)])) == EIO)
    }

    @Test("A step that failed isn't called a problem with the instructions; one the instructions can't do is")
    func stepFailures() {
        let failed = WrappBuildError(StepFailure.failed("Wrappfile:12: the installer exited 1"))
        #expect(failed == .stepFailed("Wrappfile:12: the installer exited 1"))
        #expect(WrappBuildError(stepFailure: .recipe("Wrappfile:3: no stage")) == .buildRecipeProblem("Wrappfile:3: no stage"))
        #expect(failed.playerMessage != WrappBuildError.buildRecipeProblem("x").playerMessage)
        #expect(failed.errorDescription?.contains("the installer exited 1") == true)
        // The log says what in the instructions is wrong; the screen doesn't.
        let recipe = WrappBuildError.buildRecipeProblem("LAUNCH's files= mount of saves isn't in the app")
        #expect(recipe.errorDescription?.contains("files= mount of saves") == true)
        #expect(recipe.playerMessage.contains("files=") == false)
    }

    @Test("Out of space is found beneath the error it caused")
    func underlyingOutOfSpace() {
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                              userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)])
        #expect(WrappBuildError(wrapped) == .notEnoughSpace(needed: nil, available: nil))
    }

    @Test("What the screen shows carries none of the technical detail", arguments: [
        WrappBuildError.internalError("cp: /private/var/folders/x: Operation not permitted"),
        .copyFailed("/bin/cp -a /a /b: No such file"),
        .signingFailed("errSecInternalComponent"),
        .installIncomplete(reason: "InstallShield wrote no setup.ilg uninstall log"),
        .steamInstallFailed(reason: "state 0x602"),
        .unsupportedMacDownload(reason: "tar exited 1"),
        .templateDamaged("WrappTemplate.app not found"),
        .saveFailed(destination: "/Volumes/Games/Nancy Drew - X.app", reason: "NSCocoaErrorDomain 513"),
        .stepFailed("Wrappfile:19: the Mac's automation failed: automation failed at line 7"),
    ])
    func plainMessages(error: WrappBuildError) {
        let message = error.playerMessage
        for jargon in ["cp", "/private", "tar", "exit", "setup.ilg", "0x", "errSec", "WrappTemplate", "NSCocoa", "Wine", "wrapp"] {
            #expect(!message.contains(jargon), "\(error) shows \"\(jargon)\": \(message)")
        }
    }

    @Test("A blocked file's message says what to do, and names neither the file nor a security program")
    func blockedFile() {
        let message = WrappBuildError.engineFileBlocked(EngineFileRefusal(
            module: "wine", version: "11.23", file: EngineFileError(path: "SharedSupport/wine/certutil.exe", code: EPERM),
            securityPrograms: ["surfshark"])).playerMessage
        #expect(message.contains("antivirus app"))
        for detail in ["certutil", "surfshark", "Wine", "wine", "11.23"] { #expect(!message.contains(detail)) }
    }

    @Test("A disc that's the wrong game is named by its title")
    func wrongGameTitles() {
        let message = WrappBuildError.wrongGame(expected: "stay-tuned", detected: "scarlet-hand").playerMessage
        #expect(message.contains("Stay Tuned for Danger"))
        #expect(message.contains("Secret of the Scarlet Hand"))
    }

    @Test("Free space is described as Finder would")
    func describesSpace() {
        let message = WrappBuildError.notEnoughSpace(needed: 5_000_000_000, available: 1_000_000_000).playerMessage
        #expect(message.contains("5 GB"))
        #expect(message.contains("1 GB"))
    }

    @Test("Only a disc or download that is itself the problem has Try Again ask for another")
    func aboutChosenInstaller() {
        #expect(WrappBuildError.installedGameNotInstaller(title: nil).isAboutChosenInstaller)
        #expect(WrappBuildError.programNotRecognised(source: .disk).isAboutChosenInstaller)
        #expect(WrappBuildError.wrongGame(expected: "blue-moon", detected: "old-clock").isAboutChosenInstaller)
        #expect(WrappBuildError.installerNotFound.isAboutChosenInstaller)
        // Trying again with the same disc can get past these.
        #expect(!WrappBuildError.installStalled.isAboutChosenInstaller)
        #expect(!WrappBuildError.stepFailed("the installer exited 1").isAboutChosenInstaller)
        #expect(!WrappBuildError.discImage(.rawCDImage).isAboutChosenInstaller)
    }
}
