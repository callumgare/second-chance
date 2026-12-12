import Foundation
import Testing
@testable import ProcessKit
@testable import SecondChanceKit

@Suite("Steam's web helper deadlocked inside Wine (SECOND-CHANCE-9)")
struct SteamWebHelperDeadlockTests {
    @Test("The main web helper is the one whose arguments have no --type=")
    func mainHelper() {
        let helper = #"C:\Program Files (x86)\Steam\bin\cef\cef.win64\steamwebhelper.exe"#
        let programs = [
            ProcessList.Entry(pid: 10, command: #"C:\Program Files (x86)\Steam\steam.exe"#),
            ProcessList.Entry(pid: 11, command: helper),
            ProcessList.Entry(pid: 12, command: helper),
            ProcessList.Entry(pid: 13, command: helper),
            ProcessList.Entry(pid: 14, command: helper),
        ]
        let arguments: [pid_t: [String]] = [
            10: [#"C:\Program Files (x86)\Steam\steam.exe"#, "-silent"],
            11: [helper, "--type=gpu-process", "--lang=en-US"],
            // Wine may hand the whole command line over as one argument.
            12: [helper + " --type=renderer --lang=en-US"],
            13: [helper, "-lang=en_US", "-cachedir=C:\\users"],
        ]
        #expect(SteamWebHelperDeadlock.mainHelper(in: programs) { arguments[$0] }?.pid == 13)
        // One whose arguments can't be read (gone) isn't taken for it.
        #expect(SteamWebHelperDeadlock.mainHelper(in: Array(programs.prefix(3)) + [programs[4]]) { arguments[$0] } == nil)
    }
}
