//
//  FocusReturn.swift
//  WineHost
//
//  Whether a window minimising itself is a game's late answer to losing
//  focus it has since been given back. No AppKit state of its own: the
//  program's window feeds it (docs/wine.md).

/// A fullscreen Direct3D game minimises itself when it's told it lost focus
/// (wined3d does, as Windows does), and coming back to its window restores
/// it. Told both at once, as it is when it was too busy to read the first
/// before the second came, it minimises after the window already has key
/// again: Wine turns the focus down, as a minimised window can't have it,
/// and nothing would restore it. Warnings at Waverly Academy sat like that
/// on a busy Mac, its picture still and no click taken.
nonisolated struct FocusReturn {
    private var toldLost = false
    /// Told it lost focus and then that it got it back, with nothing heard
    /// from it since that says it has dealt with either.
    private(set) var unanswered = false

    mutating func told(lost: Bool) {
        if lost {
            toldLost = true
            unanswered = false
        } else {
            unanswered = toldLost
            toldLost = false
        }
    }

    /// The program focused its window: it has read that it got focus back,
    /// so a minimise after this is its own doing.
    mutating func programFocused() { unanswered = false }

    /// The program minimised its window: whether that's its answer to the
    /// loss, so the window, which has key, should be restored. Once only.
    mutating func programMinimised() -> Bool {
        defer { unanswered = false }
        return unanswered
    }
}
