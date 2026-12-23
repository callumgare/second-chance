import Foundation
import Testing
@testable import ProcessKit
@testable import SecondChanceKit
@testable import WindowsFormats
@testable import WineKit
@testable import WrappFormat
@testable import WrappLogging

@Suite("Game quit check")
struct GameQuitCheckTests {
    // From the launch of The White Wolf of Icicle Creek that quit when the
    // display had no 800x600 mode.
    private let refusedMode = #"013c:err:system:NtUserChangeDisplaySettings Changing L"\\\\.\\DISPLAY1" display settings returned -2."#
    private let armed = "second-chance-helper[QuitWatch] notice: armed in Game.exe"
    private let firstFrame = "second-chance-helper[QuitWatch] notice: first frame on screen"
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func started(_ graphicsAPI: GameGraphicsAPI = .direct3D, throughSteam: Bool = false) -> GameQuitCheck {
        let check = GameQuitCheck(graphicsAPI: graphicsAPI, throughSteam: throughSteam)
        check.observe(line: armed, at: start)
        check.windowDidAppear(at: start)
        return check
    }

    @Test("A Direct3D game that drew and quit with no Wine error near the end was quit")
    func quitAfterDrawing() {
        let check = started()
        check.observe(line: firstFrame, at: start + 1)
        #expect(check.failure(exitedAt: start + 60) == nil)
    }

    @Test("A Direct3D game that quit before drawing failed, and Wine's refusal says why")
    func quitBeforeDrawing() throws {
        let check = started()
        check.observe(line: refusedMode, at: start + 1.2)
        let failure = try #require(check.failure(exitedAt: start + 2))
        #expect(failure.summary == "it quit before it drew anything")
        #expect(failure.explanation.contains("screen setting this Mac doesn't have"))
        #expect(failure.wineErrors == [refusedMode])
    }

    @Test("A cnc-ddraw game's frames say nothing, so it isn't judged by them")
    func ignoresCncDdrawFrames() {
        #expect(started(.directDraw).failure(exitedAt: start + 60) == nil)
        #expect(started(.unknown).failure(exitedAt: start + 60) == nil)
    }

    @Test("Without quit watch armed, a missing first frame proves nothing")
    func needsQuitWatchForFrames() {
        let check = GameQuitCheck(graphicsAPI: .direct3D, throughSteam: false)
        check.windowDidAppear()
        #expect(check.failure(exitedAt: start + 60) == nil)
    }

    @Test("A game that quit before its window appeared failed")
    func quitBeforeWindow() throws {
        let check = GameQuitCheck(graphicsAPI: .directDraw, throughSteam: false)
        let failure = try #require(check.failure(exitedAt: start + 5))
        #expect(failure.summary == "it quit before its window appeared")
        // A frame on screen means it had one, whether the wrapp saw it or not.
        check.observe(line: armed, at: start)
        check.observe(line: firstFrame, at: start + 1)
        #expect(check.failure(exitedAt: start + 60) == nil)
    }

    private let missingDLL = "0124:err:module:import_dll Library Ndui.dll (which is needed by L\"Game.exe\") not found"

    @Test("Quitting just after a Wine error is a failure; long after, it isn't")
    func quitAfterWineError() throws {
        let error = missingDLL
        let check = started(.directDraw)
        check.observe(line: error, at: start + 10)
        let failure = try #require(check.failure(exitedAt: start + 10.5))
        #expect(failure.summary == "it quit 0.5 s after Wine reported an error")
        #expect(failure.explanation == "The game couldn't load a file it needs.")
        #expect(check.failure(exitedAt: start + 10 + GameQuitCheck.errorWindow + 1) == nil)
    }

    // From The Deadly Device on Wine 11.22 (2026-11-16), which logs this from
    // its first frame on and was blamed for quitting from its own menu.
    private let drawError = #"0378:err:d3d:wined3d_check_gl_call >>>>>>> GL_INVALID_OPERATION (0x502) from glDrawArrays @ dlls\wined3d\context_gl.c / 4437."#

    @Test("An error the game logged all along doesn't explain its quit")
    func ignoresRecurringErrors() {
        let check = started()
        check.observe(line: firstFrame, at: start + 1)
        for second in stride(from: 1.0, through: 60, by: 0.5) {
            check.observe(line: drawError, at: start + second)
        }
        #expect(check.failure(exitedAt: start + 60.3) == nil)
    }

    @Test("A new error just before the exit counts, however many old ones follow it")
    func newErrorAmongRecurring() throws {
        let check = started()
        check.observe(line: firstFrame, at: start + 1)
        check.observe(line: drawError, at: start + 1)
        check.observe(line: missingDLL, at: start + 59.5)
        for frame in 0..<200 {
            check.observe(line: drawError, at: start + 59.5 + Double(frame) * 0.002)
        }
        let failure = try #require(check.failure(exitedAt: start + 60))
        #expect(failure.summary == "it quit 0.5 s after Wine reported an error")
    }

    // White Wolf through Steam, quit from its own menu after a minute
    // (1.1.0 wrapp on Wine 10, SECOND-CHANCE-J, 2026-11-28): putting its
    // mode back was refused 33 ms before it exited.
    @Test("A display mode refused as a settled game quits is it putting the mode back, not why it quit")
    func modeRestoredAtQuit() {
        let check = started()
        check.observe(line: firstFrame, at: start + 2)
        check.observe(line: "04c0:err:d3d:wined3d_swapchain_resize_buffers Something's still holding back buffer 0 (031EC508).", at: start + 40.2)
        check.observe(line: #"04c0:err:system:NtUserChangeDisplaySettings Changing L"\\\\.\\DISPLAY1" display settings returned -2."#, at: start + 72.858)
        #expect(check.failure(exitedAt: start + 72.891) == nil)
    }

    @Test("A display mode refused while the game starts still explains its quit, frames or not")
    func modeRefusedAtStart() throws {
        let direct3D = started()
        direct3D.observe(line: firstFrame, at: start + 1)
        direct3D.observe(line: refusedMode, at: start + 2)
        let failure = try #require(direct3D.failure(exitedAt: start + 2.8))
        #expect(failure.explanation.contains("screen setting this Mac doesn't have"))
        // A cnc-ddraw game reports no frames: its window is when it showed.
        let ddraw = started(.directDraw)
        ddraw.observe(line: refusedMode, at: start + GameQuitCheck.settledAfter - 1)
        #expect(ddraw.failure(exitedAt: start + GameQuitCheck.settledAfter - 0.5) != nil)
        let settled = started(.directDraw)
        settled.observe(line: refusedMode, at: start + GameQuitCheck.settledAfter + 1)
        #expect(settled.failure(exitedAt: start + GameQuitCheck.settledAfter + 1.5) == nil)
    }

    @Test("A crash at quit isn't explained by the mode put back with it")
    func crashWithModeRestore() throws {
        let check = started(.directDraw)
        check.observe(line: "wine: Unhandled page fault on read access to 00000000 at address 0045A1B2 (thread 0024), starting debugger...", at: start + 100)
        check.observe(line: refusedMode, at: start + 101)
        let failure = try #require(check.failure(exitedAt: start + 102))
        #expect(failure.explanation == "Something went wrong inside the game, and it had to close.")
    }

    @Test("An error that started less than recurringLead before the exit, and seldom, still counts")
    func errorStartingNearTheExit() {
        let check = started()
        check.observe(line: firstFrame, at: start + 1)
        for second in stride(from: 55.0, through: 60, by: 0.5) {
            check.observe(line: drawError, at: start + second)
        }
        #expect(check.failure(exitedAt: start + 60.3) != nil)
    }

    @Test("An error logged floodCount times before the exit's window doesn't explain it, however recently it began")
    func ignoresFloods() {
        // The Deadly Device on Wine 11.22: the flood from its first frame,
        // quit from its menu 9.3 s later.
        let check = started()
        check.observe(line: firstFrame, at: start + 40.4)
        for frame in 0..<3_400 {
            check.observe(line: drawError, at: start + 40.4 + Double(frame) * 0.0027)
        }
        #expect(check.failure(exitedAt: start + 49.7) == nil)
    }

    @Test("A flood that begins within the exit's window still counts")
    func floodJustBeforeTheExit() {
        let check = started()
        check.observe(line: firstFrame, at: start + 1)
        for frame in 0..<200 {
            check.observe(line: drawError, at: start + 59.5 + Double(frame) * 0.002)
        }
        #expect(check.failure(exitedAt: start + 60) != nil)
    }

    @Test("Two of the same error are one kind, whichever thread logged them and wherever")
    func errorKinds() {
        #expect(GameQuitCheck.kind(of: drawError) == GameQuitCheck.kind(of: drawError.replacingOccurrences(of: "0378:", with: "03a8:")))
        #expect(GameQuitCheck.kind(of: "037c:err:d3d:resource_unload Resource 02359C68 is being unloaded while mapped.")
            == GameQuitCheck.kind(of: "0388:err:d3d:resource_unload Resource 01201578 is being unloaded while mapped."))
        #expect(GameQuitCheck.kind(of: drawError) != GameQuitCheck.kind(of: refusedMode))
    }

    @Test("Routine Wine errors every launch logs don't count", arguments: [
        "0130:err:vulkan:init_vulkan Failed to load Wine graphics driver supporting Vulkan.",
        "0144:err:vulkan:vulkan_init_once Failed to load libvulkan.1.dylib",
        #"0128:err:environ:init_peb starting L"C:\\Nancy Drew\\Game.exe" in experimental wow64 mode"#,
        "00e8:err:hid:handle_DeviceMatchingCallback Ignoring HID device 0x7f9323770500 (vid 2222, pid 0092): not a joystick or gamepad",
        "0130:err:system:NtUserChangeDisplaySettings Changing (null) display settings returned -2.",
        // White Wolf quit from its own menu after its display was unplugged.
        #"01c8:err:system:find_monitor_from_path Failed to find monitor with path "DISPLAY\\DEL41DE\\0000&0000""#,
        #"01c8:err:d3d:wined3d_restore_display_modes Failed to read the current display mode for L"\\\\.\\DISPLAY2"."#,
        "01c8:err:d3d:wined3d_swapchain_cleanup Failed to restore display mode, hr 0x8876086a.",
    ])
    func ignoresRoutineErrors(_ line: String) {
        let check = started(.directDraw)
        check.observe(line: line, at: start + 1)
        #expect(check.failure(exitedAt: start + 2) == nil)
    }

    @Test("Steam's start-up errors count only outside Steam")
    func steamErrors() {
        let line = "013c:err:ole:com_get_class_object class {aa509086-5ca9-4c25-8f95-589d3c07b48a} not registered"
        let steam = started(.directDraw, throughSteam: true)
        steam.observe(line: line, at: start + 1)
        #expect(steam.failure(exitedAt: start + 2) == nil)
        let direct = started(.directDraw)
        direct.observe(line: line, at: start + 1)
        #expect(direct.failure(exitedAt: start + 2) != nil)
    }

    // From the free trial of White Wolf quit from its own menu (2026-11-13):
    // the Game Manager's window redrew 0.6 s before the game exited.
    @Test("The Game Manager's drawing errors count only outside Big Fish", arguments: [
        "0224:err:d3d:wined3d_check_gl_call >>>>>>> GL_INVALID_FRAMEBUFFER_OPERATION (0x506) from glBlitFramebuffer() @ "
            + "/Users/gcenx/Documents/GitHub/wine-private/dlls/wined3d/texture.c / 546.",
        "0224:err:d3d:wined3d_context_gl_set_pixel_format wglSetPixelFormatWINE failed to set pixel format 21 on device context 2601005D.",
        "0224:err:d3d:wined3d_context_gl_update_window Failed to get a device context for window 06DAFF08.",
    ])
    func bigFishErrors(_ line: String) {
        let check = GameQuitCheck(graphicsAPI: .direct3D, throughSteam: false, throughBigFish: true)
        check.observe(line: armed, at: start)
        check.windowDidAppear()
        check.observe(line: firstFrame, at: start + 1)
        check.observe(line: line, at: start + 10)
        #expect(check.failure(exitedAt: start + 10.6) == nil)
        let direct = started()
        direct.observe(line: firstFrame, at: start + 1)
        direct.observe(line: line, at: start + 10)
        #expect(direct.failure(exitedAt: start + 10.6) != nil)
    }

    @Test("Nothing that was asked to quit failed", arguments: [true, false])
    func askedToQuit(fromInside: Bool) {
        let check = GameQuitCheck(graphicsAPI: .direct3D, throughSteam: false)
        check.observe(line: armed, at: start)
        check.observe(line: refusedMode, at: start + 1)
        if fromInside {
            check.observe(line: "second-chance-helper[QuitWatch] notice: quit requested", at: start + 1)
        } else {
            check.quitRequested("the Mac is logging out or shutting down")
        }
        #expect(check.failure(exitedAt: start + 2) == nil)
        #expect(check.wasQuitRequested)
    }

    @Test("A game nothing asked to quit wasn't asked to")
    func notRequested() {
        let check = GameQuitCheck(graphicsAPI: .direct3D, throughSteam: false)
        check.observe(line: armed, at: start)
        check.observe(line: "second-chance-helper[QuitWatch] notice: first frame on screen", at: start)
        #expect(!check.wasQuitRequested)
    }

    @Test("Quitting while winedbg writes a crash's backtrace is a failure; long after, it isn't")
    func quitAfterCrash() throws {
        let crash = "wine: Unhandled page fault on read access to 00000000 at address 0045A1B2 (thread 0024), starting debugger..."
        let check = started(.directDraw)
        check.observe(line: firstFrame, at: start + 1)
        check.observe(line: crash, at: start + 60)
        let failure = try #require(check.failure(exitedAt: start + 64))
        #expect(failure.summary == "it quit 4.0 s after an exception nothing handled")
        #expect(failure.explanation == "Something went wrong inside the game, and it had to close.")
        #expect(check.failure(exitedAt: start + 60 + GameQuitCheck.crashWindow + 1) == nil)
    }

    // From a launch of Curse of Blackmoor Manor through Steam, quit from its
    // own menu 8.5 s after one of Steam's 64-bit programs crashed.
    private let steamCrash = "wine: Unhandled page fault on read access to 0000000000000010 at address 00006F9D6E7FFFED (thread 05a8), starting debugger..."
    private let gameCrash = "wine: Unhandled page fault on read access to C11F1B06 at address 7373840A (thread 0024), starting debugger..."

    @Test("A crash in a program of the other width isn't the game's", arguments: [false, true])
    func crashInAnotherProgram(gameIs64Bit: Bool) throws {
        func exit(after crash: String, by delay: TimeInterval) -> GameQuitCheck.Failure? {
            let check = GameQuitCheck(graphicsAPI: .directDraw, throughSteam: true, gameIs64Bit: gameIs64Bit)
            check.windowDidAppear(at: start)
            check.observe(line: crash, at: start + 60)
            return check.failure(exitedAt: start + 60 + delay)
        }
        let (own, others) = gameIs64Bit ? (steamCrash, gameCrash) : (gameCrash, steamCrash)
        #expect(exit(after: others, by: 8.5) == nil)
        #expect(exit(after: others, by: 0.5) == nil)
        #expect(exit(after: own, by: 8.5)?.wineErrors == [own])
    }

    @Test("A crash counts when the game's width can't be told")
    func crashWithUnknownWidth() {
        let check = started(.directDraw, throughSteam: true)
        check.observe(line: steamCrash, at: start + 60)
        #expect(check.failure(exitedAt: start + 68.5) != nil)
    }

    @Test("An unhandled exception reads as a crash")
    func crash() {
        #expect(GameQuitCheck.isWineError("wine: Unhandled page fault on read access to 00000000 at address 0045A1B2"))
        #expect(GameQuitCheck.knownCause(of: "wine: Unhandled page fault on read access to 00000000") == "Something went wrong inside the game, and it had to close.")
        #expect(!GameQuitCheck.isWineError("0130:fixme:d3d:wined3d_check_device_format_conversion"))
    }

    @Test("A failure carries the text of the last message box the game showed")
    func lastMessageBox() throws {
        let check = GameQuitCheck(graphicsAPI: .directDraw, throughSteam: false)
        check.observe(line: #"0024:trace:msgbox:MSGBOX_OnInit L"Setting up the display""#, at: start)
        check.observe(line: #"0024:trace:msgbox:MSGBOX_OnInit L"DirectDraw Init Failed\nThe game will now quit.""#, at: start + 1)
        let failure = try #require(check.failure(exitedAt: start + 3))
        #expect(failure.lastMessageBox == "DirectDraw Init Failed\nThe game will now quit.")
        #expect(failure.wineErrors.isEmpty)
    }

    @Test("A game that showed no message box has none to report")
    func noMessageBox() throws {
        let failure = try #require(GameQuitCheck(graphicsAPI: .directDraw, throughSteam: false).failure(exitedAt: start + 3))
        #expect(failure.lastMessageBox == nil)
    }
}
