//
//  fullscreen_cursor_clip.m
//  Holds the pointer where the game confines it only while the game is
//  fullscreen, and lets it go at the top of the screen there, where the
//  menu bar and the Space's title bar show.
//
//  A game confines the pointer with ClipCursor (cnc-ddraw does, to its
//  picture, once it has the mouse), and Wine's Mac driver holds the real
//  pointer there: -[WineApplicationController startClippingCursor:] until
//  -stopClippingCursor. In a window that traps the pointer in it, so the
//  player can't leave it for another app, as they can any Mac window. In a
//  fullscreen Space it keeps the pointer off the letterbox bars, which is
//  right, but also out of the menu bar and the title bar's buttons, which
//  show at the top of the screen and reach across it.
//
//  So the two methods are replaced. Wine clips only while the key window
//  is fullscreen (in a Space, or covering its screen without a title bar)
//  and the pointer is over it: not over another window (the menu bar, the
//  Space's title bar, the Dock, a notification), which AppKit finds under
//  the pointer once it shows, and not at the window's top edge, the way to
//  the menu bar (below a notch the window ends where the menu bar is).
//  Their heights are never assumed. The clip the game asked for is kept,
//  and each pointer move, and each window entering or leaving a Space or
//  becoming key, decides again: the pointer reaching the top lets it go, so
//  it can move along the menu bar, and moving back down onto the game's
//  window holds it again. The game is still told the pointer is inside its
//  clip rect, as Windows tells it.
//
//  Cursor lock asks whether cnc-ddraw holds the cursor by Wine's clipping,
//  which this leaves off in a window: fullscreenCursorClipHeldOff() says when
//  the game's clip is held off here.
//
//  Armed with native fullscreen, in the game's process (NATIVE_MACOS_
//  FULLSCREEN_EXE). The window host (WineWindowHost) does the same for a
//  game whose windows are the wrapp's own.
//
//  Built into in_process_helpers.dylib by build-in-process-helpers.sh; see
//  docs/wine-in-process-helpers.md.
//

#import <Cocoa/Cocoa.h>
#import <objc/message.h>
#import <objc/runtime.h>

#include "helper_common.h"

// Main thread only, as Wine's controller is.
static IMP gStartClipping;
static IMP gStopClipping;
static IMP gSetCursorPosition;
/// What the game asked for: whether it confines the pointer, and where.
static BOOL gWanted;
static CGRect gWantedRect;
/// Whether this helper is calling Wine's own methods.
static BOOL gPassing;
/// Whether the last move came from a tablet, which places the pointer
/// where its pen is: a warp can't hold it, and is undone by the next move.
static BOOL gTabletMoves;

static id controller(void) {
    Class controllerClass = NSClassFromString(@"WineApplicationController");
    if (![controllerClass respondsToSelector:@selector(sharedController)]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(controllerClass, @selector(sharedController));
}

static BOOL wineClipping(id wine) {
    @try {
        return [[wine valueForKey:@"clippingCursor"] boolValue];
    } @catch (NSException *exception) {
        return NO;
    }
}

/// The key window, if it's fullscreen: in a Space, or covering its screen
/// without a title bar.
static NSWindow *fullscreenKeyWindow(void) {
    NSWindow *window = NSApp.keyWindow;
    NSScreen *screen = window.screen;
    if (!window || !screen) return nil;
    BOOL fullscreen = (window.styleMask & NSWindowStyleMaskFullScreen) != 0 ||
        (!(window.styleMask & NSWindowStyleMaskTitled) && NSContainsRect(window.frame, screen.frame));
    return fullscreen ? window : nil;
}

/// Whether a Space's menu bar and title bar are showing over `window`:
/// AppKit's window holding the title bar in a Space, which slides down onto
/// the screen below the menu bar as both show and back above it as both hide.
/// They stay a while after the pointer leaves them, below them.
static BOOL barsShown(NSWindow *window) {
    NSScreen *screen = window.screen;
    for (NSWindow *other in NSApp.windows) {
        if (other == window || !other.isVisible || other.screen != screen ||
            NSHeight(other.frame) >= NSHeight(screen.frame) / 4 ||
            [NSStringFromClass([other class]) rangeOfString:@"FullScreen"].location == NSNotFound) continue;
        return NSMaxY(other.frame) <= NSMaxY(screen.frame) + 0.5 && NSMinY(other.frame) < NSMaxY(screen.frame);
    }
    return NO;
}

/// Whether Wine should hold the pointer now: the key window fullscreen, and
/// the pointer over it, below its top edge, with the Space's bars gone.
static BOOL clipNow(void) {
    NSWindow *window = fullscreenKeyWindow();
    if (!window) return NO;
    NSPoint point = [NSEvent mouseLocation];
    if ([NSWindow windowNumberAtPoint:point belowWindowWithWindowNumber:0] != window.windowNumber) return NO;
    return point.y < NSMaxY(window.frame) - 1 && !barsShown(window);
}

static BOOL passStart(id wine, CGRect rect) {
    gPassing = YES;
    BOOL done = ((BOOL (*)(id, SEL, CGRect))gStartClipping)(wine, @selector(startClippingCursor:), rect);
    gPassing = NO;
    return done;
}

static BOOL passStop(id wine) {
    gPassing = YES;
    BOOL done = ((BOOL (*)(id, SEL))gStopClipping)(wine, @selector(stopClippingCursor));
    gPassing = NO;
    return done;
}

/// Wine holds the pointer, or lets it go, as the game's clip and where the
/// window and pointer are say.
static void decide(void) {
    id wine = controller();
    if (!wine || !gWanted) return;
    BOOL clip = clipNow();
    BOOL clipping = wineClipping(wine);
    if (clip && !clipping) passStart(wine, gWantedRect);
    else if (!clip && clipping) passStop(wine);
}

static BOOL replacementStartClipping(id self, SEL _cmd, CGRect rect) {
    if (gPassing) return passStart(self, rect);
    gWanted = YES;
    gWantedRect = rect;
    if (clipNow()) return passStart(self, rect);
    if (wineClipping(self)) passStop(self);
    return YES;
}

static BOOL replacementStopClipping(id self, SEL _cmd) {
    if (!gPassing) gWanted = NO;
    return passStop(self);
}

/// Wine's warp of the pointer (the game's SetCursorPos), left undone while
/// the pointer is let go in fullscreen. cnc-ddraw warps it to its game's
/// cursor on nearly every move while it has the mouse, so over the menu bar
/// or the Space's title bar the pointer was put back onto the picture as soon
/// as it left the screen's top row. Nor from a tablet, whose next move puts
/// the pointer back under the pen: the pointer flickered between the two.
static BOOL replacementSetCursorPosition(id self, SEL _cmd, CGPoint position) {
    if (gTabletMoves || (gWanted && fullscreenKeyWindow() && !clipNow())) return YES;
    return ((BOOL (*)(id, SEL, CGPoint))gSetCursorPosition)(self, _cmd, position);
}

/// Makes Wine send the game the next move as where the pointer is, clamped to
/// the game's clip, rather than as a move from where it was. Wine sends a
/// move from where it was whenever the pointer is at the clip's edge going
/// outwards, as it would be stopped there; a tablet's pointer isn't, and
/// moving back from beyond the edge moved the game's cursor off it, from the
/// edge, until a later move put it back. A tablet's moves are all sent this
/// way, so the game's cursor waits at the edge until the pen comes back.
static void nextMoveAbsolute(void) {
    id wine = controller();
    Ivar ivar = wine ? class_getInstanceVariable(object_getClass(wine), "forceNextMouseMoveAbsolute") : NULL;
    if (!ivar) return;
    *(BOOL *)((char *)(__bridge void *)wine + ivar_getOffset(ivar)) = YES;
}

/// Called where cursor lock reads Wine's own clipping, as it reads it.
int fullscreenCursorClipHeldOff(void) {
    id wine = controller();
    return gStartClipping && gWanted && wine && !wineClipping(wine);
}

__attribute__((constructor))
static void fullscreenCursorClipInit(void) {
    if (!processRunsExeNamedBy("NATIVE_MACOS_FULLSCREEN_EXE")) return;
    // Wine's classes are there once winemac.so has loaded, after this runs.
    dispatch_async(dispatch_get_main_queue(), ^{
        Class controllerClass = NSClassFromString(@"WineApplicationController");
        if (!controllerClass || !classDefinesMethod(controllerClass, @selector(startClippingCursor:)) ||
            !classDefinesMethod(controllerClass, @selector(stopClippingCursor))) {
            helperReport("NativeFullscreen", "warning",
                         "Wine's cursor clipping not found: the pointer is held where the game confines it, in a window too");
            return;
        }
        gStartClipping = replaceOwnMethod(controllerClass, @selector(startClippingCursor:), (IMP)replacementStartClipping);
        gStopClipping = replaceOwnMethod(controllerClass, @selector(stopClippingCursor), (IMP)replacementStopClipping);
        if (classDefinesMethod(controllerClass, @selector(setCursorPosition:)))
            gSetCursorPosition = replaceOwnMethod(controllerClass, @selector(setCursorPosition:),
                                                  (IMP)replacementSetCursorPosition);
        NSEventMask moves = NSEventMaskMouseMoved | NSEventMaskLeftMouseDragged | NSEventMaskRightMouseDragged |
            NSEventMaskOtherMouseDragged;
        [NSEvent addLocalMonitorForEventsMatchingMask:moves handler:^NSEvent *(NSEvent *event) {
            gTabletMoves = event.subtype == NSEventSubtypeTabletPoint;
            decide();
            if (gTabletMoves) nextMoveAbsolute();
            return event;
        }];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        for (NSNotificationName name in @[NSWindowDidEnterFullScreenNotification, NSWindowDidExitFullScreenNotification,
                                          NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification,
                                          NSApplicationDidBecomeActiveNotification, NSWindowDidMoveNotification]) {
            [center addObserverForName:name object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
                decide();
            }];
        }
        helperReport("NativeFullscreen", "notice", "the pointer is held where the game confines it only while it's fullscreen");
    });
}
