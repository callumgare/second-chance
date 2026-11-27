import Foundation
import Testing
@testable import SCKit

@Suite("Someone using the screen")
struct ConsoleStateTests {
    static let me: uid_t = 501
    static let console = ConsoleState.Login(user: "person", uid: me, onConsole: true, locked: false)
    static let slot = ConsoleState.Login(user: "slot-2", uid: 503, onConsole: false, locked: false)

    @Test("Refused only as the console user, unlocked, with input in the last few minutes")
    func refusal() {
        #expect(ConsoleState.refusal(consoleLogins: [Self.console, Self.slot], uid: Self.me, idleSeconds: 30) != nil)
        // An unattended Mac.
        #expect(ConsoleState.refusal(consoleLogins: [Self.console], uid: Self.me, idleSeconds: 3600) == nil)
        // A background login's user isn't at the console.
        #expect(ConsoleState.refusal(consoleLogins: [Self.console, Self.slot], uid: 503, idleSeconds: 5) == nil)
        // A locked screen: nobody is working on it.
        var locked = Self.console
        locked.locked = true
        #expect(ConsoleState.refusal(consoleLogins: [locked], uid: Self.me, idleSeconds: 5) == nil)
        // Nothing to go on.
        #expect(ConsoleState.refusal(consoleLogins: [], uid: Self.me, idleSeconds: 5) == nil)
        #expect(ConsoleState.refusal(consoleLogins: [Self.console], uid: Self.me, idleSeconds: nil) == nil)
    }

    @Test("--here and SC_HERE=1 let it through without looking")
    func here() {
        #expect(ConsoleState.refusal(here: true, environment: [:]) == nil)
        #expect(ConsoleState.refusal(here: false, environment: ["SC_HERE": "1"]) == nil)
    }

    @Test("ioreg's HIDIdleTime is nanoseconds")
    func idle() {
        let output = """
        +-o IOHIDSystem  <class IOHIDSystem, id 0x100000abc>
            {
              "HIDIdleTime" = 277646529708
            }
        """
        #expect(ConsoleState.idleSeconds(fromIORegHID: output).map { Int($0) } == 277)
        #expect(ConsoleState.idleSeconds(fromIORegHID: "nothing") == nil)
    }
}
