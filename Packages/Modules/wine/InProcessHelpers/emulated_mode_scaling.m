//
//  emulated_mode_scaling.m
//  Scales a Direct3D game's picture up to the display when Wine is emulating
//  the display mode the game asked for.
//
//  Old games switch the display to the mode they were made for -- The White
//  Wolf of Icicle Creek asks for 800x600 -- and quit when the switch fails,
//  as it does on a display that has no such mode (a MacBook's built-in one
//  has no 4:3 modes at all). With EmulateModeset on, Wine's win32u says yes
//  to any common mode without touching the real display, and maps the game's
//  windows up to the real display's size: the 800x600 window becomes a
//  1260x945 Mac window on a 1512x945 display, the scale kept equal on both
//  axes. Mouse positions are mapped back down the same way.
//
//  Wine scales the picture itself: Direct3D's since 10.8 (271fcfd7), with
//  black bars beside it since 10.17 (2d9a2135), and a GDI program's placed
//  where the mouse is mapped in our builds (`gdi-scaled-centred`). What's
//  left here (each explained at its MARK below): a game's borderless window
//  isn't pushed below the menu bar, which would stop Wine treating it as
//  fullscreen; two win32u calls are skipped while the game is in the
//  background, so its picture is still right when the player comes back to
//  it; Wine's hold on the pointer is worked out again when the window
//  changes shape; and the emulated mode is known on the main thread, for
//  native fullscreen and the puppet's picture.
//
//  Armed by EMULATED_MODE_SCALING_EXE, in the process running that .exe.
//
//  Built into in_process_helpers.dylib by WrappTemplate/setup-wine.sh; see
//  docs/wine-in-process-helpers.md.
//

#import <Cocoa/Cocoa.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <math.h>
#include <stdatomic.h>

#include "helper_common.h"

static os_log_t gLog;

#if defined(__x86_64__)

// The parts of Windows' DEVMODEW this file reads, laid out as Windows does.
typedef struct {
    uint16_t dmDeviceName[32];
    uint16_t dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
    uint32_t dmFields;
    uint8_t union1[16];
    int16_t dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
    uint16_t dmFormName[32];
    uint16_t dmLogPixels;
    uint32_t dmBitsPerPel, dmPelsWidth, dmPelsHeight;
    uint8_t rest[220 - 180];
} WineDevMode;
_Static_assert(sizeof(WineDevMode) == 220, "DEVMODEW is 220 bytes");
_Static_assert(__builtin_offsetof(WineDevMode, dmPelsWidth) == 172, "dmPelsWidth is at 172");

// win32u.so's exports are its Unix side, built with the platform's own
// calling convention (not the Microsoft one WINAPI means in PE code).
typedef int (*EnumDisplaySettingsFn)(void *device, uint32_t index, WineDevMode *mode, uint32_t flags);
static EnumDisplaySettingsFn gEnumDisplaySettings;
static const uint32_t kEnumCurrentSettings = (uint32_t)-1;

/// The display mode the game sees, emulated or real; NO if win32u can't say.
static BOOL emulatedModeSize(CGSize *size) {
    if (!gEnumDisplaySettings) return NO;
    WineDevMode mode = {0};
    mode.dmSize = sizeof(mode);
    if (!gEnumDisplaySettings(NULL, kEnumCurrentSettings, &mode, 0) || !mode.dmPelsWidth || !mode.dmPelsHeight) return NO;
    *size = CGSizeMake(mode.dmPelsWidth, mode.dmPelsHeight);
    return YES;
}

/// How much Wine scales the game's windows up: the real display's size over
/// the mode's, the smaller of the two axes (win32u's monitor_get_dpi). 1
/// when the mode isn't emulated or matches the display.
static CGFloat wineScale(void) {
    CGSize mode;
    if (!emulatedModeSize(&mode)) return 1.0;
    CGSize display = wineMainDisplaySize();
    if (display.width <= 0 || display.height <= 0) return 1.0;
    return fmin(display.width / mode.width, display.height / mode.height);
}

#endif

// MARK: - The mode, for the main thread
//
// win32u can only be asked from a Wine thread, and the main thread needs the
// mode (whether a window shows a scaled picture, and where), so the game's
// thread answers it the next time it looks at its message queue, through
// win32u's NtUserPeekMessage and NtUserGetMessage (replaced in its syscall
// table, as below), where it holds none of Wine's locks; the windows are then
// drawn again with it. Asking once, as the game's thread first reads its
// queue, covers a mode set before this dylib was loaded (a game's first
// ChangeDisplaySettings loads the Mac driver, and so this) and one set by
// another process before the game started (the wrapp's display_mode.exe); a
// mode the game changes to later is noted as it changes it.

static _Atomic uint64_t gKnownMode;   // width << 32 | height; 0 while unknown

#if defined(__x86_64__)
static _Atomic BOOL gModeWanted = YES;

/// A Wine thread only. Draws the windows again when the mode has changed.
static void noteModeFromWin32u(void) {
    CGSize size;
    if (!emulatedModeSize(&size)) return;
    uint64_t mode = (uint64_t)size.width << 32 | (uint64_t)size.height;
    if (gKnownMode == mode) return;
    gKnownMode = mode;
    dispatch_async(dispatch_get_main_queue(), ^{
        for (NSWindow *window in NSApp.windows) [window.contentView setNeedsDisplay:YES];
    });
}
#endif

static BOOL knownModeSize(CGSize *size) {
    uint64_t mode = gKnownMode;
    if (!mode) return NO;
    *size = CGSizeMake((uint32_t)(mode >> 32), (uint32_t)mode);
    return YES;
}

// MARK: - Keeping the picture while the game is in the background
//
// When a fullscreen Direct3D game loses focus, wined3d puts the desktop mode
// back and minimizes the game's window (wined3d_swapchain_activate), as
// Windows does. Here that goes wrong twice over:
//
// - The window is restored at once, while the game is still behind other
//   apps: a window in a fullscreen Space can't be minimized, and Wine then
//   restores it. Wine's Mac driver gives the restored window the Mac window's
//   frame (macdrv_ShowWindow), which is in the display's points, not the
//   emulated mode's, so the game's 800x600 window becomes 1512x945 in an
//   800x600 world, scaled up off the screen. Restoring it also makes it the
//   active window again, so when the player really comes back nothing is
//   left to put it right, and wined3d never moves it back to 800x600.
// - With the desktop mode back, Wine stops scaling the window, and the game
//   resets its device as soon as it is restored, before it is in front, so
//   the game's own mode isn't asked for again.
//
// Either way the picture comes back half a screen up with black below. With
// the mode emulated, neither step does anything for the real display, so
// from the moment the game's app is put in the background a request to
// restore the desktop's mode (a NULL mode) and one to minimize a window are
// answered as done without doing them. The window stays in its Space, scaled,
// and on the player's return wined3d activates it as normal, and the game's
// reset finds the mode it asks for already set.
//
// With the game's windows shown by another app (the wrapp hosting them,
// docs/wine.md), this process is never the active app and hears nothing as
// that app resigns active. So a request to restore the desktop's mode or to
// minimize also starts this when macOS says the app showing the game isn't
// in front, as is the case whenever wined3d makes them on losing focus.
//
// A window losing key to another app while the game's app stays active
// (a panel that takes key without activating its app, as Gatekeeper's
// "Verifying" one does) loses focus as far as Wine is concerned, so it
// starts this too.
//
// The game hears of losing focus through its message queue, after the app
// has. A quick Cmd-Tab brings the app back before the game has handled
// losing focus, so coming back to the front doesn't end this: the game asking
// for its own mode again (a mode that isn't NULL) does, as wined3d does when
// it handles the return.
//
// The game's Windows side reaches win32u.so's functions through the syscall
// table in win32u.so's __DATA,__data, which ntdll keeps a pointer to; the
// two entries are replaced there.

#if defined(__x86_64__)

typedef int32_t (*ChangeDisplaySettingsFn)(void *device, void *mode, void *hwnd, uint32_t flags, void *lparam);
typedef int32_t (*ShowWindowFn)(void *hwnd, int32_t cmd);
static ChangeDisplaySettingsFn gChangeDisplaySettings;
static ShowWindowFn gShowWindow;
/// Whether the game's app has been in the background since the game last
/// asked for its own mode: set on the main thread as the app resigns active,
/// cleared and read on the game's threads.
static _Atomic BOOL gInBackground;
static _Atomic BOOL gReportedKept;

static BOOL keepingInBackground(const char *what) {
    if (!gInBackground || fabs(wineScale() - 1.0) < 0.01) return NO;
    os_log(gLog, "[EmulatedMode] in the background, so not %{public}s", what);
    if (!gReportedKept) {
        gReportedKept = YES;
        helperReport("EmulatedMode", "notice", "keeping the game's display mode and window while it's in the background");
    }
    return YES;
}

/// Whether the app showing the game's windows isn't in front, asked of macOS
/// now: the game's own app, or the one hosting its windows (WINE_HOST_PID,
/// docs/wine.md), which this process hears nothing of as it resigns active.
/// Its windows' losing focus reaches the game only after the app has.
static BOOL appShowingGameInBackground(void) {
    static pid_t shownBy;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *host = getenv("WINE_HOST_PID");
        shownBy = host && atoi(host) > 0 ? (pid_t)atoi(host) : getpid();
    });
    @autoreleasepool {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:shownBy];
        return app && !app.active;
    }
}

/// Notes the game's being in the background when the app showing it is,
/// for a request wined3d makes as the game loses focus.
static void noteBackgroundAsked(const char *what) {
    if (gInBackground || fabs(wineScale() - 1.0) < 0.01 || !appShowingGameInBackground()) return;
    os_log(gLog, "[EmulatedMode] asked for %{public}s while the game's app isn't in front", what);
    gInBackground = YES;
}

static int32_t changeDisplaySettingsKeepingMode(void *device, void *mode, void *hwnd, uint32_t flags, void *lparam) {
    if (!mode) noteBackgroundAsked("the desktop's display mode");
    if (!mode && keepingInBackground("restoring the desktop's display mode")) return 0;   // DISP_CHANGE_SUCCESSFUL
    if (mode && gInBackground) {
        gInBackground = NO;
        os_log(gLog, "[EmulatedMode] the game asked for its mode again, so it has handled coming back");
    }
    int32_t result = gChangeDisplaySettings(device, mode, hwnd, flags, lparam);
    if (result == 0) noteModeFromWin32u();   // DISP_CHANGE_SUCCESSFUL
    return result;
}

static int32_t showWindowKeepingWindow(void *hwnd, int32_t cmd) {
    enum { SW_MINIMIZE = 6 };
    if (cmd == SW_MINIMIZE) noteBackgroundAsked("the game's window minimized");
    if (cmd == SW_MINIMIZE && keepingInBackground("minimizing the game's window")) return 1;   // it was visible
    return gShowWindow(hwnd, cmd);
}

/// Where win32u's system call table holds `name`, with what it holds there
/// in `original`, or NULL if it isn't there exactly once.
static void **win32uSyscallSlot(const char *name, void **original) {
    intptr_t slide = 0;
    const struct mach_header_64 *win32u = loadedImageNamed("win32u.so", &slide, NULL);
    void *function = win32u ? dlsym(RTLD_DEFAULT, name) : NULL;
    if (!function) return NULL;
    void **slot = imageSlotHolding(win32u, slide, function);
    if (slot) *original = function;
    return slot;
}

/// Whether both entries were replaced; neither is unless both are found.
static BOOL keepPictureInBackground(void) {
    void *change = NULL, *show = NULL;
    void **changeSlot = win32uSyscallSlot("NtUserChangeDisplaySettings", &change);
    void **showSlot = win32uSyscallSlot("NtUserShowWindow", &show);
    if (!changeSlot || !showSlot) return NO;
    // Set before the table points at the wrappers, which call them.
    gChangeDisplaySettings = (ChangeDisplaySettingsFn)change;
    gShowWindow = (ShowWindowFn)show;
    if (!replaceImageSlot(changeSlot, (void *)changeDisplaySettingsKeepingMode)) return NO;
    if (!replaceImageSlot(showSlot, (void *)showWindowKeepingWindow)) {
        *changeSlot = change;
        return NO;
    }
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:NSApplicationDidResignActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification *note) { (void)note; gInBackground = YES; }];
    // Another app's panel taking key counts as a switch away too: wined3d
    // puts the desktop mode back for it the same (focus_watch.m).
    watchKeyLostToAnotherApp(^(NSWindow *window) {
        os_log(gLog, "[EmulatedMode] window %ld lost key to another app", (long)window.windowNumber);
        gInBackground = YES;
    }, nil);
    return YES;
}

// The game's message loop answers the main thread's question ("The mode, for
// the main thread").

typedef int32_t (*PeekMessageFn)(void *msg, void *hwnd, uint32_t first, uint32_t last, uint32_t flags);
typedef int32_t (*GetMessageFn)(void *msg, void *hwnd, uint32_t first, uint32_t last);
static PeekMessageFn gPeekMessage;
static GetMessageFn gGetMessage;

static void answerModeIfWanted(void) {
    if (atomic_exchange(&gModeWanted, NO)) noteModeFromWin32u();
}

static int32_t peekMessageAnsweringMode(void *msg, void *hwnd, uint32_t first, uint32_t last, uint32_t flags) {
    answerModeIfWanted();
    return gPeekMessage(msg, hwnd, first, last, flags);
}

static int32_t getMessageAnsweringMode(void *msg, void *hwnd, uint32_t first, uint32_t last) {
    answerModeIfWanted();
    return gGetMessage(msg, hwnd, first, last);
}

/// Whether either entry was replaced.
static BOOL answerModeFromMessageLoop(void) {
    void *peek = NULL, *get = NULL;
    void **peekSlot = win32uSyscallSlot("NtUserPeekMessage", &peek);
    void **getSlot = win32uSyscallSlot("NtUserGetMessage", &get);
    // Set before the table points at the wrappers, which call them.
    gPeekMessage = (PeekMessageFn)peek;
    gGetMessage = (GetMessageFn)get;
    if (!peekSlot || !replaceImageSlot(peekSlot, (void *)peekMessageAnsweringMode)) gPeekMessage = NULL;
    if (!getSlot || !replaceImageSlot(getSlot, (void *)getMessageAnsweringMode)) gGetMessage = NULL;
    return gPeekMessage || gGetMessage;
}

#endif

// MARK: - WineWindow
//
// Wine scales a window up to cover the whole display only when it exactly
// covers the emulated mode's screen (win32u's map_window_rects_virt_to_raw).
// A game creates its window at the mode's size before switching to it -- an
// 800x600 window at (0,0) of a 1512x945 display -- and AppKit pushes a
// window at the top of the display down below the menu bar. Wine takes the
// new position, the game keeps it, and after the switch its window starts a
// little below the emulated screen's top, so Wine scales it as an ordinary
// window and it covers neither the display nor the menu bar. A game's
// borderless window is left where Wine put it instead; windows with a title
// bar are still kept clear of the menu bar.

static IMP gWineConstrainFrameRect;

static NSRect unconstrainedBorderless(NSWindow *self, SEL _cmd, NSRect frame, NSScreen *screen) {
    if (!(self.styleMask & NSWindowStyleMaskTitled)) return frame;
    return ((NSRect (*)(id, SEL, NSRect, NSScreen *))gWineConstrainFrameRect)(self, _cmd, frame, screen);
}

// MARK: - A GDI picture scaled up
//
// A program that draws with GDI (a Director projector, Bioscopia's) is scaled
// up by win32u itself, and our Wine builds' Mac driver puts the picture where
// the mouse is mapped, with black bars beside it (`gdi-scaled-centred`). Its
// window then has no subview to show it's a picture rather than a window of
// the program's own, so native fullscreen asks here: a borderless window
// counted by Wine as covering the screen (or in a Space), with no subview at
// all (an OpenGL or Metal one is Direct3D's), while the game's mode is
// smaller than the display.

@interface NSWindow (WineWindowMethods)
- (BOOL)isFullscreen;
@end

static BOOL gArmed = NO;

int windowShowsScaledPicture(NSWindow *window) {
    if (!gArmed || !window) return NO;
    if (window.styleMask & NSWindowStyleMaskTitled) return NO;
    BOOL inSpace = (window.styleMask & NSWindowStyleMaskFullScreen) != 0;
    BOOL coversScreen = [window respondsToSelector:@selector(isFullscreen)] && [(id)window isFullscreen];
    if (!inSpace && !coversScreen) return NO;
    if (!window.contentView || window.contentView.subviews.count != 0) return NO;
    CGSize mode, display = wineMainDisplaySize();
    if (!knownModeSize(&mode) || mode.width < 1 || mode.height < 1) return NO;
    return mode.width < display.width || mode.height < display.height;
}

NSRect helperGamePicture(NSWindow *window) {
    NSSize size = window.frame.size;
    NSRect whole = NSMakeRect(0, 0, size.width, size.height);
    // Only a window covering the screen has its picture scaled to fit it; a
    // window of the game's own is its picture.
    BOOL inSpace = (window.styleMask & NSWindowStyleMaskFullScreen) != 0;
    BOOL coversScreen = window.screen && NSEqualRects(window.frame, window.screen.frame);
    CGSize mode;
    if ((!inSpace && !coversScreen) || !knownModeSize(&mode) || mode.width < 1 || mode.height < 1) return whole;
    CGFloat scale = fmin(size.width / mode.width, size.height / mode.height);
    CGFloat width = mode.width * scale, height = mode.height * scale;
    return NSMakeRect((size.width - width) / 2, (size.height - height) / 2, width, height);
}

// ## Wine's hold on the pointer, after the window changes shape
//
// Wine's Mac driver holds the pointer in a window (WineConfinementClipCursor-
// Handler) by intersecting the clip rect with the window's frame once, when it
// starts clipping, and giving the window that as its mouse confinement rect.
// It never works it out again while the clip rect stays the same: the
// controller's -startClippingCursor: returns early for an equal rect, and
// Wine assumes a clipping window can't change shape (it even locks windows in
// place then, CursorClippingLocksWindows). With an emulated mode a game's
// window does change shape while it clips: it makes its window the mode's size
// (800x600 at the top left of the display) and switches mode, win32u then
// clips the cursor to that window, which now covers the emulated screen, and
// only after that does Wine map the window up to the display. When the clip
// lands first the pointer stays held in the old 800x600 frame, the top left of
// the screen, for good: coming back to the game asks for the same rect again,
// without the clip having stopped while the game was in the background (see
// "In the background"). Warnings at Waverly Academy did so on a loaded Mac
// (2026-11-13); on an idle one the window grew first. So when a window Wine is
// holding the pointer in changes frame, its handler starts clipping again with
// the rect it already has, working the confinement out for the frame the
// window has now.

@interface NSWindow (EmulatedModeConfinement)
- (NSRect)mouseConfinementRect;
@end

static void reclipForWindowFrame(NSWindow *window) {
    Class controllerClass = NSClassFromString(@"WineApplicationController");
    if (!controllerClass || ![controllerClass respondsToSelector:NSSelectorFromString(@"sharedController")]) return;
    id controller = ((id (*)(id, SEL))objc_msgSend)(controllerClass, NSSelectorFromString(@"sharedController"));
    Ivar handlerIvar = class_getInstanceVariable(controllerClass, "clipCursorHandler");
    if (!controller || !handlerIvar) return;
    id handler = object_getIvar(controller, handlerIvar);
    if (!handler || ![handler isKindOfClass:NSClassFromString(@"WineConfinementClipCursorHandler")]) return;
    Ivar clippingIvar = class_getInstanceVariable([handler class], "clippingCursor");
    Ivar windowNumberIvar = class_getInstanceVariable([handler class], "clippingWindowNumber");
    if (!clippingIvar || !windowNumberIvar) return;
    BOOL clipping = *(BOOL *)((uint8_t *)(__bridge void *)handler + ivar_getOffset(clippingIvar));
    NSInteger number = *(NSInteger *)((uint8_t *)(__bridge void *)handler + ivar_getOffset(windowNumberIvar));
    if (!clipping || number != window.windowNumber) return;

    NSValue *clip = [handler valueForKey:@"cursorClipRect"];
    if (!clip) return;
    CGRect rect = NSRectToCGRect(clip.rectValue);
    NSRect before = window.mouseConfinementRect;
    if (!((BOOL (*)(id, SEL, CGRect))objc_msgSend)(handler, NSSelectorFromString(@"startClippingCursor:"), rect)) {
        helperReport("EmulatedMode", "warning", "couldn't hold the pointer in the game's window again after it changed shape");
        return;
    }
    NSRect after = window.mouseConfinementRect;
    if (!NSEqualRects(before, after)) {
        helperReport("EmulatedMode", "notice",
                     "the pointer was held in %.0fx%.0f at %.0f,%.0f of the game's window; now %.0fx%.0f at %.0f,%.0f, "
                     "as the window has changed shape",
                     before.size.width, before.size.height, before.origin.x, before.origin.y,
                     after.size.width, after.size.height, after.origin.x, after.origin.y);
    }
}

static void reclipWhenWindowsChangeShape(void) {
    Class wineWindow = NSClassFromString(@"WineWindow");
    if (!wineWindow || ![NSWindow instancesRespondToSelector:@selector(mouseConfinementRect)]) {
        helperReport("EmulatedMode", "warning", "no -mouseConfinementRect to check; the pointer may stay held in the "
                     "game's window as it was before the mode switch");
        return;
    }
    void (^check)(NSNotification *) = ^(NSNotification *note) {
        NSWindow *window = note.object;
        if (![window isKindOfClass:wineWindow]) return;
        reclipForWindowFrame(window);
    };
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:NSWindowDidResizeNotification object:nil queue:nil usingBlock:check];
    [center addObserverForName:NSWindowDidMoveNotification object:nil queue:nil usingBlock:check];
}

__attribute__((constructor))
static void emulatedModeScalingInit(void) {
    gLog = os_log_create("com.secondchance.gamewrapper", "EmulatedMode");
    if (!processRunsExeNamedBy("EMULATED_MODE_SCALING_EXE")) return;

#if defined(__x86_64__)
    gEnumDisplaySettings = (EnumDisplaySettingsFn)dlsym(RTLD_DEFAULT, "NtUserEnumDisplaySettings");
    if (!gEnumDisplaySettings) {
        helperReport("EmulatedMode", "warning", "win32u's NtUserEnumDisplaySettings not found; an emulated mode isn't known to the helpers");
        return;
    }
#endif
    Class wineWindow = NSClassFromString(@"WineWindow");
    Method constrain = class_getInstanceMethod(wineWindow, @selector(constrainFrameRect:toScreen:));
    if (constrain) {
        gWineConstrainFrameRect = replaceOwnMethod(wineWindow, @selector(constrainFrameRect:toScreen:), (IMP)unconstrainedBorderless);
    } else {
        helperReport("EmulatedMode", "warning", "no -[WineWindow constrainFrameRect:toScreen:]; a game's window may start below the menu bar");
    }
#if defined(__x86_64__)
    if (!keepPictureInBackground()) {
        helperReport("EmulatedMode", "warning", "win32u's syscall table not as expected; "
                     "a game switched away from may come back with its picture misplaced");
    }
    if (!answerModeFromMessageLoop()) {
        helperReport("EmulatedMode", "warning", "win32u's NtUserPeekMessage and NtUserGetMessage not found; "
                     "a GDI program's scaled picture may not be taken into fullscreen");
    }
#endif
    reclipWhenWindowsChangeShape();
    gArmed = YES;
    helperReport("EmulatedMode", "notice", "armed in %s", getenv("EMULATED_MODE_SCALING_EXE"));
}
