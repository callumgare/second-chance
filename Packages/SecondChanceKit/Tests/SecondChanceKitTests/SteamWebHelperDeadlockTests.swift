import Foundation
import Testing
@testable import ProcessKit
@testable import SecondChanceKit

@Suite("Steam's web helper deadlocked inside Wine (SECOND-CHANCE-9)")
struct SteamWebHelperDeadlockTests {
    /// A `sample` report's call graph, trimmed to the frames that matter, in
    /// its layout: a thread at four spaces, its frames beneath with `+`, `!`,
    /// `:` and `|` marking the tree.
    private func sample(_ threads: String) -> String {
        """
        Analysis of sampling wine (pid 42575) every 1 millisecond
        Process:         wine [42575]

        Call graph:
        \(threads)
        Total number in stack (recursive counted multiple, when >=5):
                5       __wine_syscall_dispatcher  (in ntdll.so) + 405  [0x7ff8]
        """
    }

    private let suspendedInDyld = """
            1000 Thread_82455218: CrBrowserMain
            + 1000 thread_start  (in libsystem_pthread.dylib) + 15  [0x7ff8]
            +   1000 NtQueryVirtualMemory  (in ntdll.so) + 526  [0x7ff8]
            +     1000 dyld4::APIs::dlopen_from(char const*, int, void*)  (in dyld) + 454  [0x7ff8]
            +       1000 dyld4::RuntimeState::notifyLoad()  (in dyld) + 120  [0x7ff8]
            +         1000 _sigtramp  (in libsystem_platform.dylib) + 29  [0x7ff8]
            +           1000 usr1_handler  (in ntdll.so) + 1088  [0x7ff8]
            +             1000 wait_suspend  (in ntdll.so) + 67  [0x7ff8]
            +               1000 server_select  (in ntdll.so) + 605  [0x7ff8]
        """
    private let gpuWaitingForDyld = """
            1000 Thread_82455428: Chrome_InProcGpuThread
            + 1000 thread_start  (in libsystem_pthread.dylib) + 15  [0x7ff8]
            +   1000 NtQueryVirtualMemory  (in ntdll.so) + 526  [0x7ff8]
            +     1000 dyld4::APIs::dlopen_from(char const*, int, void*)  (in dyld) + 454  [0x7ff8]
            +       1000 _os_unfair_lock_lock_slow  (in libsystem_platform.dylib) + 161  [0x7ff8]
        """
    private let samplerWaitingForMemory = """
            1000 Thread_82455277: StackSamplingProfiler
            + 1000 thread_start  (in libsystem_pthread.dylib) + 15  [0x7ff8]
            +   1000 __wine_syscall_dispatcher  (in ntdll.so) + 405  [0x7ff8]
            +     1000 get_basic_memory_info  (in ntdll.so) + 276  [0x7ff8]
            +       1000 _pthread_mutex_firstfit_lock_slow  (in libsystem_pthread.dylib) + 215  [0x7ff8]
            +         1000 _pthread_mutex_firstfit_lock_wait  (in libsystem_pthread.dylib) + 78  [0x7ff8]
        """
    /// The sampler suspending a thread somewhere harmless, as it does many
    /// times a second in a healthy web helper.
    private let suspendedElsewhere = """
            1000 Thread_82455361: Chrome_IOThread
            + 1000 thread_start  (in libsystem_pthread.dylib) + 15  [0x7ff8]
            +   1000 NtRemoveIoCompletion  (in ntdll.so) + 224  [0x7ff8]
            +     1000 server_select  (in ntdll.so) + 605  [0x7ff8]
            +       1000 _sigtramp  (in libsystem_platform.dylib) + 29  [0x7ff8]
            +         1000 usr1_handler  (in ntdll.so) + 1088  [0x7ff8]
            +           1000 wait_suspend  (in ntdll.so) + 67  [0x7ff8]
        """

    @Test("The cycle: a thread suspended inside dyld, one waiting for dyld's lock, and the sampler waiting for Wine's memory lock")
    func deadlock() {
        let finding = SteamWebHelperDeadlock.analyse(sample: sample(suspendedInDyld + "\n" + gpuWaitingForDyld + "\n" + samplerWaitingForMemory))
        #expect(finding.isDeadlock)
        #expect(finding.suspendedInDyld == ["CrBrowserMain"])
        #expect(finding.waitingForDyld == ["Chrome_InProcGpuThread"])
        #expect(finding.waitingForMemoryLock == ["StackSamplingProfiler"])
    }

    @Test("A thread suspended inside dyld with nothing waiting behind it isn't one yet")
    func suspendedAlone() {
        let finding = SteamWebHelperDeadlock.analyse(sample: sample(suspendedInDyld))
        #expect(finding.suspendedInDyld == ["CrBrowserMain"])
        #expect(!finding.isDeadlock)
    }

    @Test("A healthy helper, its sampler suspending a thread outside dyld while another waits for a lock, isn't one")
    func healthy() {
        let finding = SteamWebHelperDeadlock.analyse(sample: sample(suspendedElsewhere + "\n" + gpuWaitingForDyld + "\n" + samplerWaitingForMemory))
        #expect(finding.suspendedInDyld.isEmpty)
        #expect(!finding.isDeadlock)
    }

    @Test("A report with no call graph shows nothing")
    func noCallGraph() {
        #expect(!SteamWebHelperDeadlock.analyse(sample: "sample: process 42575 not found").isDeadlock)
    }

    @Test("The main web helper is the one whose arguments have no --type=")
    func mainHelper() {
        let helper = #"C:\Program Files (x86)\Steam\bin\cef\cef.win64\steamwebhelper.exe"#
        let programs = [
            ProcessList.Entry(pid: 10, command: #"C:\Program Files (x86)\Steam\steam.exe"#),
            ProcessList.Entry(pid: 11, command: helper),
            ProcessList.Entry(pid: 12, command: helper),
            ProcessList.Entry(pid: 13, command: helper),
            ProcessList.Entry(pid: 14, command: helper),
        ]
        let arguments: [pid_t: [String]] = [
            10: [#"C:\Program Files (x86)\Steam\steam.exe"#, "-silent"],
            11: [helper, "--type=gpu-process", "--lang=en-US"],
            // Wine may hand the whole command line over as one argument.
            12: [helper + " --type=renderer --lang=en-US"],
            13: [helper, "-lang=en_US", "-cachedir=C:\\users"],
        ]
        #expect(SteamWebHelperDeadlock.mainHelper(in: programs) { arguments[$0] }?.pid == 13)
        // One whose arguments can't be read (gone) isn't taken for it.
        #expect(SteamWebHelperDeadlock.mainHelper(in: Array(programs.prefix(3)) + [programs[4]]) { arguments[$0] } == nil)
    }
}
