import Darwin
import ProcessKit
import Testing

struct SecurityProgramsTests {
    private func list(_ commands: String...) -> ProcessList {
        ProcessList(entries: commands.enumerated().map { ProcessList.Entry(pid: pid_t($0.offset + 10), command: $0.element) })
    }

    private static let surfshark = "/Library/SystemExtensions/0A1B/com.surfshark.vpnclient.macos.direct.Antivirus.systemextension"
        + "/Contents/MacOS/com.surfshark.vpnclient.macos.direct.Antivirus"

    @Test("Known security programs are named once each, by a fixed word")
    func known() {
        let running = SecurityPrograms.running(in: list(
            Self.surfshark, "/Applications/Surfshark.app/Contents/MacOS/Surfshark",
            "/Library/Application Support/Malwarebytes/MBAM/Engine.bundle/Contents/PlugIns/RTProtectionDaemon.app/Contents/MacOS/RTProtectionDaemon",
            "/Applications/Microsoft Defender.app/Contents/MacOS/wdavdaemon"))
        #expect(running == ["malwarebytes", "microsoft-defender", "surfshark"])
    }

    @Test("A program whose name only holds a security program's isn't taken for it")
    func wholeWords() {
        #expect(SecurityPrograms.running(in: list("/usr/libexec/reseteset", "/Users/norton/Applications/Game.app/Contents/MacOS/Game", "/sbin/launchd")).isEmpty)
    }

    @Test("Running system extensions are named, and other processes aren't")
    func systemExtensions() {
        #expect(SecurityPrograms.systemExtensions(in: list(Self.surfshark, "/Applications/Surfshark.app/Contents/MacOS/Surfshark"))
                == ["com.surfshark.vpnclient.macos.direct.Antivirus"])
    }
}
