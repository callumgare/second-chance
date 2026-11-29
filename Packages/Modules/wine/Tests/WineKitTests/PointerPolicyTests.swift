import CoreGraphics
import Testing
@testable import WineHost

/// The user's rules for the pointer and cursor, in a window and fullscreen
/// (`PointerPolicy`; .local spec S1–S6 in docs/wine.md's terms).
struct PointerPolicyTests {
    /// A 2560×1440 screen with a 4:3 picture in the middle, as cnc-ddraw
    /// confines the pointer to it in a Space.
    static let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    static let picture = CGRect(x: 320, y: 0, width: 1920, height: 1440)
    static let sides = CGRect(x: 320, y: 0, width: 1920, height: 1440)

    static func input(_ under: PointerPolicy.Under, mode: PointerPolicy.Mode = .fullScreen, clip: CGRect? = picture,
                      active: Bool = true) -> PointerPolicy.Input {
        PointerPolicy.Input(active: active, mode: mode, clip: clip, screen: screen, under: under)
    }

    @Test("In a window the pointer is free: the program's cursor over its window, the arrow elsewhere")
    func window() {
        var policy = PointerPolicy()
        let clip = CGRect(x: 100, y: 100, width: 640, height: 480)
        #expect(policy.decide(Self.input(.picture, mode: .window, clip: clip)) == .init(hold: nil, cursor: .program))
        #expect(policy.decide(Self.input(.other, mode: .window, clip: clip)) == .init(hold: nil, cursor: .arrow))
        #expect(policy.decide(Self.input(.picture, mode: .window, clip: clip)) == .init(hold: nil, cursor: .program))
        #expect(!policy.held)
    }

    @Test("Fullscreen over the picture: held at its sides, the whole height, the program's cursor")
    func fullScreenPicture() {
        var policy = PointerPolicy()
        #expect(policy.decide(Self.input(.picture)) == .init(hold: Self.sides, cursor: .program))
        #expect(policy.held)
    }

    @Test("The hold reaches the screen's top and bottom, for the menu bar and the Dock, whatever the picture's height")
    func holdReachesTopAndBottom() {
        var policy = PointerPolicy()
        let shortPicture = CGRect(x: 0, y: 90, width: 2560, height: 1260)   // a picture wider than the screen's shape: bars above and below
        let hold = policy.decide(Self.input(.picture, clip: shortPicture)).hold
        #expect(hold == CGRect(x: 0, y: 0, width: 2560, height: 1440))
    }

    @Test("Over the menu bar, title bar or Dock: free, with the arrow; back over the picture, held again")
    func otherUI() {
        var policy = PointerPolicy()
        _ = policy.decide(Self.input(.picture))
        #expect(policy.decide(Self.input(.other)) == .init(hold: nil, cursor: .arrow))
        #expect(!policy.held)
        #expect(policy.decide(Self.input(.picture)) == .init(hold: Self.sides, cursor: .program))
    }

    @Test("At the top edge: free, the program's cursor still showing until the menu bar shows")
    func topEdge() {
        var policy = PointerPolicy()
        _ = policy.decide(Self.input(.picture))
        #expect(policy.decide(Self.input(.edge)) == .init(hold: nil, cursor: .program))
        #expect(policy.decide(Self.input(.other)) == .init(hold: nil, cursor: .arrow))   // the bars show
        #expect(policy.decide(Self.input(.picture)) == .init(hold: Self.sides, cursor: .program))   // and go
    }

    @Test("Once free, a bar beside the picture keeps it free with the arrow until the picture")
    func barsStayFree() {
        var policy = PointerPolicy()
        _ = policy.decide(Self.input(.picture))
        _ = policy.decide(Self.input(.other))                     // up to the menu bar, along past the edge
        #expect(policy.decide(Self.input(.window)) == .init(hold: nil, cursor: .arrow))   // down onto a bar
        #expect(policy.decide(Self.input(.window)) == .init(hold: nil, cursor: .arrow))
        #expect(policy.decide(Self.input(.picture)) == .init(hold: Self.sides, cursor: .program))
    }

    @Test("Entering fullscreen with the pointer over a bar: free until it reaches the picture")
    func enteringOverABar() {
        var policy = PointerPolicy()
        _ = policy.decide(Self.input(.picture, mode: .window))
        #expect(policy.decide(Self.input(.window)) == .init(hold: nil, cursor: .arrow))
        #expect(policy.decide(Self.input(.picture)).hold == Self.sides)
    }

    @Test("Held, a move that's still over the window (the picture's edge) stays held")
    func heldOverWindowStaysHeld() {
        var policy = PointerPolicy()
        _ = policy.decide(Self.input(.picture))
        #expect(policy.decide(Self.input(.window)) == .init(hold: Self.sides, cursor: .program))
    }

    @Test("Leaving fullscreen lets go; coming back, held again once over the picture")
    func inAndOut() {
        var policy = PointerPolicy()
        _ = policy.decide(Self.input(.picture))
        #expect(policy.decide(Self.input(.picture, mode: .window)) == .init(hold: nil, cursor: .program))
        #expect(!policy.held)
        #expect(policy.decide(Self.input(.picture)).hold == Self.sides)
    }

    @Test("Inactive, or not key: nothing held, the cursor left to macOS; active again, held over the picture")
    func inactive() {
        var policy = PointerPolicy()
        _ = policy.decide(Self.input(.picture))
        #expect(policy.decide(Self.input(.picture, active: false)) == .init(hold: nil, cursor: .leave))
        #expect(!policy.held)
        #expect(policy.decide(Self.input(.picture)).hold == Self.sides)
    }

    @Test("A program that confines the pointer nowhere isn't held, fullscreen or not")
    func noClip() {
        var policy = PointerPolicy()
        #expect(policy.decide(Self.input(.picture, clip: nil)) == .init(hold: nil, cursor: .program))
        #expect(policy.decide(Self.input(.other, clip: nil)) == .init(hold: nil, cursor: .arrow))
    }
}
