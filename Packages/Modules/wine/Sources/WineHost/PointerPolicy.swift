//
//  PointerPolicy.swift
//  WineHost
//
//  Where a hosted program's pointer is held and which cursor shows, from
//  where the pointer is and what's under it. No AppKit state of its own:
//  the window host feeds it each move and change and carries out what it
//  decides (docs/wine.md, "The pointer").

import CoreGraphics

/// The rules, in a window and in fullscreen:
///
/// - In a window the pointer is free. Over the window, the program's cursor
///   shows (cnc-ddraw hides the Mac's and draws its own); anywhere else, the
///   arrow.
/// - Fullscreen (in a Space, or a window covering its screen), over the
///   picture the program confines the pointer to, the pointer is held at the
///   picture's left and right edges but free up and down, so it reaches the
///   menu bar and title bar at the top and the Dock at the bottom.
/// - Over anything that isn't the program's window (the menu bar, the
///   Space's title bar, the Dock, another app's window) it's free and the
///   arrow shows; back over the picture it's held again and the program's
///   cursor shows.
/// - Once free, the bars beside the picture keep it free, with the arrow,
///   until it reaches the picture.
/// - At the top or bottom edge, fullscreen, it's free with the program's
///   cursor still showing: the arrow waits until the menu bar and title
///   bar, or the Dock, show and the pointer is over them. The menu bar and
///   title bar count as something else until they've gone again.
/// - Nothing is held while the app is inactive or the program's window
///   isn't key, and the cursor is left to macOS.
nonisolated struct PointerPolicy {
    enum Mode: Equatable {
        case window
        /// In a Space, or a window without a title bar covering its screen.
        case fullScreen
    }

    /// What's under the pointer.
    enum Under: Equatable {
        /// The picture: inside the rect the program confines the pointer to,
        /// or its window's content when it confines it nowhere.
        case picture
        /// The program's window, outside the picture: the bars beside it.
        case window
        /// Anything else: the menu bar, a Space's title bar, the Dock,
        /// another window, the desktop.
        case other
        /// The window's top or bottom edge, fullscreen, where macOS shows
        /// the menu bar and title bar, or the Dock, for a pointer pushed
        /// against it (below a notch the window ends at the menu bar).
        case edge
    }

    enum Cursor: Equatable {
        /// The program's own (hidden, while cnc-ddraw draws its own).
        case program
        case arrow
        /// Left to macOS: the app isn't the one in front.
        case leave
    }

    struct Input: Equatable {
        /// The app active and the program's window key.
        var active: Bool
        var mode: Mode
        /// The rect the program confines the pointer to (its picture), in
        /// screen points; nil when it confines it nowhere.
        var clip: CGRect?
        /// The screen the window is on, in the same space.
        var screen: CGRect
        var under: Under
    }

    struct Decision: Equatable {
        /// Where to hold the pointer, in screen points; nil, it's free.
        var hold: CGRect?
        var cursor: Cursor
    }

    /// Whether the pointer is held now: in fullscreen, it reached the
    /// picture and hasn't left it for something else since.
    private(set) var held = false

    mutating func decide(_ input: Input) -> Decision {
        guard input.active else {
            held = false
            return Decision(hold: nil, cursor: .leave)
        }
        guard input.mode == .fullScreen, let clip = input.clip else {
            held = false
            return Decision(hold: nil, cursor: input.under == .other ? .arrow : .program)
        }
        switch input.under {
        case .picture: held = true
        case .other: held = false
        case .window: break   // a bar: as it was
        case .edge:
            // Free, to push against the screen's edge, but the arrow waits
            // for the menu bar or the Dock to show.
            held = false
            return Decision(hold: nil, cursor: .program)
        }
        guard held else { return Decision(hold: nil, cursor: .arrow) }
        // The picture's sides, the screen's whole height.
        let hold = CGRect(x: clip.minX, y: input.screen.minY, width: clip.width, height: input.screen.height)
        return Decision(hold: hold, cursor: .program)
    }
}
