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
// answering is timed out as before. It creeps too while bfgcommon.dll looks
// for the game service's window and doesn't find it: before it hands the
// service anything (a trial's Play Now) it starts the service and looks for
// its window every 15 ms for 30 s of its clock, then drops what it was to
// hand over, silently, if the window isn't up; a busy Mac can start the
// service that slowly. A pause in its looks doesn't end that wait; it ends when the window is up, or after SERVICE_WAIT_MS of real time, when the
// clock keeps real time and the looks end as they would have. The programs
// bfgcommon.dll starts are logged, with how long each start took, so a
// service that was never started shows as such. A Play pressed while it
// looks ends its looks after two and is lost too, so the proxy says when the
// window is up, at the first look as well, and the wrapp presses Play only
// then. Once a process of the game's program
// exists (looked for twice a second), or 30 minutes have passed, the clock
// jumps forward to real time and stays there, so whatever Big Fish measures
// from then on (a trial's playing time included) is measured in real time.
//
// A build has the Game Manager activate a game it installed, with no game
// started: SECOND_CHANCE_LAUNCH_CLOCK_INSTALL is set instead. The activation
// is timed too (300 s, then error 802, "request timed out"), so the clock creeps in the
// same way, but there's no game to put it back
// for, the 30 minutes count from when the DRM started rather than from the
// Game Manager's start (a download can take longer), and the game's own
// installer (setup_….exe), which the Game Manager runs too, isn't DRM.
// There the launcher is the game service's, and the Game Manager waits on the
// service, so what any of Big Fish's programs started counts in each of them.
// Nothing else in the process, and no other process, is touched; no file of
// Big Fish's is changed. Without either variable it only passes shfolder.dll's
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
#include <wchar.h>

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
// released. Readers and the one writer share a lock, and the real time is
// read while it's held, so it's never from before the base it's measured
// from.
//
// The clock must never step back, even by 1 ms: bfgcommon.dll times its waits
// as `timeGetTime() - start < 30000`, unsigned, so a reading before `start`
// ends the wait at once. At its creeping rate the clock hardly moves between
// two readings, so nothing hides such a step.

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

// The clock without its jump to real time once released.
static ULONGLONG steady_ms(void) {
    AcquireSRWLockShared(&lock);
    ULONGLONG value = clock_ms_locked(real_GetTickCount64());
    ReleaseSRWLockShared(&lock);
    return value;
}

static ULONGLONG clock_ms(void) {
    return released ? real_GetTickCount64() : steady_ms();
}

static void set_speed(double new_speed) {
    AcquireSRWLockExclusive(&lock);
    LARGE_INTEGER counter;
    real_QueryPerformanceCounter(&counter);
    ULONGLONG real = real_GetTickCount64();
    base_ms = clock_ms_locked(real);
    base_real_ms = real;
    base_counter = base_counter + (LONGLONG)((double)(counter.QuadPart - base_real_counter) * speed);
    base_real_counter = counter.QuadPart;
    speed = new_speed;
    ReleaseSRWLockExclusive(&lock);
}

// Why the clock creeps: the DRM running, or bfgcommon.dll waiting for the game
// service's window. The speed is changed only here, under `state_lock`.
static CRITICAL_SECTION state_lock;
static BOOL drm_running, service_waiting;

static void update_speed_locked(void) {
    double wanted = (drm_running || service_waiting) ? rate : 1;
    if (wanted != speed) set_speed(wanted);
}

static DWORD WINAPI slow_GetTickCount(void) {
    return (DWORD)clock_ms();
}

// timeGetTime counts from its own start. How far that is from the tick
// count's is read once: read anew each time, from two clocks a moment apart,
// it varied by 1 ms and took the clock back with it. That ended
// bfgcommon.dll's wait for the game service after two looks, and what it was
// to hand over (a Play, a trial's download) was lost (December 2026).
static DWORD time_offset;

static DWORD WINAPI slow_timeGetTime(void) {
    return (DWORD)clock_ms() + time_offset;
}

static BOOL WINAPI slow_QueryPerformanceCounter(LARGE_INTEGER *counter) {
    if (released || !counter) return real_QueryPerformanceCounter(counter);
    AcquireSRWLockShared(&lock);
    LARGE_INTEGER real;
    BOOL ok = real_QueryPerformanceCounter(&real);
    if (ok) counter->QuadPart = base_counter + (LONGLONG)((double)(real.QuadPart - base_real_counter) * speed);
    ReleaseSRWLockShared(&lock);
    return ok;
}

// ---------------------------------------------------------------------------
// Long timers, counted on the launch clock: each is armed as a short real
// timer that checks, each time it fires, whether the clock has moved on by
// the timer's interval. They use the clock without its jump to real time
// once released, so a timer doesn't fire early when the game starts.

enum { LONG_TIMER_MS = 5000, CHECK_EVERY_MS = 250, MAX_TIMERS = 64 };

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

// Point `module`'s export of `name` at `to`, for whoever looks it up from now
// on. An export is an address relative to the module's base, which in a 32-bit
// process reaches anywhere by wrapping around.
static BOOL point_export(HMODULE module, const char *name, void *to) {
    BYTE *base = (BYTE *)module;
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    IMAGE_DATA_DIRECTORY *dir = &nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXPORT];
    if (!dir->VirtualAddress) return FALSE;
    IMAGE_EXPORT_DIRECTORY *exports = (IMAGE_EXPORT_DIRECTORY *)(base + dir->VirtualAddress);
    DWORD *names = (DWORD *)(base + exports->AddressOfNames);
    WORD *ordinals = (WORD *)(base + exports->AddressOfNameOrdinals);
    DWORD *functions = (DWORD *)(base + exports->AddressOfFunctions);
    DWORD relative = (DWORD)((ULONG_PTR)to - (ULONG_PTR)base);
    // An address inside the export directory would be read as a forwarder's name.
    if (relative >= dir->VirtualAddress && relative < dir->VirtualAddress + dir->Size) return FALSE;
    for (DWORD i = 0; i < exports->NumberOfNames; i++) {
        if (strcmp((const char *)(base + names[i]), name) != 0) continue;
        DWORD *slot = &functions[ordinals[i]];
        DWORD old;
        if (!VirtualProtect(slot, sizeof *slot, PAGE_READWRITE, &old)) return FALSE;
        *slot = relative;
        VirtualProtect(slot, sizeof *slot, old, &old);
        return TRUE;
    }
    return FALSE;
}

// ---------------------------------------------------------------------------
// Waiting for the game service. bfgcommon.dll finds each of Big Fish's
// programs by a hidden window titled with its address; the game service's is
// BFG_DRM_<guid>. A wait starts with a look that misses and ends when a look
// finds the window. The clock creeps through it, for at most SERVICE_WAIT_MS
// of real time, so bfgcommon.dll's own 30 s, counted on the clock, can't run
// out first. Looks that stop for a while don't end it: on a loaded Mac
// bfgcommon.dll's thread has gone seconds without running, and its 30 s
// can't have passed while the clock creeps (December 2026).
//
// bfgcommon.dll doesn't import FindWindowW: it looks it up by name when it
// first needs it. So user32.dll's export of it is pointed here (point_export),
// before bfgcommon.dll runs any code of its own, and only its calls, for the
// game service's window, are watched; any other caller's pass straight on.
// Its CreateProcessW calls are logged the same way, to show when it starts
// the game service and how long that took.

enum { SERVICE_WAIT_MS = 10 * 60 * 1000, LOOKS_QUIET_MS = 10 * 1000 };

static HWND (WINAPI *real_FindWindowW)(LPCWSTR, LPCWSTR);
static ULONGLONG service_wait_since, service_last_look;  // real ms; since is 0 when not waiting
static LONG service_looks;
static BOOL service_quiet_said;  // this wait's looks have stopped for LOOKS_QUIET_MS, and it was said
static BOOL service_up_said;     // the window was last seen up, and it was said
static BYTE *common_start, *common_end;  // bfgcommon.dll's image

static BOOL from_common(const BYTE *caller) {
    return caller >= common_start && caller < common_end;
}

static BOOL is_service_window(LPCWSTR title) {
    return title && wcsncmp(title, L"BFG_DRM_", 8) == 0;
}

static HWND WINAPI clock_FindWindowW(LPCWSTR window_class, LPCWSTR title) {
    BYTE *caller = (BYTE *)__builtin_return_address(0);
    HWND found = real_FindWindowW(window_class, title);
    if (released || !from_common(caller) || !is_service_window(title)) return found;
    ULONGLONG real = real_GetTickCount64();
    EnterCriticalSection(&state_lock);
    if (!found) {
        service_up_said = FALSE;
        if (!service_wait_since) {
            service_wait_since = real;
            service_looks = 0;
            service_quiet_said = FALSE;
        }
        service_looks++;
        if (service_quiet_said)
            say("bfgcommon.dll is looking for the game service's window again, after %.1f s without",
                (real - service_last_look) / 1000.0);
        service_quiet_said = FALSE;
        service_last_look = real;
        // The first look is whether it's running at all; the second is a wait.
        if (service_looks == 2 && real - service_wait_since < SERVICE_WAIT_MS) {
            service_waiting = TRUE;
            update_speed_locked();
            say("bfgcommon.dll is waiting for the game service's window: the clock creeps until it's up");
        }
    } else if (service_wait_since) {
        say("the game service's window is up after %.1f s (%ld looks)",
            (real - service_wait_since) / 1000.0, service_looks);
        service_up_said = TRUE;
        service_wait_since = 0;
        service_waiting = FALSE;
        update_speed_locked();
    } else if (!service_up_said) {
        // Already running (a relaunch): the wrapp waits for this before
        // its Play, as one pressed while bfgcommon.dll looks is lost.
        say("the game service's window is up at the first look");
        service_up_said = TRUE;
    }
    LeaveCriticalSection(&state_lock);
    return found;
}

// From the watch: say when a wait's looks have gone quiet, and stop creeping
// for one that has lasted SERVICE_WAIT_MS. The time is read under the lock,
// as a look made since an earlier reading would be after it.
static void check_service_wait(void) {
    EnterCriticalSection(&state_lock);
    ULONGLONG real = real_GetTickCount64();
    if (service_waiting && !service_quiet_said && real - service_last_look >= LOOKS_QUIET_MS) {
        service_quiet_said = TRUE;
        say("bfgcommon.dll hasn't looked for the game service's window for %.0f s: still waiting",
            (real - service_last_look) / 1000.0);
    }
    if (service_waiting && real - service_wait_since >= SERVICE_WAIT_MS) {
        service_waiting = FALSE;
        update_speed_locked();
        say("the game service's window isn't up after %d minutes: the clock keeps real time while bfgcommon.dll looks for it",
            SERVICE_WAIT_MS / 60000);
    }
    LeaveCriticalSection(&state_lock);
}

static BOOL (WINAPI *real_CreateProcessW)(LPCWSTR, LPWSTR, LPSECURITY_ATTRIBUTES, LPSECURITY_ATTRIBUTES, BOOL, DWORD,
                                          LPVOID, LPCWSTR, LPSTARTUPINFOW, LPPROCESS_INFORMATION);

// The program's file name from what CreateProcessW was given, for the log.
static void program_name(LPCWSTR application, LPCWSTR command, char *out, size_t size) {
    LPCWSTR text = application && *application ? application : command;
    if (!text) {
        lstrcpynA(out, "?", (int)size);
        return;
    }
    LPCWSTR start = text, end;
    if (*start == L'"') {
        start++;
        end = wcschr(start, L'"');
    } else {
        end = application && *application ? NULL : wcschr(start, L' ');
    }
    if (!end) end = start + wcslen(start);
    for (LPCWSTR p = start; p < end; p++)
        if (*p == L'\\' || *p == L'/') start = p + 1;
    int length = WideCharToMultiByte(CP_UTF8, 0, start, (int)(end - start), out, (int)size - 1, NULL, NULL);
    out[length > 0 ? length : 0] = 0;
}

static BOOL WINAPI clock_CreateProcessW(LPCWSTR application, LPWSTR command, LPSECURITY_ATTRIBUTES process_attributes,
                                        LPSECURITY_ATTRIBUTES thread_attributes, BOOL inherit, DWORD flags,
                                        LPVOID environment, LPCWSTR directory, LPSTARTUPINFOW startup,
                                        LPPROCESS_INFORMATION information) {
    BYTE *caller = (BYTE *)__builtin_return_address(0);
    if (released || !from_common(caller))
        return real_CreateProcessW(application, command, process_attributes, thread_attributes, inherit, flags,
                                   environment, directory, startup, information);
    char name[MAX_PATH];
    program_name(application, command, name, sizeof name);
    ULONGLONG before = real_GetTickCount64();
    BOOL started = real_CreateProcessW(application, command, process_attributes, thread_attributes, inherit, flags,
                                       environment, directory, startup, information);
    DWORD error = started ? 0 : GetLastError();
    double took = (real_GetTickCount64() - before) / 1000.0;
    if (started)
        say("bfgcommon.dll started %s (pid %lu) in %.1f s", name, information ? information->dwProcessId : 0, took);
    else
        say("bfgcommon.dll couldn't start %s (error %lu) after %.1f s", name, error, took);
    SetLastError(error);
    return started;
}

// ---------------------------------------------------------------------------
// Watching for the DRM, and for the game.

static char game_exe[MAX_PATH];  // "" while a build installs a game
static BOOL installing = FALSE;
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

// Whether `parent` is a process whose programs are the DRM at work on this
// one's behalf: itself, or, while a build installs a game, any of Big Fish's
// programs, as the Game Manager waits then on what its game service starts.
static BOOL starts_drm(HANDLE snapshot, DWORD parent) {
    if (parent == GetCurrentProcessId()) return TRUE;
    if (!installing) return FALSE;
    PROCESSENTRY32 entry;
    ZeroMemory(&entry, sizeof entry);
    entry.dwSize = sizeof entry;
    for (BOOL more = Process32First(snapshot, &entry); more; more = Process32Next(snapshot, &entry))
        if (entry.th32ProcessID == parent) return _strnicmp(entry.szExeFile, "bfg", 3) == 0;
    return FALSE;
}

static Sighting look(void) {
    Sighting seen = { FALSE, "" };
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snapshot == INVALID_HANDLE_VALUE) return seen;
    PROCESSENTRY32 entry;
    ZeroMemory(&entry, sizeof entry);
    entry.dwSize = sizeof entry;
    // Read whole first: a lookup of a parent walks the same snapshot.
    static PROCESSENTRY32 entries[256];
    size_t count = 0;
    for (BOOL more = Process32First(snapshot, &entry); more && count < 256; more = Process32Next(snapshot, &entry))
        entries[count++] = entry;
    for (size_t i = 0; i < count; i++) {
        entry = entries[i];
        if (!installing && _stricmp(entry.szExeFile, game_exe) == 0) {
            seen.game = TRUE;
        } else if (_strnicmp(entry.szExeFile, "bfg", 3) != 0
                   && !is_wines(entry.szExeFile)
                   && !(installing && _strnicmp(entry.szExeFile, "setup", 5) == 0)
                   && starts_drm(snapshot, entry.th32ParentProcessID)) {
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
                game_exe, (real - start_ms) / 1000.0, (real - steady_ms()) / 1000.0);
            break;
        }
        if (installing && drm[0] && real - crept_since >= RELEASE_AFTER_MS) {
            say("%s is still running after %d minutes: the clock is real again", drm, RELEASE_AFTER_MS / 60000);
            break;
        }
        if (!installing && real - start_ms >= RELEASE_AFTER_MS) {
            say("%s didn't start in %d minutes: the clock is real again", game_exe, RELEASE_AFTER_MS / 60000);
            break;
        }
        if (seen.drm[0] && !drm[0]) {
            EnterCriticalSection(&state_lock);
            drm_running = TRUE;
            update_speed_locked();
            LeaveCriticalSection(&state_lock);
            crept_since = real;
            say("%s is running: the clock creeps at %.2f until it ends", seen.drm, rate);
        } else if (!seen.drm[0] && drm[0]) {
            EnterCriticalSection(&state_lock);
            drm_running = FALSE;
            update_speed_locked();
            LeaveCriticalSection(&state_lock);
            say("%s has ended after %.1f s: the clock %s", drm, (real - crept_since) / 1000.0,
                service_waiting ? "creeps on while bfgcommon.dll waits for the game service" : "keeps real time");
        }
        lstrcpynA(drm, seen.drm, sizeof drm);
        check_service_wait();
        Sleep(LOOK_EVERY_MS);
    }
    EnterCriticalSection(&state_lock);
    drm_running = service_waiting = FALSE;
    update_speed_locked();
    LeaveCriticalSection(&state_lock);
    InterlockedExchange(&released, 1);
    return 0;
}

// Find the real clocks and start this one level with them.
static BOOL start_clock(HMODULE kernel32, HMODULE winmm) {
    real_GetTickCount64 = (ULONGLONG (WINAPI *)(void))(void *)GetProcAddress(kernel32, "GetTickCount64");
    real_QueryPerformanceCounter = (BOOL (WINAPI *)(LARGE_INTEGER *))(void *)GetProcAddress(kernel32, "QueryPerformanceCounter");
    real_timeGetTime = winmm ? (DWORD (WINAPI *)(void))(void *)GetProcAddress(winmm, "timeGetTime") : NULL;
    if (!real_GetTickCount64 || !real_QueryPerformanceCounter) return FALSE;
    LARGE_INTEGER now;
    real_QueryPerformanceCounter(&now);
    start_ms = base_real_ms = base_ms = real_GetTickCount64();
    base_real_counter = base_counter = now.QuadPart;
    if (real_timeGetTime) time_offset = real_timeGetTime() - (DWORD)start_ms;
    return TRUE;
}

static void install(void) {
    DWORD length = GetEnvironmentVariableA("SECOND_CHANCE_LAUNCH_CLOCK_GAME", game_exe, sizeof game_exe);
    if (length >= sizeof game_exe) return;
    char value[32];
    if (length == 0) {
        game_exe[0] = 0;
        length = GetEnvironmentVariableA("SECOND_CHANCE_LAUNCH_CLOCK_INSTALL", value, sizeof value);
        if (length != 1 || value[0] != '1') return;
        installing = TRUE;
    }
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
    HMODULE winmm = GetModuleHandleA("winmm.dll");
    if (!start_clock(kernel32, winmm)) {
        say("no GetTickCount64 or QueryPerformanceCounter: the clock is left alone");
        return;
    }

    InitializeCriticalSection(&state_lock);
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
    real_FindWindowW = user32 ? (HWND (WINAPI *)(LPCWSTR, LPCWSTR))(void *)GetProcAddress(user32, "FindWindowW") : NULL;
    IMAGE_NT_HEADERS *common_nt = (IMAGE_NT_HEADERS *)((BYTE *)common + ((IMAGE_DOS_HEADER *)common)->e_lfanew);
    common_start = (BYTE *)common;
    common_end = common_start + common_nt->OptionalHeader.SizeOfImage;
    BOOL service = real_FindWindowW
        && (point_import(common, "USER32.dll", "FindWindowW", (void *)clock_FindWindowW)
            || point_export(user32, "FindWindowW", (void *)clock_FindWindowW));
    real_CreateProcessW = (BOOL (WINAPI *)(LPCWSTR, LPWSTR, LPSECURITY_ATTRIBUTES, LPSECURITY_ATTRIBUTES, BOOL, DWORD, LPVOID,
                                           LPCWSTR, LPSTARTUPINFOW, LPPROCESS_INFORMATION))(void *)GetProcAddress(kernel32, "CreateProcessW");
    BOOL starts = real_CreateProcessW
        && (point_import(common, "KERNEL32.dll", "CreateProcessW", (void *)clock_CreateProcessW)
            || point_export(kernel32, "CreateProcessW", (void *)clock_CreateProcessW));
    say("bfgcommon.dll's clock creeps at %.2f while the DRM runs, until %s starts (GetTickCount %s, QueryPerformanceCounter %s, timeGetTime %s, SetTimer %s, timeSetEvent %s, waits for the game service %s, logs its starts %s)",
        rate, installing ? "nothing" : game_exe, tick ? "yes" : "no", counter ? "yes" : "no", time ? "yes" : "no",
        window_timers ? "yes" : "no", time_events ? "yes" : "no", service ? "yes" : "no", starts ? "yes" : "no");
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
