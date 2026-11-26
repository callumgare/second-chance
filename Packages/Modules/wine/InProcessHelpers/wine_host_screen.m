//
//  wine_host_screen.m
//  Puppet control for a Wine program whose windows the wrapp shows as its
//  own (the app-embedded Mac driver, docs/wine.md): the program has no
//  window of its own to capture or post to, so puppet control acts on the
//  wrapp's window through helperRemoteScreen, as it does for Basilisk II's
//  Mac. Each call asks the wrapp, on the Unix socket WINE_HOST_PUPPET names
//  (WineHostPuppet in the wrapp), one line each way:
//
//    size <pid>                 -> ok <w> <h>     the window's content, in points
//    picture <pid> <path>       -> ok             written as a PNG, at one pixel a point
//    mouse <pid> <x> <y>        -> ok             the program's pointer there
//    button <pid> <b> <0|1>     -> ok
//    key <pid> <code> <0|1>     -> ok             a Mac virtual keycode
//    state <pid>                -> ok <fullscreen> <key> <active> <w> <h> <in a Space>
//                                  <game holds the pointer> <grab: 0 off, 1 waiting, 2 locked, 3 not locked>
//    pointer <pid>              -> ok held=… (puppet control's `pointer`, WineWindowHost.pointerReport)
//    focus <pid>                -> ok
//    yield <pid> <to>           -> ok
//    quit <pid>                 -> ok             the wrapp's Quit, as its menu's
//
//  Points in the window are the screen's pixels here, at scale 1, as a
//  remote screen's are. Armed whenever WINE_HOST_PUPPET is set, which the
//  wrapp sets only when it shows the windows and WrappPuppeteer started it.

#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#import <sys/socket.h>
#import <sys/un.h>
#import <unistd.h>
#import "helper_common.h"

static const char *kHelper = "WineHostScreen";
static const HelperRemoteScreen kHostScreen;
static char gSocketPath[104];
static pid_t gWrapp;

/// One request and its reply's first line; nil when the wrapp didn't answer.
static NSString *ask(NSString *request) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return nil;
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    strlcpy(address.sun_path, gSocketPath, sizeof address.sun_path);
    if (connect(fd, (struct sockaddr *)&address, sizeof address) != 0) {
        close(fd);
        return nil;
    }
    struct timeval timeout = { .tv_sec = 30 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
    NSData *line = [[request stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    if (write(fd, line.bytes, line.length) != (ssize_t)line.length) {
        close(fd);
        return nil;
    }
    char buffer[512];
    ssize_t total = 0, count;
    while (total < (ssize_t)sizeof buffer - 1 && (count = read(fd, buffer + total, sizeof buffer - 1 - (size_t)total)) > 0) {
        total += count;
        if (memchr(buffer, '\n', (size_t)total)) break;
    }
    close(fd);
    if (total <= 0) return nil;
    buffer[total] = 0;
    NSString *reply = [[NSString stringWithUTF8String:buffer] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [reply hasPrefix:@"ok"] ? reply : nil;
}

/// The numbers after `ok`.
static NSArray<NSString *> *numbers(NSString *reply) {
    NSArray<NSString *> *words = [reply componentsSeparatedByString:@" "];
    return words.count > 1 ? [words subarrayWithRange:NSMakeRange(1, words.count - 1)] : @[];
}

/// Whether this process shows a window of its own on screen: Wine's own,
/// as when the driver didn't reach the wrapp (no host answered) or the
/// prefix's HostWindows doesn't name this program.
static BOOL ownWindowShown(void) {
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
    if (!list) return NO;
    BOOL found = NO;
    for (NSDictionary *window in (__bridge NSArray *)list) {
        if ([window[(__bridge NSString *)kCGWindowOwnerPID] intValue] == getpid() &&
            [window[(__bridge NSString *)kCGWindowLayer] intValue] == 0) { found = YES; break; }
    }
    CFRelease(list);
    return found;
}

static BOOL hostSize(int *width, int *height) {
    NSArray<NSString *> *values = numbers(ask([NSString stringWithFormat:@"size %d", getpid()]) ?: @"");
    // The wrapp has no window of ours while Wine shows one itself: puppet
    // control goes back to the process's own windows, as without a host.
    if (values.count < 2 && helperRemoteScreen == &kHostScreen && ownWindowShown()) {
        helperRemoteScreen = NULL;
        helperReport(kHelper, "notice", "the game's windows are Wine's own after all: puppet control drives them");
        return NO;
    }
    if (values.count < 2) return NO;
    *width = values[0].intValue;
    *height = values[1].intValue;
    return *width > 0 && *height > 0;
}

static CGImageRef hostCopyPicture(void) {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"wine-host-picture-%d-%@.png", getpid(), NSUUID.UUID.UUIDString]];
    if (!ask([NSString stringWithFormat:@"picture %d %@", getpid(), path])) return NULL;
    // Decoded now: an image source reads lazily, and the file goes next.
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    NSDictionary *now = @{(__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES};
    CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)now) : NULL;
    if (source) CFRelease(source);
    unlink(path.fileSystemRepresentation);
    return image;
}

static void hostMouseMoved(int x, int y) { ask([NSString stringWithFormat:@"mouse %d %d %d", getpid(), x, y]); }
static void hostButton(int button, BOOL down) { ask([NSString stringWithFormat:@"button %d %d %d", getpid(), button, down ? 1 : 0]); }
static void hostKey(int code, BOOL down) { ask([NSString stringWithFormat:@"key %d %d %d", getpid(), code, down ? 1 : 0]); }

static void hostWindowState(BOOL *fullscreen, BOOL *key, BOOL *active, double *width, double *height) {
    NSArray<NSString *> *values = numbers(ask([NSString stringWithFormat:@"state %d", getpid()]) ?: @"");
    *fullscreen = values.count > 0 && values[0].intValue != 0;
    *key = values.count > 1 && values[1].intValue != 0;
    *active = values.count > 2 && values[2].intValue != 0;
    *width = values.count > 3 ? values[3].doubleValue : 0;
    *height = values.count > 4 ? values[4].doubleValue : 0;
}

static const char *const kGrabStatus[] = {"off", "waiting", "locked", "not-locked"};

/// Whether the window is in a Space, whether the game holds the pointer
/// and how the wrapp's getting it to went (its cursor lock, done by the host).
static void hostDetails(BOOL *native, BOOL *pointerHeld, const char **grab) {
    NSArray<NSString *> *values = numbers(ask([NSString stringWithFormat:@"state %d", getpid()]) ?: @"");
    *native = values.count > 5 && values[5].intValue != 0;
    *pointerHeld = values.count > 6 && values[6].intValue != 0;
    int status = values.count > 7 ? values[7].intValue : 0;
    *grab = kGrabStatus[status >= 0 && status < 4 ? status : 0];
}

static NSString *hostPointer(void) {
    return ask([NSString stringWithFormat:@"pointer %d", getpid()]) ?: @"error the wrapp didn't answer";
}

static void hostFocus(void) { ask([NSString stringWithFormat:@"focus %d", getpid()]); }
static void hostYield(pid_t pid) { ask([NSString stringWithFormat:@"yield %d %d", getpid(), pid]); }
static pid_t hostShownBy(void) { return gWrapp; }
static void hostQuit(void) { ask([NSString stringWithFormat:@"quit %d", getpid()]); }

static const HelperRemoteScreen kHostScreen = {
    .size = hostSize,
    .copyPicture = hostCopyPicture,
    .mouseMoved = hostMouseMoved,
    .button = hostButton,
    .key = hostKey,
    .windowState = hostWindowState,
    .focus = hostFocus,
    .yield = hostYield,
    .shownBy = hostShownBy,
    .quit = hostQuit,
    .details = hostDetails,
    .pointer = hostPointer,
};

__attribute__((constructor))
static void wineHostScreenInit(void) {
    const char *path = getenv("WINE_HOST_PUPPET");
    const char *wrapp = getenv("WINE_HOST_PUPPET_PID");
    if (!path || !*path || !wrapp || helperRemoteScreen) return;
    if (strlen(path) >= sizeof gSocketPath) {
        helperReport(kHelper, "warning", "the wrapp's socket path is too long: %s", path);
        return;
    }
    strlcpy(gSocketPath, path, sizeof gSocketPath);
    gWrapp = (pid_t)atoi(wrapp);
    helperRemoteScreen = &kHostScreen;
}
