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
// two in-place decryptions take about 35 s of one core on a quiet Mac, so a
// busy one makes it miss the 60 s, and the service then silently never starts
// the game. The launcher still checks the licence as it always does: the
// clock only allows for a slower machine.
//
// What it does, in a process whose environment names the game's program in
// SECOND_CHANCE_LAUNCH_CLOCK_GAME (the wrapp sets it): bfgcommon.dll's
// imports of GetTickCount, timeGetTime and QueryPerformanceCounter are pointed
// at functions here, which run at SECOND_CHANCE_LAUNCH_CLOCK_RATE (default
// 0.25) of real time from when the process started. Once a process of the
// game's program exists (looked for twice a second), or 15 minutes have
// passed, the clock jumps forward to real time and stays there, so whatever
// Big Fish measures from then on (a trial's playing time included) is
// measured in real time. Nothing else in the process, and no other process,
// is touched; no file of Big Fish's is changed. Without the variable it only
// passes shfolder.dll's two functions on to Wine's own.
//
// Loaded through Wine's per-program DLL overrides
// (AppDefaults\<program>\DllOverrides: shfolder native,builtin) from the
// Game Manager's folder, as bfgcommon.dll imports shfolder.dll.

#include <windows.h>
#include <tlhelp32.h>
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
// The clock: real until started, slowed from `start` until `released`, then
// real again. Every reading is a function of fixed values and the real clock,
// so threads need no lock.

static double rate = 0.25;
static ULONGLONG start_ms;           // real GetTickCount64 when the clock started
static LARGE_INTEGER start_counter;  // real QueryPerformanceCounter then
static volatile LONG released;       // 1 once the clock is real again

static ULONGLONG (WINAPI *real_GetTickCount64)(void);
static BOOL (WINAPI *real_QueryPerformanceCounter)(LARGE_INTEGER *);
static DWORD (WINAPI *real_timeGetTime)(void);

static ULONGLONG slowed_ms(ULONGLONG real) {
    if (released) return real;
    return start_ms + (ULONGLONG)((double)(real - start_ms) * rate);
}

static DWORD WINAPI slow_GetTickCount(void) {
    return (DWORD)slowed_ms(real_GetTickCount64());
}

static DWORD WINAPI slow_timeGetTime(void) {
    // timeGetTime counts from its own start; keep its offset from the tick count.
    ULONGLONG real = real_GetTickCount64();
    DWORD offset = real_timeGetTime() - (DWORD)real;
    return (DWORD)slowed_ms(real) + offset;
}

static BOOL WINAPI slow_QueryPerformanceCounter(LARGE_INTEGER *counter) {
    LARGE_INTEGER real;
    BOOL ok = real_QueryPerformanceCounter(&real);
    if (!ok || !counter) return ok;
    if (released) {
        *counter = real;
    } else {
        counter->QuadPart = start_counter.QuadPart
            + (LONGLONG)((double)(real.QuadPart - start_counter.QuadPart) * rate);
    }
    return ok;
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
// Putting the clock back once the game runs.

static char game_exe[MAX_PATH];
enum { RELEASE_AFTER_MS = 15 * 60 * 1000, LOOK_EVERY_MS = 500 };

static BOOL game_is_running(void) {
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snapshot == INVALID_HANDLE_VALUE) return FALSE;
    PROCESSENTRY32 entry;
    ZeroMemory(&entry, sizeof entry);
    entry.dwSize = sizeof entry;
    BOOL found = FALSE;
    for (BOOL more = Process32First(snapshot, &entry); more && !found; more = Process32Next(snapshot, &entry))
        found = _stricmp(entry.szExeFile, game_exe) == 0;
    CloseHandle(snapshot);
    return found;
}

static DWORD WINAPI watch_for_game(void *unused) {
    (void)unused;
    for (;;) {
        ULONGLONG real = real_GetTickCount64();
        if (game_is_running()) {
            say("%s is running after %.1f s: the clock is real again, %.1f s ahead",
                game_exe, (real - start_ms) / 1000.0, (real - slowed_ms(real)) / 1000.0);
            break;
        }
        if (real - start_ms >= RELEASE_AFTER_MS) {
            say("%s didn't start in %d minutes: the clock is real again", game_exe, RELEASE_AFTER_MS / 60000);
            break;
        }
        Sleep(LOOK_EVERY_MS);
    }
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
        if (asked > 0 && asked <= 1) rate = asked;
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
    start_ms = real_GetTickCount64();
    real_QueryPerformanceCounter(&start_counter);

    BOOL tick = point_import(common, "KERNEL32.dll", "GetTickCount", (void *)slow_GetTickCount);
    BOOL counter = point_import(common, "KERNEL32.dll", "QueryPerformanceCounter", (void *)slow_QueryPerformanceCounter);
    BOOL time = real_timeGetTime && point_import(common, "WINMM.dll", "timeGetTime", (void *)slow_timeGetTime);
    if (!tick && !counter && !time) {
        say("found none of bfgcommon.dll's clock imports: the clock is left alone");
        return;
    }
    say("bfgcommon.dll's clock runs at %.2f until %s starts (GetTickCount %s, QueryPerformanceCounter %s, timeGetTime %s)",
        rate, game_exe, tick ? "yes" : "no", counter ? "yes" : "no", time ? "yes" : "no");
    HANDLE thread = CreateThread(NULL, 0, watch_for_game, NULL, 0, NULL);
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
