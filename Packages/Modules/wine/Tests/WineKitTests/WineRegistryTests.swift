import Testing
@testable import WineKit

@Suite("Wine's registry")
struct WineRegistryTests {
    @Test("Values are written as a .reg file writes them")
    func regData() {
        #expect(WineRegistry.regData(.string("cdrom")) == #""cdrom""#)
        #expect(WineRegistry.regData(.string(#"C:\Games\"Nancy""#)) == #""C:\\Games\\\"Nancy\"""#)
        #expect(WineRegistry.regData(.dword(1)) == "dword:00000001")
        #expect(WineRegistry.regData(.dword(0xDEADBEEF)) == "dword:deadbeef")
    }

    @Test("A value is read from a saved user.reg by its key and name, ignoring case")
    func savedString() {
        let text = #"""
        WINE REGISTRY Version 2
        ;; All keys relative to \\User\\S-1-5-21-0-0-0-1000

        [Software\\Wine\\AppDefaults\\Game.exe\\Mac Driver] 1795267075
        #time=1dc5b5a0c0c0c0c
        "HostWindows"="y"

        [Software\\Wine\\Mac Driver] 1795267075
        "RetinaMode"="n"
        """#
        let path = #"Software\Wine\AppDefaults\game.exe\Mac Driver"#
        #expect(WineRegistry.savedString("HostWindows", in: path, of: text) == "y")
        #expect(WineRegistry.savedString("hostwindows", in: path, of: text) == "y")
        #expect(WineRegistry.savedString("RetinaMode", in: path, of: text) == nil)
        #expect(WineRegistry.savedString("HostWindows", in: #"Software\Wine\AppDefaults\Other.exe\Mac Driver"#, of: text) == nil)
    }
}
