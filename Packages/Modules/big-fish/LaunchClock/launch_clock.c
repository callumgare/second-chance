// SPDX-License-Identifier: MIT
//
// The big-fish module's launch clock: a proxy shfolder.dll that slows the
// clock Big Fish's client library (bfgcommon.dll) reads while a game is being
// started, and puts it back once the game is running (docs/big-fish.md#the-launch-clock).
//
// Big Fish's game service (bfggameservices.exe) starts the game's launcher,
// which is wrapped in Armadillo, and waits for its answer. The service starts
// the game only if that answer comes within about 60 s of when it started the
// launcher, timed with bfgcommon.dll's clock. Under Rosetta the launcher's
// two in-place decryptions take about 35 s of one core on a quiet Mac, and
// as long as a busy Mac makes them, so the answer can miss the 60 s, and the
// service then silently never starts the game. The launcher still checks the
// licence as it always does: the clock only allows for a slower machine.
//
// What it does, in a process whose environment names the game's program in
// SECOND_CHANCE_LAUNCH_CLOCK_GAME (the wrapp sets it): bfgcommon.dll's
// imports of GetTickCount, timeGetTime and QueryPerformanceCounter are pointed
// at functions here, and so are its SetTimer and timeSetEvent for timers of
// 5 s or more (the service gives up on the launch with a 300 s one), which
// then count their time on the same clock. Their clock keeps real time, except while a program this
// process started is still running (the launcher, or the Game Manager's
// activator), not one of Big Fish's own bfg programs nor the game: then it
// creeps, at SECOND_CHANCE_LAUNCH_CLOCK_RATE (default 0.02) of real time, so
// the wait lasts as long as the DRM is at work, and a DRM that ends without
// answering is timed out as before. Once a process of the game's program
// exists (looked for twice a second), or 30 minutes have passed, the clock
// jumps forward to real time and stays there, so whatever Big Fish measures
// from then on (a trial's playing time included) is measured in real time.
// Nothing else in the process, and no other process, is touched; no file of
// Big Fish's is changed. Without the variable it only passes shfolder.dll's
// two functions on to Wine's own.
//
// Loaded through Wine's per-program DLL overrides
// (AppDefaults\<program>\DllOverrides: shfolder native,builtin) from the
// Game Manager's folder, as bfgcommon.dll imports shfolder.dll.

#include <windows.h>
#include <tlhelp32.h>
#include <mmsystem.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ---------------------------------------------------------------------------
// Logging: through Wine's own debug output, which reaches the wrapp's log.

static void say(const char *format, ...) {
    static int (__cdecl *wine_output)(const char *);
    static BOOL looked;
    if (!looked) {
        wine_output = (int (__cdecl *)(const char *))(void *)GetProcAddress(GetModuleHandleA("ntdll.dll"),
                                                                              "__wine_dbg_output");
        looked = TRUE;
    }
    char line[512];
    va_list args;
    va_start(args, format);
    int length = snprintf(line, sizeof line, "[launch-clock] %lu: ", GetCurrentProcessId());
    vsnprintf(line + length, sizeof line - length - 1, format, args);
    va_end(args);
    strcat(line, "\n");
    if (wine_output) wine_output(line);
    else OutputDebugStringA(line);
}

// ---------------------------------------------------------------------------
// The clock: each reading is `base` plus the real time since `base_real`
// times `speed`, where speed is 1 or `rate`; changing speed moves the base to
// now first, so the clock never jumps, except forward to real time once
// released. Readers and the one writer share a lock.

static double rate = 0.02;
static SRWLOCK lock = SRWLOCK_INIT;
static double speed = 1;
static ULONGLONG start_ms, base_real_ms, base_ms;  // in GetTickCount64's milliseconds
static LONGLONG base_real_counter, base_counter;   // in QueryPerformanceCounter's counts
static volatile LONG released;                     // 1 once the clock is real for good

static ULONGLONG (WINAPI *real_GetTickCount64)(void);
static BOOL (WINAPI *real_QueryPerformanceCounter)(LARGE_INTEGER *);
static DWORD (WINAPI *real_timeGetTime)(void);

static ULONGLONG clock_ms_locked(ULONGLONG real) {
    return base_ms + (ULONGLONG)((double)(real - base_real_ms) * speed);
}

static ULONGLONG clock_ms(ULONGLONG real) {
    if (released) return real;
    AcquireSRWLockShared(&lock);
    ULONGLONG value = clock_ms_locked(real);
    ReleaseSRWLockShared(&lock);
    return value;
}

static void set_speed(double new_speed) {
    LARGE_INTEGER counter;
    real_QueryPerformanceCounter(&counter);
    ULONGLONG real = real_GetTickCount64();
    AcquireSRWLockExclusive(&lock);
    base_ms = clock_ms_locked(real);
    base_real_ms = real;
    base_counter = base_counter + (LONGLONG)((double)(counter.QuadPart - base_real_counter) * speed);
    base_real_counter = counter.QuadPart;
    speed = new_speed;
    ReleaseSRWLockExclusive(&lock);
}

static DWORD WINAPI slow_GetTickCount(void) {
    return (DWORD)clock_ms(real_GetTickCount64());
}

static DWORD WINAPI slow_timeGetTime(void) {
    // timeGetTime counts from its own start; keep its offset from the tick count.
    ULONGLONG real = real_GetTickCount64();
    DWORD offset = real_timeGetTime() - (DWORD)real;
    return (DWORD)clock_ms(real) + offset;
}

static BOOL WINAPI slow_QueryPerformanceCounter(LARGE_INTEGER *counter) {
    LARGE_INTEGER real;
    BOOL ok = real_QueryPerformanceCounter(&real);
    if (!ok || !counter) return ok;
    if (released) {
        *counter = real;
        return ok;
    }
    AcquireSRWLockShared(&lock);
    counter->QuadPart = base_counter + (LONGLONG)((double)(real.QuadPart - base_real_counter) * speed);
    ReleaseSRWLockShared(&lock);
    return ok;
}

// ---------------------------------------------------------------------------
// Long timers, counted on the launch clock: each is armed as a short real
// timer that checks, each time it fires, whether the clock has moved on by
// the timer's interval. They use the clock without its jump to real time
// once released, so a timer doesn't fire early when the game starts.

enum { LONG_TIMER_MS = 5000, CHECK_EVERY_MS = 250, MAX_TIMERS = 64 };

static ULONGLONG steady_ms(void) {
    ULONGLONG real = real_GetTickCount64();
    AcquireSRWLockShared(&lock);
    ULONGLONG value = clock_ms_locked(real);
    ReleaseSRWLockShared(&lock);
    return value;
}

typedef struct {
    BOOL used, oneshot;
    HWND window;            // SetTimer's
    UINT_PTR id;            // SetTimer's id, or timeSetEvent's
    UINT interval;
    TIMERPROC timer_proc;   // SetTimer's, or NULL for WM_TIMER to the window
    LPTIMECALLBACK time_proc;
    DWORD_PTR user;
    ULONGLONG due;          // on the steady clock
} Timer;

static Timer timers[MAX_TIMERS];
static CRITICAL_SECTION timers_lock;

static UINT_PTR (WINAPI *real_SetTimer)(HWND, UINT_PTR, UINT, TIMERPROC);
static BOOL (WINAPI *real_KillTimer)(HWND, UINT_PTR);
static MMRESULT (WINAPI *real_timeSetEvent)(UINT, UINT, LPTIMECALLBACK, DWORD_PTR, UINT);
static MMRESULT (WINAPI *real_timeKillEvent)(UINT);

static Timer *find_timer(BOOL time_event, HWND window, UINT_PTR id) {
    for (int i = 0; i < MAX_TIMERS; i++)
        if (timers[i].used && (timers[i].time_proc != NULL) == time_event
            && timers[i].window == window && timers[i].id == id) return &timers[i];
    return NULL;
}

static Timer *new_timer(void) {
    for (int i = 0; i < MAX_TIMERS; i++)
        if (!timers[i].used) { ZeroMemory(&timers[i], sizeof timers[i]); timers[i].used = TRUE; return &timers[i]; }
    return NULL;
}

static void CALLBACK check_window_timer(HWND window, UINT message, UINT_PTR id, DWORD time) {
    (void)message;
    EnterCriticalSection(&timers_lock);
    Timer *timer = find_timer(FALSE, window, id);
    BOOL fire = timer && steady_ms() >= timer->due;
    TIMERPROC proc = timer ? timer->timer_proc : NULL;
    if (fire) timer->due += timer->interval;
    LeaveCriticalSection(&timers_lock);
    if (!fire) return;
    if (proc) proc(window, WM_TIMER, id, time);
    else if (window) SendMessageW(window, WM_TIMER, id, 0);
}

static UINT_PTR WINAPI clock_SetTimer(HWND window, UINT_PTR id, UINT interval, TIMERPROC proc) {
    if (interval < LONG_TIMER_MS) {
        EnterCriticalSection(&timers_lock);
        Timer *old = window ? find_timer(FALSE, window, id) : NULL;
        if (old) old->used = FALSE;
        LeaveCriticalSection(&timers_lock);
        return real_SetTimer(window, id, interval, proc);
    }
    UINT_PTR armed = real_SetTimer(window, id, CHECK_EVERY_MS, check_window_timer);
    if (!armed) return 0;
    EnterCriticalSection(&timers_lock);
    Timer *timer = find_timer(FALSE, window, window ? id : armed);
    if (!timer) timer = new_timer();
    if (timer) {
        timer->window = window;
        timer->id = window ? id : armed;
        timer->interval = interval;
        timer->timer_proc = proc;
        timer->due = steady_ms() + interval;
    }
    LeaveCriticalSection(&timers_lock);
    if (!timer) {
        say("too many timers: a %u ms one keeps real time", interval);
        return real_SetTimer(window, id, interval, proc);
    }
    return armed;
}

static BOOL WINAPI clock_KillTimer(HWND window, UINT_PTR id) {
    EnterCriticalSection(&timers_lock);
    Timer *timer = find_timer(FALSE, window, id);
    if (timer) timer->used = FALSE;
    LeaveCriticalSection(&timers_lock);
    return real_KillTimer(window, id);
}

static void CALLBACK check_time_event(UINT id, UINT message, DWORD_PTR user, DWORD_PTR unused1, DWORD_PTR unused2) {
    (void)message; (void)user; (void)unused1; (void)unused2;
    EnterCriticalSection(&timers_lock);
    Timer *timer = find_timer(TRUE, NULL, id);
    BOOL fire = timer && steady_ms() >= timer->due;
    LPTIMECALLBACK proc = timer ? timer->time_proc : NULL;
    DWORD_PTR their_user = timer ? timer->user : 0;
    BOOL oneshot = timer && timer->oneshot;
    if (fire) {
        timer->due += timer->interval;
        if (oneshot) timer->used = FALSE;
    }
    LeaveCriticalSection(&timers_lock);
    if (!fire) return;
    if (oneshot) real_timeKillEvent(id);
    proc(id, 0, their_user, 0, 0);
}

static MMRESULT WINAPI clock_timeSetEvent(UINT delay, UINT resolution, LPTIMECALLBACK proc, DWORD_PTR user, UINT flags) {
    // Only a function called back (not an event set or pulsed), and only a long one.
    if (delay < LONG_TIMER_MS || !proc || (flags & (TIME_CALLBACK_EVENT_SET | TIME_CALLBACK_EVENT_PULSE)))
        return real_timeSetEvent(delay, resolution, proc, user, flags);
    EnterCriticalSection(&timers_lock);
    Timer *timer = new_timer();
    LeaveCriticalSection(&timers_lock);
    if (!timer) {
        say("too many timers: a %u ms one keeps real time", delay);
        return real_timeSetEvent(delay, resolution, proc, user, flags);
    }
    EnterCriticalSection(&timers_lock);
    timer->time_proc = proc;
    timer->user = user;
    timer->interval = delay;
    timer->oneshot = !(flags & TIME_PERIODIC);
    timer->due = steady_ms() + delay;
    timer->id = 0;
    // Not TIME_KILL_SYNCHRONOUS even if asked: a one-shot timer is killed from its own callback.
    MMRESULT armed = real_timeSetEvent(CHECK_EVERY_MS, resolution, check_time_event, 0, TIME_PERIODIC);
    if (armed) timer->id = armed;
    else timer->used = FALSE;
    LeaveCriticalSection(&timers_lock);
    return armed;
}

static MMRESULT WINAPI clock_timeKillEvent(UINT id) {
    EnterCriticalSection(&timers_lock);
    Timer *timer = find_timer(TRUE, NULL, id);
    if (timer) timer->used = FALSE;
    LeaveCriticalSection(&timers_lock);
    return real_timeKillEvent(id);
}

// ---------------------------------------------------------------------------
// Pointing bfgcommon.dll's imports at the slowed clock.

static BOOL point_import(HMODULE module, const char *dll, const char *name, void *to) {
    BYTE *base = (BYTE *)module;
    IMAGE_DOS_HEADER *dos = (IMAGE_DOS_HEADER *)base;
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + dos->e_lfanew);
    IMAGE_DATA_DIRECTORY *dir = &nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if (!dir->VirtualAddress) return FALSE;
    for (IMAGE_IMPORT_DESCRIPTOR *desc = (IMAGE_IMPORT_DESCRIPTOR *)(base + dir->VirtualAddress); desc->Name; desc++) {
        if (_stricmp((const char *)(base + desc->Name), dll) != 0 || !desc->OriginalFirstThunk) continue;
        IMAGE_THUNK_DATA *names = (IMAGE_THUNK_DATA *)(base + desc->OriginalFirstThunk);
        IMAGE_THUNK_DATA *slots = (IMAGE_THUNK_DATA *)(base + desc->FirstThunk);
        for (; names->u1.AddressOfData; names++, slots++) {
            if (IMAGE_SNAP_BY_ORDINAL(names->u1.Ordinal)) continue;
            IMAGE_IMPORT_BY_NAME *entry = (IMAGE_IMPORT_BY_NAME *)(base + names->u1.AddressOfData);
            if (strcmp((const char *)entry->Name, name) != 0) continue;
            DWORD old;
            if (!VirtualProtect(&slots->u1.Function, sizeof slots->u1.Function, PAGE_READWRITE, &old)) return FALSE;
            slots->u1.Function = (ULONG_PTR)to;
            VirtualProtect(&slots->u1.Function, sizeof slots->u1.Function, old, &old);
            return TRUE;
        }
    }
    return FALSE;
}

// ---------------------------------------------------------------------------
// Watching for the DRM, and for the game.

static char game_exe[MAX_PATH];
enum { RELEASE_AFTER_MS = 30 * 60 * 1000, LOOK_EVERY_MS = 500 };

typedef struct {
    BOOL game;              // a process of the game's program exists
    char drm[MAX_PATH];     // a program this process started that is still running, or ""
} Sighting;

// Wine's own programs, which may be a process's children too.
static BOOL is_wines(const char *exe) {
    static const char *const names[] = { "explorer.exe", "conhost.exe", "start.exe", "cmd.exe",
                                         "rundll32.exe", "winemenubuilder.exe", "services.exe" };
    for (size_t i = 0; i < sizeof names / sizeof names[0]; i++)
        if (_stricmp(exe, names[i]) == 0) return TRUE;
    return FALSE;
}

static Sighting look(void) {
    Sighting seen = { FALSE, "" };
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snapshot == INVALID_HANDLE_VALUE) return seen;
    PROCESSENTRY32 entry;
    ZeroMemory(&entry, sizeof entry);
    entry.dwSize = sizeof entry;
    DWORD self = GetCurrentProcessId();
    for (BOOL more = Process32First(snapshot, &entry); more; more = Process32Next(snapshot, &entry)) {
        if (_stricmp(entry.szExeFile, game_exe) == 0) {
            seen.game = TRUE;
        } else if (entry.th32ParentProcessID == self && _strnicmp(entry.szExeFile, "bfg", 3) != 0
                   && !is_wines(entry.szExeFile)) {
            lstrcpynA(seen.drm, entry.szExeFile, sizeof seen.drm);
        }
    }
    CloseHandle(snapshot);
    return seen;
}

static DWORD WINAPI watch(void *unused) {
    (void)unused;
    char drm[MAX_PATH] = "";
    ULONGLONG crept_since = 0;
    for (;;) {
        ULONGLONG real = real_GetTickCount64();
        Sighting seen = look();
        if (seen.game) {
            say("%s is running after %.1f s: the clock is real again, %.1f s ahead",
                game_exe, (real - start_ms) / 1000.0, (real - clock_ms(real)) / 1000.0);
            break;
        }
        if (real - start_ms >= RELEASE_AFTER_MS) {
            say("%s didn't start in %d minutes: the clock is real again", game_exe, RELEASE_AFTER_MS / 60000);
            break;
        }
        if (seen.drm[0] && !drm[0]) {
            set_speed(rate);
            crept_since = real;
            say("%s is running: the clock creeps at %.2f until it ends", seen.drm, rate);
        } else if (!seen.drm[0] && drm[0]) {
            set_speed(1);
            say("%s has ended after %.1f s: the clock keeps real time", drm, (real - crept_since) / 1000.0);
        }
        lstrcpynA(drm, seen.drm, sizeof drm);
        Sleep(LOOK_EVERY_MS);
    }
    set_speed(1);
    InterlockedExchange(&released, 1);
    return 0;
}

static void install(void) {
    DWORD length = GetEnvironmentVariableA("SECOND_CHANCE_LAUNCH_CLOCK_GAME", game_exe, sizeof game_exe);
    if (length == 0 || length >= sizeof game_exe) return;
    char value[32];
    length = GetEnvironmentVariableA("SECOND_CHANCE_LAUNCH_CLOCK_RATE", value, sizeof value);
    if (length && length < sizeof value) {
        double asked = atof(value);
        if (asked >= 0 && asked <= 1) rate = asked;
    }
    HMODULE common = GetModuleHandleA("bfgcommon.dll");
    if (!common) {
        say("bfgcommon.dll isn't loaded: the clock is left alone");
        return;
    }
    HMODULE kernel32 = GetModuleHandleA("kernel32.dll");
    real_GetTickCount64 = (ULONGLONG (WINAPI *)(void))(void *)GetProcAddress(kernel32, "GetTickCount64");
    real_QueryPerformanceCounter = (BOOL (WINAPI *)(LARGE_INTEGER *))(void *)GetProcAddress(kernel32, "QueryPerformanceCounter");
    HMODULE winmm = GetModuleHandleA("winmm.dll");
    real_timeGetTime = winmm ? (DWORD (WINAPI *)(void))(void *)GetProcAddress(winmm, "timeGetTime") : NULL;
    if (!real_GetTickCount64 || !real_QueryPerformanceCounter) {
        say("no GetTickCount64 or QueryPerformanceCounter: the clock is left alone");
        return;
    }
    LARGE_INTEGER now;
    real_QueryPerformanceCounter(&now);
    start_ms = base_real_ms = base_ms = real_GetTickCount64();
    base_real_counter = base_counter = now.QuadPart;

    BOOL tick = point_import(common, "KERNEL32.dll", "GetTickCount", (void *)slow_GetTickCount);
    BOOL counter = point_import(common, "KERNEL32.dll", "QueryPerformanceCounter", (void *)slow_QueryPerformanceCounter);
    BOOL time = real_timeGetTime && point_import(common, "WINMM.dll", "timeGetTime", (void *)slow_timeGetTime);
    InitializeCriticalSection(&timers_lock);
    HMODULE user32 = GetModuleHandleA("user32.dll");
    real_SetTimer = user32 ? (UINT_PTR (WINAPI *)(HWND, UINT_PTR, UINT, TIMERPROC))(void *)GetProcAddress(user32, "SetTimer") : NULL;
    real_KillTimer = user32 ? (BOOL (WINAPI *)(HWND, UINT_PTR))(void *)GetProcAddress(user32, "KillTimer") : NULL;
    real_timeSetEvent = winmm ? (MMRESULT (WINAPI *)(UINT, UINT, LPTIMECALLBACK, DWORD_PTR, UINT))(void *)GetProcAddress(winmm, "timeSetEvent") : NULL;
    real_timeKillEvent = winmm ? (MMRESULT (WINAPI *)(UINT))(void *)GetProcAddress(winmm, "timeKillEvent") : NULL;
    // A timer is counted on the clock only if both its setting and its killing are.
    BOOL window_timers = real_SetTimer && real_KillTimer
        && point_import(common, "USER32.dll", "KillTimer", (void *)clock_KillTimer)
        && point_import(common, "USER32.dll", "SetTimer", (void *)clock_SetTimer);
    BOOL time_events = real_timeSetEvent && real_timeKillEvent
        && point_import(common, "WINMM.dll", "timeKillEvent", (void *)clock_timeKillEvent)
        && point_import(common, "WINMM.dll", "timeSetEvent", (void *)clock_timeSetEvent);
    if (!tick && !counter && !time) {
        say("found none of bfgcommon.dll's clock imports: the clock is left alone");
        return;
    }
    say("bfgcommon.dll's clock creeps at %.2f while the DRM runs, until %s starts (GetTickCount %s, QueryPerformanceCounter %s, timeGetTime %s, SetTimer %s, timeSetEvent %s)",
        rate, game_exe, tick ? "yes" : "no", counter ? "yes" : "no", time ? "yes" : "no",
        window_timers ? "yes" : "no", time_events ? "yes" : "no");
    HANDLE thread = CreateThread(NULL, 0, watch, NULL, 0, NULL);
    if (thread) CloseHandle(thread);
    else InterlockedExchange(&released, 1);
}

// ---------------------------------------------------------------------------
// shfolder: its two exports, passed on to Wine's own, loaded from the system
// folder the first time one is called.

static HMODULE real_shfolder;

void *__cdecl launch_clock_resolve(const char *name, void **slot) {
    if (!real_shfolder) {
        char path[MAX_PATH];
        UINT length = GetSystemDirectoryA(path, MAX_PATH - 16);
        strcpy(path + length, "\\shfolder.dll");
        real_shfolder = LoadLibraryA(path);
        if (!real_shfolder) {
            say("couldn't load %s (error %lu)", path, GetLastError());
            ExitProcess(1);
        }
    }
    void *function = (void *)GetProcAddress(real_shfolder, name);
    if (!function) {
        say("Wine's shfolder has no %s", name);
        ExitProcess(1);
    }
    *slot = function;
    return function;
}

#define USED __attribute__((used))
#define FORWARD(name)                                   \
    static USED void *slot_##name;                      \
    static USED const char name_##name[] = #name;       \
    __asm__(".text\n"                                   \
            ".globl _" #name "\n"                       \
            "_" #name ":\n"                             \
            "    movl _slot_" #name ", %eax\n"          \
            "    testl %eax, %eax\n"                    \
            "    jnz 1f\n"                              \
            "    pushl $_slot_" #name "\n"              \
            "    pushl $_name_" #name "\n"              \
            "    call _launch_clock_resolve\n"          \
            "    addl $8, %esp\n"                       \
            "1:  jmp *%eax\n");

FORWARD(SHGetFolderPathA)
FORWARD(SHGetFolderPathW)

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID reserved) {
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(instance);
        install();
    }
    return TRUE;
}
