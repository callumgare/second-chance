//
//  FreezeJudge.swift
//  SecondChanceKit
//
//  Whether a running game has frozen, from its frame clock (`FrameClock`):
//  no frame for `quietAfter` while it was in front of the player the whole
//  time. A game in the background, minimised or hidden may stop drawing on
//  purpose, and does nothing wrong by it, so the quiet is only counted from
//  when it was last in view as well as from its last frame. Once frozen it
//  stays so until a frame comes, wherever the game is then: the notice the
//  wrapp puts up takes it out of the front itself.
//
//  On a heavily loaded Mac a game can go many seconds between frames
//  without being stuck, so the quiet needed grows by the loading window's
//  `heavyLoadFactor`, and until the load is known it is taken as heavy:
//  judged late rather than wrongly. Pure, so it can be tested; the wrapp's
//  `FreezeWatch` feeds it once a second. docs/wrapp-launch.md#a-game-that-freezes

import Foundation

public nonisolated struct FreezeJudge: Sendable {
    /// No frame for this long with the game in view, and it has frozen.
    /// Direct3D games draw every frame, menus and loading screens included
    /// (a load that blocks drawing for longer than this is rare, and the
    /// notice it would bring only offers to wait).
    public static let defaultQuietAfter: TimeInterval = 15

    /// What changed at a tick.
    public enum Event: Equatable, Sendable {
        /// No frame has come for `quietFor` seconds, with the game in view.
        case froze(quietFor: TimeInterval)
        /// A frame came again, `frozenFor` seconds after the quiet began.
        case resumed(frozenFor: TimeInterval)
    }

    public let quietAfter: TimeInterval
    public let heavyLoadFactor: TimeInterval

    /// Since when (uptime) the game has been in view without a break.
    private var inViewSince: TimeInterval?
    /// The freeze: when its quiet began, and the last frame before it.
    private var freeze: (quietSince: TimeInterval, lastFrame: TimeInterval)?
    /// Whether the quiet is long enough that the load decides: the watch
    /// reads it then, rather than every second.
    public private(set) var needsLoad = false

    public init(quietAfter: TimeInterval = FreezeJudge.defaultQuietAfter,
                heavyLoadFactor: TimeInterval = LoadingStage.heavyLoadFactor) {
        self.quietAfter = quietAfter
        self.heavyLoadFactor = heavyLoadFactor
    }

    /// Whether the game is frozen now.
    public var isFrozen: Bool { freeze != nil }

    /// How long the game has been frozen at `now`, counted from the start of
    /// the quiet; nil when it isn't.
    public func frozenFor(at now: TimeInterval) -> TimeInterval? {
        freeze.map { now - $0.quietSince }
    }

    /// Judge the clock at `now` (uptime seconds, `FrameClock.now`):
    /// `reading` is what the clock says (nil before the first frame, which
    /// the launch's own watch looks after), `inView` whether the game is in
    /// front of the player and the Mac awake to show it, and `heavyLoad`
    /// whether the Mac is heavily loaded (nil while not known).
    public mutating func tick(now: TimeInterval, reading: FrameClock.Reading?, inView: Bool, heavyLoad: Bool?) -> Event? {
        guard let reading else {
            inViewSince = inView ? (inViewSince ?? now) : nil
            return nil
        }
        if let freeze {
            guard reading.lastFrame > freeze.lastFrame else { return nil }
            self.freeze = nil
            needsLoad = false
            inViewSince = inView ? now : nil
            return .resumed(frozenFor: now - freeze.quietSince)
        }
        guard inView else {
            inViewSince = nil
            needsLoad = false
            return nil
        }
        let since = inViewSince ?? now
        inViewSince = since
        let quietSince = max(reading.lastFrame, since)
        let quiet = now - quietSince
        needsLoad = quiet >= quietAfter
        let needed = heavyLoad == false ? quietAfter : quietAfter * heavyLoadFactor
        guard quiet >= needed else { return nil }
        freeze = (quietSince, reading.lastFrame)
        needsLoad = false
        return .froze(quietFor: quiet)
    }
}
