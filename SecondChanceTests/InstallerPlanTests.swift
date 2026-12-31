import Testing
import Foundation
@testable import SecondChance
import GameCatalog

/// What runs for each attempt at an installer, and whether the person sees
/// its wizard: decided by `InstallerPlan` before anything starts.
@Suite("Installer plan")
struct InstallerPlanTests {
    private static let script = "C:\\automation.au3"

    private static func plan(_ type: InstallerType, attempt: Int = 0, answerFile: Bool = true,
                             script: String? = nil) -> InstallerPlan {
        InstallerPlan(installerPath: "C:\\nancy-drew-installer\\SETUP.EXE", type: type, attempt: attempt,
                      hasAnswerFile: answerFile, automationScript: script)
    }

    @Test("AutoIt drives only a first InstallShield attempt, with an answer file, when the step names a script")
    func autoItDecision() {
        #expect(Self.plan(.installShield, script: Self.script).usesAutoIt)
        #expect(!Self.plan(.installShield).usesAutoIt)
        #expect(!Self.plan(.installShield, attempt: 1, script: Self.script).usesAutoIt)
        #expect(!Self.plan(.installShield, answerFile: false, script: Self.script).usesAutoIt)
        #expect(!Self.plan(.innoSetup, script: Self.script).usesAutoIt)
    }

    @Test("An AutoIt run is AutoIt's program and the script, given the installer's command as it would be without one")
    func autoItCommand() {
        let plan = Self.plan(.installShield, script: Self.script)
        #expect(plan.program == "C:\\autoit\\AutoIt3.exe")
        #expect(plan.installerArguments == Self.plan(.installShield).installerArguments)
        #expect(plan.arguments == [Self.script, plan.installerPath] + Self.plan(.installShield).installerArguments)
        #expect(!plan.usesStart)
        #expect(!plan.runsInteractively)
        #expect(plan.automatedDescription != nil)
    }

    @Test("The person sees the wizard on a retry, or with no way to install by itself")
    func interactive() {
        #expect(!Self.plan(.msi).runsInteractively)
        #expect(Self.plan(.msi, attempt: 1).runsInteractively)
        #expect(!Self.plan(.innoSetup).runsInteractively)
        #expect(Self.plan(.innoSetup, attempt: 1).runsInteractively)
        #expect(!Self.plan(.installShield).runsInteractively)
        #expect(Self.plan(.installShield, answerFile: false).runsInteractively)
        #expect(Self.plan(.unknown).runsInteractively)
    }

    @Test("An MSI runs through msiexec, without wine start; anything else through it")
    func program() {
        let msi = Self.plan(.msi)
        #expect(msi.program == "msiexec")
        #expect(!msi.usesStart)
        #expect(msi.automatedDescription == nil)
        let inno = Self.plan(.innoSetup)
        #expect(inno.program == inno.installerPath)
        #expect(inno.usesStart)
        #expect(inno.description.hasPrefix("wine start /wait "))
    }

    @Test("A silent InstallShield install reads the answer file from the installers folder")
    func answerFileArgument() {
        #expect(Self.plan(.installShield).installerArguments == ["/s", "/sms", "/f1C:\\nancy-drew-installer\\setup.iss"])
        #expect(Self.plan(.installShield, answerFile: false).installerArguments == ["/r"])
    }

    @Test("AutoIt gets a disc installer's C: path, and a Mac path only for one outside the prefix")
    func autoItInstallerWindowsPath() {
        let driveC = URL(fileURLWithPath: "/tmp/w.app/Contents/SharedSupport/prefix/drive_c")
        #expect(InstallerPlan.windowsPath(
            ofInstaller: driveC.appendingPathComponent("nancy-drew-installer/disk-1/Setup.exe").path, driveC: driveC)
                == "C:\\nancy-drew-installer\\disk-1\\Setup.exe")
        #expect(InstallerPlan.windowsPath(ofInstaller: "/tmp/elsewhere/Setup.exe", driveC: driveC)
                == "/tmp/elsewhere/Setup.exe")
        // A sibling whose name starts like drive_c's isn't inside it
        #expect(InstallerPlan.windowsPath(ofInstaller: driveC.path + "_old/Setup.exe", driveC: driveC)
                == driveC.path + "_old/Setup.exe")
    }

    @Test("msiexec is given the package's Windows path, never its Mac path, which msi would join to the working directory and overrun")
    func msiPackageWindowsPath() {
        let driveC = URL(fileURLWithPath: "/tmp/w.app/Contents/SharedSupport/prefix/drive_c")
        let inPrefix = InstallerPlan(installerPath: driveC.appendingPathComponent("nancy-drew-installer/disk-combined/Setup.msi").path,
                                     type: .msi, attempt: 0, hasAnswerFile: false, driveC: driveC)
        #expect(inPrefix.arguments.last == "C:\\nancy-drew-installer\\disk-combined\\Setup.msi")
        let lent = InstallerPlan(installerPath: "/tmp/elsewhere/Setup.msi", type: .msi, attempt: 1, hasAnswerFile: false,
                                 driveC: driveC)
        #expect(lent.arguments.last == "Y:\\Setup.msi")
        #expect(!lent.arguments.contains { $0.hasPrefix("/tmp") })
    }
}

@Suite("Answer files and the disc's installer")
struct AnswerFileMatchTests {
    private static let english = "9E38979C-FA65-476D-80C7-72F4EADE726C"
    private static let russian = "DE5DF484-7BFC-48AF-AD7B-9EBF4184027D"

    /// A build's installers folder with a disc whose `setup.ini` has `lines`.
    private func installers(_ lines: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("answers-\(UUID().uuidString)")
        let disc = folder.appendingPathComponent("disk-1")
        try FileManager.default.createDirectory(at: disc, withIntermediateDirectories: true)
        try Data("[Startup]\r\n\(lines)\r\n[Languages]\r\n".utf8).write(to: disc.appendingPathComponent("Setup.ini"))
        return folder
    }

    @Test("An answer file fits only the installer whose product it names, and is tried when the disc doesn't say")
    func fits() throws {
        let answers = TestPaths.repoRoot.appendingPathComponent("Bundles/nancy-drew/blackmoor-manor/assets/disc.iss")
        let same = try installers("AppName=Game\r\nProductGUID=\(Self.english.lowercased())")
        let other = try installers("AppName=Game\r\nProductGUID=\(Self.russian)")
        let old = try installers("AppName=Game")
        defer { for folder in [same, other, old] { try? FileManager.default.removeItem(at: folder) } }
        #expect(InstallerExecutor.mismatch(answerFile: answers, installers: same) == nil)
        #expect(InstallerExecutor.mismatch(answerFile: answers, installers: old) == nil)
        let mismatch = try #require(InstallerExecutor.mismatch(answerFile: answers, installers: other))
        #expect(mismatch.answers == Self.english)
        #expect(mismatch.disc == Self.russian)
        // Its own answer file fits it.
        let russian = TestPaths.repoRoot.appendingPathComponent("Bundles/nancy-drew/blackmoor-manor/assets/disc-russian.iss")
        #expect(InstallerExecutor.mismatch(answerFile: russian, installers: other) == nil)
    }
}
