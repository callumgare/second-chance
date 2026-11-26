//
//  helper_common.h
//  What the in-process helpers share: recognising the game's process,
//  reporting how they got on, and (in helper_common.m) the code more than one
//  runs.
//
//  ## Recognising the game's process
//
//  Wine's Mac driver is loaded by every Wine process (explorer.exe, services,
//  the game, ...), so each helper arms only in the process running the .exe
//  its variable names. Wine identifies that process in one of two ways,
//  depending on the build:
//
//  - Older Wine started each Windows program through a copy of its loader
//    named after the .exe, so the Mach-O executable itself is `Game.exe`.
//  - Wine 10 runs every program from the one `bin/wine` binary and instead
//    rewrites the process's arguments in place, so argv[0] -- as the kernel
//    reports it, and `ps` shows -- is the Windows path,
//    `C:\Program Files (x86)\...\Game.exe`.
//
//  Either matches. The argv check reads the arguments back from the kernel
//  (KERN_PROCARGS2) rather than through _NSGetArgv(), so it sees exactly what
//  Wine left there, and takes the last component after either separator.
//

//  ## Reporting
//
//  helperReport() prints one status line to stderr, which Wine passes on to
//  whatever started the game -- the wrapp's own pipe, or Steam's -- so the
//  line lands in the wrapp's log. The wrapp (InProcessHelperReport.swift)
//  watches for these lines and says when a helper it armed never reported
//  arming: the helpers' failure mode is otherwise silence. Only the few lines
//  that say how a helper got on go here; the step-by-step detail stays in
//  os_log and IN_PROCESS_HELPERS_LOG. The format is a contract with
//  InProcessHelperReport and SubprocessLineClassifier:
//
//      second-chance-helper[<helper>] <notice|warning|error>: <message>
//
//  A game Wine starts with no output of the wrapp's to write to -- an owned
//  Big Fish game, which Big Fish's DRM service starts -- also appends each
//  line to the file SECOND_CHANCE_HELPER_REPORTS names, which the wrapp
//  reads instead (HelperReportFile.swift).
//

#ifndef HELPER_COMMON_H
#define HELPER_COMMON_H

#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>

#include <mach-o/dyld.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/sysctl.h>
#include <sys/syslimits.h>
#include <unistd.h>

/// The part of `path` after its last '/' or '\'.
static inline const char *processIdentityBasename(const char *path) {
    const char *name = path;
    for (const char *c = path; *c; c++) {
        if (*c == '/' || *c == '\\') name = c + 1;
    }
    return name;
}

/// Whether this process's Mach-O executable is named `wanted` (older Wine).
static inline int processExecutableIs(const char *wanted) {
    char path[PATH_MAX] = {0};
    uint32_t size = sizeof(path);
    if (_NSGetExecutablePath(path, &size) != 0) return 0;
    return strcasecmp(processIdentityBasename(path), wanted) == 0;
}

/// Whether this process's argv[0], as the kernel reports it, names `wanted`
/// (Wine 10). Layout of KERN_PROCARGS2: argc, the exec path, NUL padding,
/// then argv[0].
static inline int processArgv0Is(const char *wanted) {
    int mib[3] = { CTL_KERN, KERN_PROCARGS2, getpid() };
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size <= sizeof(int)) return 0;
    char *buffer = malloc(size);
    if (!buffer) return 0;
    int matches = 0;
    if (sysctl(mib, 3, buffer, &size, NULL, 0) == 0 && size > sizeof(int)) {
        char *end = buffer + size;
        char *p = buffer + sizeof(int);
        while (p < end && *p) p++;   // the exec path
        while (p < end && !*p) p++;  // its padding
        if (p < end && memchr(p, '\0', end - p)) {
            matches = strcasecmp(processIdentityBasename(p), wanted) == 0;
        }
    }
    free(buffer);
    return matches;
}

/// Whether this process runs the .exe that `variable` names. Unset or empty
/// means no process does -- what the off switches rely on.
static inline int processRunsExeNamedBy(const char *variable) {
    const char *wanted = getenv(variable);
    if (!wanted || !*wanted) return 0;
    return processExecutableIs(wanted) || processArgv0Is(wanted);
}

/// Print one status line to stderr in the format above.
__attribute__((format(printf, 3, 4)))
static inline void helperReport(const char *helper, const char *level, const char *format, ...) {
    char message[1024];
    va_list args;
    va_start(args, format);
    vsnprintf(message, sizeof(message), format, args);
    va_end(args);
    // One write, so lines from the game's threads don't interleave.
    char line[1200];
    int length = snprintf(line, sizeof(line), "second-chance-helper[%s] %s: %s\n", helper, level, message);
    if (length > (int)sizeof(line) - 1) length = (int)sizeof(line) - 1;
    if (length <= 0) return;
    write(STDERR_FILENO, line, (size_t)length);
    const char *reports = getenv("SECOND_CHANCE_HELPER_REPORTS");
    if (reports && *reports) {
        // O_APPEND keeps each line whole, whichever process writes it.
        int fd = open(reports, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0644);
        if (fd >= 0) {
            write(fd, line, (size_t)length);
            close(fd);
        }
    }
}

// ## Cursor lock, for puppet control
//
// cursor_lock.m's outcome and Wine's cursor state, which puppet_control.m
// reports in its `state` reply so WrappPuppeteer can tell whether its first
// click was the one that locked the cursor -- that is, swallowed.

/// What the cursor lock helper is doing: "off" (not armed in this process),
/// "waiting" (for the window, or for a middle click to take), "locked", or
/// "not-locked" (it gave up, as it does in a game that isn't cnc-ddraw's).
const char *cursorLockStatus(void);

/// Whether cnc-ddraw holds the cursor right now: Wine has it clipped and
/// hidden. Main thread only.
int cursorLockHeld(void);

/// Whether the game confines the pointer but Wine is holding off, as the
/// game's window isn't fullscreen or the pointer is at the menu bar
/// (fullscreen_cursor_clip.m). Where Wine's clipping is read.
int fullscreenCursorClipHeldOff(void);

// ## Moving into a fullscreen Space
//
// native_fullscreen.m watches AppKit's fullscreen transition notifications
// for every window in the process, whichever helper is armed. A window part
// way into its fullscreen Space can't be relied on: a ScreenCaptureKit capture
// taken then can fail as though Screen Recording were denied and leave the
// window out of the process's capturable windows from then on, and the
// window's frame is still changing.

@class NSWindow;

/// Start watching, if nothing has yet. Safe to call more than once and from
/// any thread; the helpers that rely on the one below call it as they arm.
void watchFullscreenTransitions(void);

/// Whether `window` is moving into a fullscreen Space: AppKit said it will
/// enter, hasn't yet said it did, and the window is still marked fullscreen
/// (an entry that fails takes the mark away, with no notification). Main
/// thread only.
int windowIsEnteringFullscreen(NSWindow *window);

/// Whether native fullscreen is done with this process's windows: it isn't
/// armed here, or the window it moved has finished entering its Space (and no
/// other is on its way), or it gave up. Before then a ScreenCaptureKit capture
/// can wedge, even one finished just before the move begins. Main thread only.
int nativeFullscreenSettled(void);
/// Seconds until native fullscreen, still looking for a window to put in a
/// Space, gives up and so is settled; 0 otherwise. Main thread only.
int nativeFullscreenSecondsToGiveUp(void);

// ## Shared code (helper_common.m)

#include <mach-o/loader.h>
#include <objc/objc.h>
#include <os/log.h>

/// Log one line of a helper's detail: to `log` (os_log, as "[<tag>] ..."),
/// when it isn't NULL, and to the file IN_PROCESS_HELPERS_LOG names, when
/// set, as "pid=<pid> exe=<executable> <tag> | ...". Any thread.
__attribute__((format(printf, 3, 4)))
void helperDebugLog(os_log_t log, const char *tag, const char *format, ...);

/// Seconds on a clock that only goes forward, for timing waits.
double helperNowSeconds(void);

/// Whether the Wine this runs in has `name` (one of its module.yaml's
/// `has:`), as the wrapp passes it in WINE_ENGINE_HAS, comma-separated: a
/// helper, or part of one, whose fix Wine has stands down. NO when unset.
BOOL helperEngineHas(const char *name);

/// Run `block` on the main thread and wait up to `timeoutSeconds` for its
/// result. AppKit and Wine's controller are main-thread only, and Wine gives
/// that thread to a CFRunLoop that drains queued blocks (native_fullscreen.m).
/// NO on timeout. Not from the main thread itself.
BOOL helperOnMainThread(double timeoutSeconds, BOOL (^block)(void));

/// The loaded library whose file is named `name` ("win32u.so",
/// "winemac.so"), or NULL; `slide` and `path`, when given, get its slide and
/// path.
const struct mach_header_64 *loadedImageNamed(const char *name, intptr_t *slide, const char **path);

/// The one pointer to `function` in `image`'s data (its system call table,
/// say), leaving out what it imports, or NULL when there's none or more than
/// one: a pointer found twice can't be told from data that happens to match.
void **imageSlotHolding(const struct mach_header_64 *image, intptr_t slide, void *function);

/// Point `slot` at `replacement`, making its page writable first. NO if it
/// can't be.
BOOL replaceImageSlot(void **slot, void *replacement);

/// Call `lost` when one of this process's windows loses key to another app's
/// window, and `regained` (may be nil) when, with the app still active, one
/// of its windows has key again. Leaving the app and coming back isn't
/// reported as regained: the helpers' NSApplication observers see that. Both
/// are called on the main thread; call this from any thread.
void watchKeyLostToAnotherApp(void (^lost)(NSWindow *window), void (^regained)(NSWindow *window));

// ## Whether a DirectDraw game asked for fullscreen (ddraw_mode_watch.m)

/// Start watching for the game setting a display mode through cnc-ddraw, if
/// nothing has yet. Whether it's watching: 0 when win32u isn't as expected.
int installDdrawModeWatch(void);

/// The game's display mode request through cnc-ddraw: 0 while it has none
/// (it never set a mode, or DirectDraw has let go of its window since), else
/// a number that grows with each new one. Any thread.
unsigned long ddrawModeRequest(void);

// ## The display Wine sees
//
// display_below_notch.m may show Wine less of the main display than there
// is; emulated_mode_scaling.m needs the size Wine scales the game up to.

#include <CoreGraphics/CoreGraphics.h>

/// The main display's size in points as Wine's Mac driver sees it: below the
/// notch when display_below_notch.m is showing it that, else the whole display.
CGSize wineMainDisplaySize(void);

// ## A program's picture scaled up by win32u (emulated_mode_scaling.m)

/// Whether `window` shows a program's GDI picture that win32u has scaled up
/// from an emulated display mode: it has no title bar and no OpenGL or Metal
/// view, Wine counts it as covering the screen (or it's in a fullscreen
/// Space), and its one subview, the client view where the picture belongs,
/// is off its top left; or, on a Wine whose Mac driver centres the picture
/// itself (`has: gdi-scaled-centred`), it has no subview at all while the
/// game's mode is smaller than the display. Native fullscreen takes such a window into a Space,
/// as it does a Direct3D game's. Main thread only; 0 in a process where
/// emulated_mode_scaling.m isn't armed.
int windowShowsScaledPicture(NSWindow *window);

/// Where the game's picture is in `window`, in points from its top left: in
/// a window covering the screen, the game's display mode fitted to it and
/// centred, as mode scaling and Wine draw it; otherwise, or while the mode
/// isn't known (emulated_mode_scaling.m unarmed), the whole window. The
/// input recorder writes clicks as a share of it and puppet control's
/// `state` says it, so a recording replays on a screen of another shape.
/// Main thread only.
NSRect helperGamePicture(NSWindow *window);

// ## Such a picture in a window of its own (scaled_picture_window.m)
//
// Out of its Space at the player's asking, a window that shows a scaled GDI
// picture is shown smaller, with a title bar, while Wine and the program go
// on seeing it cover the screen. Main thread only, but
// scaledPictureWindowMouseLocation.

/// Show `window`, just taken out of its Space by the player, smaller with a
/// title bar. 0 if it isn't (it's already so, or Wine isn't as expected).
int scaledPictureWindowBegin(NSWindow *window);

/// Put `window` back as Wine has it, covering the screen, before it goes
/// back into a Space.
void scaledPictureWindowEnd(NSWindow *window);

/// Whether `window` is shown smaller so.
int windowIsScaledPictureWindow(NSWindow *window);

/// In a Space, cover the screen beside `picture` (screen coordinates) with
/// windows of the helper's own, so the pointer leaves Wine's window there;
/// out of one, or while it moves, take them away.
void scaledPictureBarsShow(NSWindow *window, NSRect picture);

/// Take those windows away.
void scaledPictureBarsRemove(NSWindow *window);

/// The content view's bounds as Wine and the program see them: the whole
/// screen's while the window is shown smaller, else its own.
NSRect scaledPictureWindowTrueBounds(NSWindow *window);

/// Where the picture emulated_mode_scaling.m shows is, on the emulated
/// screen, in the content view's coordinates as Wine has them.
void scaledPictureWindowNoteShown(NSWindow *window, NSRect shown);

/// The pointer Wine reads (+[NSEvent mouseLocation], AppKit's coordinates)
/// moved from the smaller window to where it points on the screen Wine sees;
/// as it is when no window is shown smaller. Any thread.
NSPoint scaledPictureWindowMouseLocation(NSPoint location);

/// Whether virtual_pointer.m wraps +[NSEvent mouseLocation] for winemac.so,
/// passing what it gives through scaledPictureWindowMouseLocation.
int virtualPointerWrapsMouseLocation(void);

// ## Redirecting what winemac.so imports
//
// display_below_notch.m and virtual_pointer.m both wrap winemac.so's
// CGEventGetLocation and CGWarpMouseCursorPosition, by rewriting its import
// pointers (__got, or __la_symbol_ptr in a build for macOS before 12). virtual_pointer.m's constructor runs after display_below_notch.m's
// (it is linked later), so it wraps whatever is there: below-notch's wrapper
// when that's in, else the function itself.

#include <mach-o/loader.h>

/// Point `image`'s imported address of `original` at `replacement`. An
/// image's imports are bound before this dylib's constructors run (dyld binds
/// a whole batch of images before running any initializer), so the entries
/// already hold the real addresses, except lazy pointers (a build for a
/// macOS before 12), which are found by their symbol's name until their
/// first call binds them. Returns how many entries it replaced.
int replaceImageImport(const struct mach_header_64 *image, void *original, void *replacement);

/// How many of `image`'s import entries `replaceImageImport` would replace.
int imageImports(const struct mach_header_64 *image, void *original);

/// Point every import of `symbol` ("_SDL_RenderPresent", with its leading
/// underscore) the main executable has at `replacement`, found by name
/// through its indirect symbol table, so an import still bound lazily (a
/// stub until its first call) is found too (virtual_pointer.m). Returns how
/// many it replaced.
int rebindMainImport(const char *symbol, void *replacement);

/// The user data (kCGEventSourceUserData) puppet_control.m marks its mouse
/// events with, so virtual_pointer.m can tell them from the moves AppKit
/// makes up itself, which also carry this process's id.
#define kPuppetEventTag 0x5C1C4C3D

/// Puppet control's aim, in global display coordinates from the top left:
/// virtual_pointer.m moves its pointer there when it's armed and the real
/// pointer is stuck (ScummVM reads no event's location for it to see).
void virtualPointerNotePuppetMove(CGPoint point);

/// What winemac.so's import of `original` points at now: display_below_notch.m's
/// wrapper once its replacements are in, else `original` itself.
void *belowNotchWinemacImport(void *original);

// ## Replacing one of Wine's methods
//
// class_getInstanceMethod also finds a method a class only inherits, and
// method_setImplementation on that changes the superclass's: if a Wine class
// stopped overriding, say, -constrainFrameRect:toScreen:, replacing "its"
// method would change NSWindow's, for every window in the process. So the
// class is given its own copy of an inherited method first (calling the
// superclass's, as before), and only that copy is replaced.

#ifdef __OBJC__
#include <objc/runtime.h>
#import <AppKit/AppKit.h>

/// Whether `cls` itself defines `selector`, rather than inheriting it.
static inline int classDefinesMethod(Class cls, SEL selector) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    int found = 0;
    for (unsigned int i = 0; i < count && !found; i++) {
        found = method_getName(methods[i]) == selector;
    }
    free(methods);
    return found;
}

/// Replace `cls`'s own `selector` with `replacement`, and return what it
/// did before (to call on), or NULL if `cls` has no such method at all.
static inline IMP replaceOwnMethod(Class cls, SEL selector, IMP replacement) {
    if (!cls) return NULL;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return NULL;
    if (!classDefinesMethod(cls, selector)) {
        class_addMethod(cls, selector, method_getImplementation(method), method_getTypeEncoding(method));
        method = class_getInstanceMethod(cls, selector);
    }
    return method_setImplementation(method, replacement);
}

// ## The game's sound (audio_levels.m)

/// Listen for `seconds`, then the reply to puppet control's `audio`: `ok
/// <silent|sound|clipping> windows=<n> ...` and a `level t= peak= rms=` line
/// each 0.1 s window, or `error ...` where the measure isn't armed.
NSString *audioLevelsListen(double seconds);

// ## Keys by name (key_names.m)

/// A key's virtual keycode (US layout), and whether shift types it, from its
/// name (`escape`, `f12`, `left`, `space`, ...) or the character it types;
/// -1 when it has none.
int helperKeyCode(NSString *name, BOOL *shift);

/// The characters a key types, for its event: Wine reads the keycode for the
/// key's state but the characters for what it types, and a game reading
/// typed keys (Icy Tower's menus) misses a key without them.
NSString *helperKeyCharacters(NSString *name, int code);

/// A key's name from its virtual keycode, as helperKeyCode reads it; nil for
/// a key without one.
NSString *helperKeyName(int code);

/// The modifier keys, in the order they go down (and the reverse up): each
/// one's flag and its keycode, sent as a flags-changed event, which is how
/// Wine learns of it.
typedef struct {
    NSEventModifierFlags flag;
    unsigned short code;
} HelperModifierKey;
extern const HelperModifierKey helperModifierKeys[4];

/// One step of a key sequence: a key, the modifiers held with it (shift
/// included when the key's character needs it), whether it's pressed or
/// held, repeating as a held Mac key does, and how long from the step
/// before's release to its press.
typedef struct {
    char name[16];            // the key's name, for its characters (helperKeyCharacters)
    unsigned short code;      // its keycode
    NSEventModifierFlags flags;
    int holdMilliseconds;     // 0: pressed; otherwise held this long
    int waitMilliseconds;     // from the step before's release (0 for the first)
} HelperKeyStep;

/// A key sequence's canonical form -- presses separated by waits, `<press>
/// wait=<ms>ms <press> ...`, each press `[<mod>+...]<key>[:hold=<ms>ms]`
/// (docs/wine-in-process-helpers.md#the-canonical-key-sequence) -- read into
/// HelperKeySteps, packed in the data, each with the wait before it; nil,
/// saying why in `error`, for anything else, a press without a wait before
/// it included. People's notation is checked and made canonical, with each
/// presser's usual gap spelled out, in Swift (KeySequence) before a helper
/// sees it.
NSData *helperKeySteps(NSString *canonical, NSString **error);

// ## A screen another process shows (basilisk_display.m)

/// A game whose screen is shown in a window of another process's: Basilisk
/// II's Mac, drawn in the wrapp's window. Puppet control acts on this rather
/// than on the process's own windows when it's set, in the screen's pixels
/// (a capture's scale is 1).
typedef struct {
    /// The screen's size in pixels; NO before there's a screen.
    BOOL (*size)(int *width, int *height);
    /// The screen as the window shows it, or NULL before there's one.
    CGImageRef (*copyPicture)(void);
    /// The pointer moved to a pixel of the screen.
    void (*mouseMoved)(int x, int y);
    /// A mouse button (0 the main one) down or up.
    void (*button)(int button, BOOL down);
    /// A key, by its virtual keycode, down or up.
    void (*key)(int virtualKeyCode, BOOL down);
    /// The showing window: fullscreen, key, its app active, its size in points.
    void (*windowState)(BOOL *fullscreen, BOOL *key, BOOL *active, double *width, double *height);
    /// The showing window made key and its app active.
    void (*focus)(void);
    /// Activation handed to the app with this pid by the showing app.
    void (*yield)(pid_t pid);
    /// The showing app's pid, for `hello`'s `shownby`; NULL: the parent,
    /// which started this process (Basilisk II). A Wine process's parent
    /// is launchd, so the wine host screen says.
    pid_t (*shownBy)(void);
    /// The showing app asked to quit, as its Quit menu item does; NULL:
    /// this process's own Quit (Basilisk II).
    void (*quit)(void);
    /// Whether the showing window is in a fullscreen Space (rather than
    /// covering the screen), whether the program holds the pointer, and how
    /// getting it to went (cursor lock's words); NULL: neither is known
    /// (Basilisk II), taken as fullscreen meaning a Space and the pointer free.
    void (*details)(BOOL *native, BOOL *pointerHeld, const char **grab);
    /// Puppet control's `pointer` reply, the showing app's own; NULL: it
    /// doesn't hold the pointer itself (Basilisk II).
    NSString *(*pointer)(void);
} HelperRemoteScreen;

/// Set when this process's screen is shown by another (basilisk_display.m,
/// wine_host_screen.m).
extern const HelperRemoteScreen *helperRemoteScreen;
#endif

#endif
