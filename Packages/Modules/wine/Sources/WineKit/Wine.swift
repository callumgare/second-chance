//
//  Wine.swift
//  WineKit
//
//  One Wine and the prefix it runs in: where its programs are, the
//  environment they run with, and running them. Used by Second Chance's
//  build and by the wrapp.

import Foundation
import Logging
import Synchronization
import WrappLogging
import ProcessKit
import WrappFormat

/// Second Chance's lines about running Wine: the same category as the
/// launcher's (WineProcess.swift).
private nonisolated let wineLogger = Logger(label: "au.gare.callum.second-chance.Shared.WineProcess")

/// A wrapp's Wine and the prefix it runs in.
nonisolated public struct Wine: Sendable {
    let wineDir: URL
    let dxmtDir: URL
    let binDir: URL
    public let prefix: URL
    let frameworksDir: URL
    /// More variables for every program run through this Wine, beneath
    /// Second Chance's own: for a game a program the session started earlier
    /// starts, such as a Windows service, whose environment is the
    /// session's (`services.exe` passes its own on), not that of whatever
    /// asked it to act.
    public var sessionVariables: [String: String] = [:]
    /// What this Wine has that Second Chance would otherwise make up for, or
    /// may use (its module.yaml's `has:`, as the wrapp's lock recorded it):
    /// `msync`, `plugin-hook`. Nil when that isn't known, as in a
    /// build's tree, whose lock (an update's) may be another Wine's: then
    /// everything is done as for a Wine with none of them, msync aside,
    /// which is asked for as before (docs/modules.md#what-an-engine-has).
    public var engineHas: Set<String>?

    /// The Windows user name: whose folder under `drive_c/users` the saves are in.
    public static let username = "crossover"

    /// `WINEDEBUG` when `SECOND_CHANCE_WINEDEBUG` is unset: every channel
    /// off except the err class, and the msgbox channel's trace, a line with
    /// each message box's text (`WineMessageBox`). See docs/logging.md.
    public static let defaultWineDebug = "-all,err+all,trace+msgbox"

    /// Whether every program this process runs through Wine stays in the
    /// background: no Dock icon, never brought to the front, its topmost
    /// windows at the normal level (`WINEMAC_ACTIVATION_POLICY=accessory`,
    /// read over the registry by a Wine that has `activation-policy`). For a
    /// host building with nobody at the build, so an installer's window never
    /// covers whatever someone, or a test, has in front. Set on the programs
    /// themselves, never in the host's own environment: an app the host opens
    /// through LaunchServices gets that environment too, and a game opened so
    /// would never come to the front.
    public static let keepsProgramsInBackground = Atomic<Bool>(false)

    /// The Wine bundled in `wrapp`, running in `prefix`: the wrapp's own
    /// unless given another.
    public init(wrapp: URL, prefix: URL? = nil, engineHas: Set<String>? = nil) {
        let layout = WrappLayout(app: wrapp)
        self.wineDir = layout.wine
        self.dxmtDir = layout.dxmt
        self.binDir = wineDir.appendingPathComponent("bin")
        self.prefix = prefix ?? layout.prefix
        self.frameworksDir = layout.frameworks
        self.engineHas = engineHas
    }

    /// Names in a module.yaml's `has:` that this code acts on.
    public enum Has {
        /// CrossOver's msync and esync (Sikarugir's), which WineHQ's builds
        /// don't have: `WINEMSYNC`/`WINEESYNC` are set only for a Wine that may.
        public static let msync = "msync"
        /// The Mac driver loads each dylib `WINEMAC_PLUGINS` names, so
        /// preparing the engine leaves `winemac.so` unpatched and the
        /// in-process helpers come in that way (`pluginVariables`).
        public static let pluginHook = "plugin-hook"
        /// Its Mac driver can hand a program's windows to the app that
        /// started Wine (its host mode, docs/wine.md): `WineHostService`.
        public static let appEmbedded = "app-embedded"
        /// Its host mode reads an event's time on `-[NSEvent timestamp]`'s
        /// clock, as the protocol says, and turns it into Wine's ticks as the
        /// plain driver does. Without it (11.22-macfixes.1), the driver
        /// takes the time for Wine's ticks as it is, a clock that goes on
        /// while the Mac sleeps, so the host sends times on that clock
        /// (`WineWindowHost.timesOnTickClock`).
        public static let hostEventTime = "host-event-time"
    }

    /// The in-process helpers, which a build's Wine executor lays into a
    /// tree's Frameworks and every wrapp's launcher carries.
    static let helpersName = "in_process_helpers.dylib"

    /// `WINEMAC_PLUGINS`, naming the in-process helpers wherever they are:
    /// a Mac driver with the plugin hook loads them from it, before Cocoa
    /// starts, in every process that loads the driver. It's set whatever
    /// the engine (a build's tree doesn't know its engine's `has:`): a
    /// driver without the hook ignores it, and its programs run with no
    /// helpers (docs/wine-in-process-helpers.md#how-they-load).
    var pluginVariables: [String: String] {
        let helpers = frameworksDir.appendingPathComponent(Self.helpersName)
        guard FileManager.default.fileExists(atPath: helpers.path) else { return [:] }
        return ["WINEMAC_PLUGINS": helpers.path]
    }

    /// DXMT's folder, for an app that carries it (`DO wine.dxmt`): our Wine
    /// builds look up the names their stubs hold in system32 (d3d11,
    /// d3d10core, dxgi, winemetal) in `WINEDLLPATH_DXMT` first, so DXMT's
    /// DLLs and its winemetal.so are loaded as Wine's own. Beside the program
    /// they aren't: winemetal loses its Unix half (docs/wine.md#direct3d-10-and-11).
    var dxmtVariables: [String: String] {
        guard FileManager.default.fileExists(atPath: dxmtDir.appendingPathComponent("x86_64-windows").path) else { return [:] }
        return ["WINEDLLPATH_DXMT": dxmtDir.path]
    }

    /// The variables Second Chance sets for Wine, and only those.
    public var variables: [String: String] {
        let dyldFallbackLibraryPath = [
            frameworksDir.appendingPathComponent("moltenvkcx").path,
            wineDir.appendingPathComponent("lib").path,
            wineDir.appendingPathComponent("lib/external").path,
            wineDir.appendingPathComponent("lib64").path,
            frameworksDir.appendingPathComponent("d3dmetal/external").path,
            frameworksDir.path,
            "/opt/wine/lib",
            frameworksDir.appendingPathComponent("GStreamer.framework/Libraries").path,
            "/usr/lib",
            "/usr/libexec",
            "/usr/lib/system",
            "/opt/X11/lib"
        ].joined(separator: ":")

        let originalPath = ProcessInfo.processInfo.environment["PATH"] ?? ""

        // Only Wine's err class by default: it costs a line or two on a
        // healthy run, and it is where Wine names the cause when something
        // fails (a DLL that won't load, no graphics driver outside the GUI
        // session). And each message box's text, a line per box, which is
        // often a game saying why it's about to quit. SECOND_CHANCE_WINEDEBUG replaces it with other channels
        // (e.g. "+seh,+d3d9"). Deliberately not plain WINEDEBUG, which a user
        // may have set in their shell for some other Wine.
        let wineDebug = ProcessInfo.processInfo.environment["SECOND_CHANCE_WINEDEBUG"]
            .flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultWineDebug

        return [
            "WINEPREFIX": prefix.path,
            "WINE": binDir.appendingPathComponent("wine").path,
            "USER": Self.username,
            "WINEDEBUG": wineDebug,
            "PATH": "\(binDir.path):\(originalPath):/opt/local/bin:/opt/local/sbin",
            "DYLD_FALLBACK_LIBRARY_PATH": dyldFallbackLibraryPath,
            "GST_PLUGIN_PATH": gstreamerPlugins.path,
            // This copy's own plugin cache, not the user's shared one, which
            // every other wrapp's GStreamer left stale (GStreamerCache).
            "GST_REGISTRY": gstreamerRegistry.path,
            "WINETRICKS_FALLBACK_LIBRARY_PATH": dyldFallbackLibraryPath,
            // Only Sikarugir's 10.0 wineboot reads this (to keep its dialog
            // hidden); WineHQ's and wine-mac-binaries' builds don't.
            "WINEBOOT_HIDE_DIALOG": "1",
            // winemenubuilder turns each Start menu entry and file association
            // an installer makes into a Linux `.desktop` file in
            // ~/.local/share/applications and ~/.config/menus — outside the
            // wrapp, and of no use on a Mac. Winetricks adds its own overrides
            // to this rather than replacing it.
            "WINEDLLOVERRIDES": "winemenubuilder.exe=d",
            "MVK_CONFIG_RESUME_LOST_DEVICE": "1",
            // MoltenVK logs at info by default: ~160 lines of extension and
            // GPU listings per launch. Its warnings say nothing is wrong
            // either: DXVK growing its descriptor pools set off "VkDescriptorPool
            // exhausted" thousands of times a second (Key Fairy Demo), the
            // wrapp spending half a core logging them. Errors still come through.
            "MVK_CONFIG_LOG_LEVEL": "1",
            "MVK_CONFIG_FULL_IMAGE_VIEW_SWIZZLE": "1",
            "MTL_HUD_ENABLED": "0",
            "MVK_CONFIG_FAST_MATH_ENABLED": "0",
            "DOTNET_EnableWriteXorExecute": "0"
        ].merging(mayHaveMsync ? Self.syncVariables() : [:]) { $1 }
            .merging(Self.keepsProgramsInBackground.load(ordering: .relaxed)
                     ? ["WINEMAC_ACTIVATION_POLICY": "accessory"] : [:]) { $1 }
            .merging(pluginVariables) { $1 }
            .merging(dxmtVariables) { $1 }
            .merging(sessionVariables) { ours, _ in ours }
    }

    /// GStreamer's plugins, which DirectShow and Media Foundation decode
    /// through (an MP3 through MCI): the engine's own when it brings GStreamer
    /// inside Wine (a WineHQ build for macOS), else the wrapper template's,
    /// in Contents/Frameworks (Sikarugir's).
    var gstreamerPlugins: URL {
        let own = wineDir.appendingPathComponent("lib/GStreamer.framework/Libraries/gstreamer-1.0")
        return FileManager.default.fileExists(atPath: own.path)
            ? own : frameworksDir.appendingPathComponent("GStreamer.framework/Libraries/gstreamer-1.0")
    }

    /// `WINEMSYNC` and `WINEESYNC`: how Wine's programs wait on each other
    /// without a round trip to wineserver. Both on, unless
    /// `SECOND_CHANCE_WINE_SYNC` picks `esync` (Wine's msync off) or `none`
    /// (both off, every wait through wineserver) — a debug switch, for telling
    /// a hang in them apart from other causes.
    static func syncVariables(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        switch environment["SECOND_CHANCE_WINE_SYNC"] {
        case "esync": ["WINEESYNC": "1", "WINEMSYNC": "0"]
        case "none": ["WINEESYNC": "0", "WINEMSYNC": "0"]
        default: ["WINEESYNC": "1", "WINEMSYNC": "1"]
        }
    }

    /// Whether this Wine may have msync and esync: unless it's known not to.
    var mayHaveMsync: Bool { engineHas?.contains(Has.msync) ?? true }

    /// What a Wine program runs with: ours over the parent's, less the
    /// parent's `DYLD_*`. Those are the test host's under `xcodebuild test`
    /// (its injected libraries and framework paths), and loaded into Wine they
    /// changed what an installer did. Wine used to start through `/bin/sh`,
    /// which, being protected, never got them, so none ever reached Wine.
    /// Nor does the Big Fish test account (`BIG_FISH_EMAIL`, `BIG_FISH_PASSWORD`)
    /// a test build signs in with: Windows programs can read their environment.
    public var environment: [String: String] {
        ProcessInfo.processInfo.environment
            .filter { !$0.key.hasPrefix("DYLD_") && !Self.withheld.contains($0.key) }
            .merging(variables) { $1 }
    }

    /// What a Wine program is never given from Second Chance's environment.
    static let withheld: Set<String> = ["BIG_FISH_EMAIL", "BIG_FISH_PASSWORD"]

    /// `export NAME='value'` lines for `variables`, sorted: pasted into a
    /// shell, they run Wine by hand against this prefix. Wine's own folder
    /// is first on their PATH.
    public var shellExports: String {
        variables.sorted { $0.key < $1.key }
            .map { "export \($0.key)='\($0.value.replacingOccurrences(of: "'", with: "'\\''"))'" }
            .joined(separator: "\n")
    }
}
