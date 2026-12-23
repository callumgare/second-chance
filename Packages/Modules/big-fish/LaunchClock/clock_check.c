// SPDX-License-Identifier: MIT
//
// Checks the launch clock never steps back, which would end bfgcommon.dll's
// waits at once (launch_clock.c's clock section). A console program, run by
// hand under any Wine after changing the clock; exits 1 if it does:
//   i686-w64-mingw32-gcc -O2 -o clock_check.exe clock_check.c -lwinmm -Wl,--enable-stdcall-fixup
//   wine clock_check.exe

#include "launch_clock.c"

// bfgcommon.dll's own wait: `while (timeGetTime() - start < 30000) Sleep(10)`.
static int waits_ended_early(int waits, int looks) {
    int early = 0;
    for (int i = 0; i < waits; i++) {
        DWORD start = slow_timeGetTime();
        for (int n = 0; n < looks; n++) {
            if (slow_timeGetTime() - start >= 30000) { early++; break; }
            Sleep(10);
        }
    }
    return early;
}

static volatile LONG stop, time_back, tick_back, counter_back;

static DWORD WINAPI read_clocks(void *unused) {
    (void)unused;
    DWORD time = slow_timeGetTime(), tick = slow_GetTickCount();
    LARGE_INTEGER counter, next_counter;
    slow_QueryPerformanceCounter(&counter);
    while (!stop) {
        DWORD next = slow_timeGetTime();
        if ((LONG)(next - time) < 0) InterlockedIncrement(&time_back);
        time = next;
        next = slow_GetTickCount();
        if ((LONG)(next - tick) < 0) InterlockedIncrement(&tick_back);
        tick = next;
        slow_QueryPerformanceCounter(&next_counter);
        if (next_counter.QuadPart < counter.QuadPart) InterlockedIncrement(&counter_back);
        counter = next_counter;
    }
    return 0;
}

int main(void) {
    HMODULE kernel32 = GetModuleHandleA("kernel32.dll");
    start_clock(kernel32, LoadLibraryA("winmm.dll"));
    set_speed(rate);
    int early = waits_ended_early(400, 5);
    printf("%d of 400 waits ended early with the clock creeping\n", early);

    HANDLE readers[4];
    for (int i = 0; i < 4; i++) readers[i] = CreateThread(NULL, 0, read_clocks, NULL, 0, NULL);
    for (int i = 0; i < 2000; i++) {
        set_speed(i & 1 ? rate : 1);
        if (i % 10 == 0) Sleep(1);
    }
    stop = 1;
    WaitForMultipleObjects(4, readers, TRUE, 5000);
    printf("steps back while its speed changes: timeGetTime %ld, GetTickCount %ld, QueryPerformanceCounter %ld\n",
           time_back, tick_back, counter_back);
    return early || time_back || tick_back || counter_back;
}
