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
//  and the pointer isn't in the band at the top of that screen as tall as
//  the menu bar and a title bar. The clip the game asked for is kept, and
//  each pointer move, and each window entering or leaving a Space or
//  becoming key, decides again: the pointer reaching the top lets it go, so
//  it can move along the menu bar, and moving back down below the band
//  holds it again. The game is still told the pointer is inside its clip
//  rect, as Windows tells it.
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
/// What the game asked for: whether it confines the pointer, and where.
static BOOL gWanted;
static CGRect gWantedRect;
/// Whether this helper is calling Wine's own methods.
static BOOL gPassing;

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

/// How far down from the top of `screen` the menu bar (below a notch, on a
/// MacBook's) and a Space's title bar reach.
static CGFloat revealBand(NSScreen *screen) {
    CGFloat menuBar = [NSStatusBar systemStatusBar].thickness;
    if (@available(macOS 12.0, *)) menuBar = MAX(screen.safeAreaInsets.top, menuBar);
    CGFloat titleBar = [NSWindow frameRectForContentRect:NSZeroRect styleMask:NSWindowStyleMaskTitled].size.height;
    return menuBar + titleBar;
}

/// Whether Wine should hold the pointer now: the key window fullscreen, and
/// the pointer below the band at the top of its screen.
static BOOL clipNow(void) {
    NSWindow *window = NSApp.keyWindow;
    NSScreen *screen = window.screen;
    if (!window || !screen) return NO;
    BOOL fullscreen = (window.styleMask & NSWindowStyleMaskFullScreen) != 0 ||
        (!(window.styleMask & NSWindowStyleMaskTitled) && NSContainsRect(window.frame, screen.frame));
    if (!fullscreen) return NO;
    NSPoint point = [NSEvent mouseLocation];
    NSRect frame = screen.frame;
    BOOL inBand = point.x >= NSMinX(frame) && point.x < NSMaxX(frame) && point.y <= NSMaxY(frame) &&
        point.y >= NSMaxY(frame) - revealBand(screen);
    return !inBand;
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
        NSEventMask moves = NSEventMaskMouseMoved | NSEventMaskLeftMouseDragged | NSEventMaskRightMouseDragged |
            NSEventMaskOtherMouseDragged;
        [NSEvent addLocalMonitorForEventsMatchingMask:moves handler:^NSEvent *(NSEvent *event) {
            decide();
            return event;
        }];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        for (NSNotificationName name in @[NSWindowDidEnterFullScreenNotification, NSWindowDidExitFullScreenNotification,
                                          NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification,
                                          NSApplicationDidBecomeActiveNotification]) {
            [center addObserverForName:name object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
                decide();
            }];
        }
        helperReport("NativeFullscreen", "notice", "the pointer is held where the game confines it only while it's fullscreen");
    });
}
