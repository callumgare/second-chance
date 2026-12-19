//
//  InfoWindowView.swift
//  WrappTemplate
//
//  SwiftUI view for the info/warning window shown during game launch.

import SwiftUI
import Combine
import Logging
import SecondChanceKit
import SecondChanceReporting

private nonisolated let infoWindowLogger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.InfoWindow")

class InfoWindowViewModel: ObservableObject {
    enum Phase {
        case warning
        case loading
        /// `explanation` is set for a game that quit unexpectedly rather than crashing.
        case error(exitCode: Int32, explanation: String?)
        /// The person quit a launch that seemed stuck, and its report is
        /// being sent (or asked about) before the wrapp quits.
        case gaveUp
        /// The wrapp is quitting, and it's taking a moment: shown once a quit
        /// has run for `QuitStep.showAfter`, and updated as it gets firmer.
        case quitting(QuitStep)
        /// The game, running, has stopped drawing while in front of the
        /// player: it seems to have frozen (`FreezeWatch`). Keep Waiting or
        /// Quit.
        case frozen
        /// The person quit a game that had frozen, and its report is being
        /// sent (or asked about) before the wrapp quits.
        case gaveUpFrozen
        /// The game has started, after its settings file couldn't be read
        /// and was put back or reset (`gameSettingsRepair`): the window
        /// stays up to say so, over the game, until OK.
        case gameSettingsRepaired
    }

    /// How far a quit has got, from asking the game nicely to making it stop.
    nonisolated enum QuitStep: Equatable, Sendable {
        /// Waiting for the game, and the rest of it in the background, to
        /// finish closing by itself.
        case closing
        /// Waiting for Steam to close, which saves its sign-in on the way.
        case closingSteam
        /// The game is taking longer than usual, so it has been asked to stop.
        case stopping
        /// It still hasn't, so it is being made to.
        case forcing

        /// The step for how firmly Wine is being ended.
        init(_ step: WineServer.ShutdownStep) {
            switch step {
            case .waiting: self = .closing
            case .stopping: self = .stopping
            case .killing: self = .forcing
            }
        }

        /// How long a quit runs before the window says so: most finish
        /// sooner, and a window flashing up as the game closes would only
        /// puzzle.
        static let showAfter: TimeInterval = 6

        func message(gameTitle: String) -> String {
            switch self {
            case .closing, .stopping, .forcing: return "Closing \(gameTitle)…"
            case .closingSteam: return "Closing Steam…"
            }
        }

        var detail: String {
            switch self {
            case .closing: return "It's taking a little longer than usual to close."
            case .closingSteam: return "Steam is saving your sign-in for next time."
            case .stopping: return "It's taking longer than usual to close, so it's being asked to stop."
            case .forcing: return "It isn't closing by itself, so it's being made to stop."
            }
        }
    }

    @Published var phase: Phase
    @Published private(set) var stage: LoadingStage
    @Published var showSlowLoadingNote = false
    @Published var showSuspectedHang = false
    @Published var dontShowAgain = false
    /// Steam slow or stuck signing in (`SteamStallPolicy`): shown in place of
    /// the stage's own slow and possible-failure notes.
    @Published var steamNotice: SteamSignInNotice?
    /// What was done about the game's settings file before this launch,
    /// which couldn't be read (`HerSettingsFile`): said as the game loads,
    /// and once it has, until OK.
    @Published var gameSettingsRepair: HerSettingsFile.Repair?

    let saveWarningEnabled: Bool
    let gameSlug: String
    let gameTitle: String
    /// The failed launch's report, for the error screen.
    let failureReport = FailureReportModel()
    var onConfirm: (() -> Void)?
    /// Where I Understand is drawn, in the hosting view's coordinates (top-left
    /// origin, as the hosting view is flipped), so
    /// WrappPuppeteer can click it through the wrapp (PuppetServer).
    var confirmButtonFrame: CGRect = .zero
    /// Set when the game could be started without Steam instead (see
    /// `GameConfig.hasFallback`, the launch's `--fallback`): offered when the launch fails, or
    /// may have.
    var onLaunchWithoutSteam: (() -> Void)?
    /// What to do about the last session's Wine, still running: offered once
    /// `.lastSessionClosing` has taken longer than usual.
    var onLastSessionChoice: ((LastSessionChoice) -> Void)?
    /// Sign in to Steam afresh, offered once Steam is stuck signing in.
    var onSignInToSteamAfresh: (() -> Void)?
    /// Stop this launch and start the game again, offered whenever the
    /// launch may have failed.
    var onTryAgain: (() -> Void)?
    /// Told when the window starts saying the launch may have failed, so a
    /// diagnostics bundle catches what is stuck while it still is.
    var onPossibleFailure: (() -> Void)?

    enum LastSessionChoice {
        case stopItAndContinue, continueAnyway, dontStart
    }

    private(set) var gameHasLoaded = false
    /// The current stage's clock, while the loading content shows.
    private var clock: LoadingClock?
    /// Checks `clock` once a second.
    private var clockTimer: Timer?
    private var quitWhenReported: AnyCancellable?

    /// Reports the launch as stuck, for `giveUpIfStuck`: the report and its
    /// sending.
    var reportStuckLaunch: (() -> (FailureReport, Task<ReportOutcome, Never>))?
    /// Reports a launch that has seemed stuck for `stuckReportAfter`, and
    /// carries on: whether it was sent. Once sent, a quit doesn't report it again.
    var reportStuckLaunchWithoutQuitting: (() -> Bool)?
    /// Reports the game as frozen, for `giveUpIfFrozen`: the report and its
    /// sending.
    var reportFreeze: (() -> (FailureReport, Task<ReportOutcome, Never>))?
    /// Whether the frozen game's report has gone, at a quit: once only.
    private var freezeReported = false
    /// Hides the frozen notice, for Keep Waiting.
    var onKeepWaiting: (() -> Void)?
    /// Closes the notice that the game's settings were put back or reset.
    var onGameSettingsSeen: (() -> Void)?
    /// How long into loading a launch that seems stuck is reported by itself.
    static let stuckReportAfter: TimeInterval = 5 * 60
    /// When the loading content first showed.
    private var loadingSince: Date?
    /// Whether the stuck launch's report has been tried (`stuckReportAfter`),
    /// and whether it went.
    private var stuckReportTried = false
    private var stuckLaunchReported = false

    /// A newer Second Chance than the one that built this wrapp, once a
    /// failure has looked for one and found it.
    @Published var newerRelease: ReleaseVersion?
    /// The Second Chance that built this wrapp.
    let builtWith = NewerRelease.runningVersion()
    private var newerReleaseCheck: Task<Void, Never>?

    init(stage: LoadingStage, saveWarningEnabled: Bool, gameSlug: String = "nancy-drew", gameTitle: String = "the game") {
        self.stage = stage
        self.saveWarningEnabled = saveWarningEnabled
        self.gameSlug = gameSlug
        self.gameTitle = gameTitle
        self.phase = saveWarningEnabled ? .warning : .loading
    }

    func confirm() {
        phase = .loading
        startStageTimers()
        onConfirm?()
    }

    /// Move on to `stage`, starting its clock afresh: a note or warning about
    /// the previous stage doesn't carry over.
    func setStage(_ stage: LoadingStage) {
        guard stage != self.stage else { return }
        if stage.logName != self.stage.logName {
            infoWindowLogger.debug("[Loading] Stage: \(stage.logName)")
        }
        self.stage = stage
        guard case .loading = phase else { return }
        startStageTimers()
    }

    /// Start the current stage's clock afresh: the slow note, then the
    /// possible failure, as the stage's `LoadingClock` judges them.
    func startStageTimers() {
        if loadingSince == nil { loadingSince = Date() }
        stopTimer()
        showSlowLoadingNote = false
        showSuspectedHang = false
        clock = LoadingClock(stage: stage)
        clock?.heavyLoad = heavyLoad != nil
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkClock() }  // on the main run loop
        }
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    /// A sign the launch is still getting somewhere. Main thread only.
    func noteProgress(_ sign: LaunchProgressSign) {
        clock?.note(sign)
    }

    /// How long the launch has gone without a sign of progress that counts
    /// in the current stage (`LoadingClock`), a new stage being one: nil
    /// before the loading content shows and once the game has loaded.
    var secondsWithoutProgress: TimeInterval? {
        guard let clock, !gameHasLoaded else { return nil }
        return Date().timeIntervalSince(clock.lastProgress)
    }

    /// Set while the Mac is too busy for the game to start promptly: the
    /// stage gets longer before it may count as failed.
    @Published var heavyLoad: SystemLoadReading? {
        didSet { clock?.heavyLoad = heavyLoad != nil }
    }

    private func checkClock() {
        guard let clock else { return }
        let ran = Int(Date().timeIntervalSince(clock.started))
        if !showSlowLoadingNote, clock.isSlow() {
            showSlowLoadingNote = true
            infoWindowLogger.notice("[Loading] \(stage.subject) is taking longer than usual: \(ran)s into \(stage.logName)")
        }
        // Stays up once shown, until the next stage: a stalled launch that
        // stirs again isn't proof it will finish.
        if !showSuspectedHang, clock.mayHaveFailed() {
            showSuspectedHang = true
            let quiet = Int(Date().timeIntervalSince(clock.lastProgress))
            let load = clock.heavyLoad ? " (the Mac is heavily loaded)" : ""
            infoWindowLogger.warning("[Loading] Possible launch failure: \(ran)s into \(stage.logName), no sign of progress for \(quiet)s\(load)")
            onPossibleFailure?()
            if stage != .lastSessionClosing {
                checkForNewerRelease()
            }
        }
        // Reported by itself after a while, as most people who meet a stuck
        // launch walk away rather than quit it while it says so.
        if showSuspectedHang, !stuckReportTried, let since = loadingSince,
           Date().timeIntervalSince(since) >= Self.stuckReportAfter {
            stuckReportTried = true
            stuckLaunchReported = reportStuckLaunchWithoutQuitting?() ?? false
        }
    }

    func showError(exitCode: Int32, explanation: String? = nil) {
        stopTimer()
        phase = .error(exitCode: exitCode, explanation: explanation)
        checkForNewerRelease()
    }

    /// Look for a newer Second Chance, once: a launch that fails may be fixed
    /// in it. Only on a failure, so a launch that works asks nothing of the
    /// network.
    func checkForNewerRelease() {
        guard newerReleaseCheck == nil else { return }
        newerReleaseCheck = Task { @MainActor [weak self] in
            let newer = await NewerRelease.check()
            self?.newerRelease = newer
        }
    }

    /// Quitting while the possible-failure note is up: report the launch as
    /// stuck, then quit once the report has gone or been declined. Returns
    /// whether it did, in which case this quit should wait for that one.
    func giveUpIfStuck() -> Bool {
        guard case .loading = phase, showSuspectedHang, !gameHasLoaded, !stuckLaunchReported,
              FailureReporter.isEnabled, let reportStuckLaunch else { return false }
        stopTimer()
        let (report, sending) = reportStuckLaunch()
        failureReport.track(report, sending: sending)
        phase = .gaveUp
        checkForNewerRelease()
        quitOnceReported()
        return true
    }

    /// Quitting while the game is frozen: report it, then quit once the
    /// report has gone or been declined. Returns whether it did, in which
    /// case this quit should wait for that one. Whether the game is frozen
    /// is the caller's to say (`GameLauncher.isFrozen`).
    func giveUpIfFrozen() -> Bool {
        guard !freezeReported, FailureReporter.isEnabled, let reportFreeze else { return false }
        freezeReported = true
        stopTimer()
        let (report, sending) = reportFreeze()
        failureReport.track(report, sending: sending)
        phase = .gaveUpFrozen
        checkForNewerRelease()
        quitOnceReported()
        return true
    }

    /// Quit again once the report the window shows has gone, or been
    /// declined.
    private func quitOnceReported() {
        quitWhenReported = failureReport.$outcome
            .receive(on: DispatchQueue.main)
            .sink { outcome in
                // Scheduled rather than called: this runs in a main-queue job,
                // which a quit that waits for cleanup would wait on for ever.
                switch outcome {
                case .sent:
                    // Long enough to read that it was sent, rather than flash.
                    NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 1)
                case .declined, .disabled:
                    NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
                case .askingHowDetailed, .awaitingChoice, nil:
                    break
                }
            }
    }

    func markGameLoaded() {
        gameHasLoaded = true
        stopTimer()
    }

    func stopTimer() {
        clockTimer?.invalidate()
        clockTimer = nil
        clock = nil
    }
}

/// Laid out as an NSAlert is: the wrapp's icon on the left, then a bold
/// message, smaller informative text, and the buttons along the bottom
/// right (a checkbox, or the log buttons, bottom left).
extension InfoWindowViewModel.Phase {
    /// The error and gave-up phases, which badge the icon.
    var isFailure: Bool {
        switch self {
        case .error, .gaveUp, .frozen, .gaveUpFrozen: return true
        case .warning, .loading, .quitting, .gameSettingsRepaired: return false
        }
    }

    /// The window that says the game is closing.
    var isQuitting: Bool {
        if case .quitting = self { return true }
        return false
    }
}

struct InfoWindowView: View {
    @ObservedObject var viewModel: InfoWindowViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            icon

            VStack(alignment: .leading, spacing: 10) {
                switch viewModel.phase {
                case .warning:
                    warningContent
                case .loading:
                    loadingContent
                case .error(let exitCode, let explanation):
                    errorContent(exitCode: exitCode, explanation: explanation)
                case .gaveUp:
                    gaveUpContent
                case .quitting(let step):
                    quittingContent(step)
                case .frozen:
                    frozenContent
                case .gaveUpFrozen:
                    gaveUpFrozenContent
                case .gameSettingsRepaired:
                    gameSettingsRepairedContent
                }
            }
            // A lone line of loading text sits level with the icon's middle
            // rather than its top, where it would look stranded.
            .frame(maxWidth: .infinity, minHeight: centresLoadingMessage ? Self.iconSize : nil, alignment: .leading)
        }
        .padding(20)
        .frame(width: Self.width)
        .fixedSize(horizontal: true, vertical: true)
        .coordinateSpace(name: Self.rootSpace)
        .onAppear {
            if case .loading = viewModel.phase {
                viewModel.startStageTimers()
            }
        }
    }

    /// Room for four buttons on one row (Show Log, Save Log…, Quit, Launch
    /// Directly), which newer versions of macOS draw wider.
    static let width: CGFloat = 520

    /// The whole view, which fills the window's hosting view: what
    /// `confirmButtonFrame` is measured in.
    static let rootSpace = "info-window"

    static let iconSize: CGFloat = 64

    /// Loading, with nothing yet beneath the stage's message.
    private var centresLoadingMessage: Bool {
        guard case .loading = viewModel.phase else { return false }
        return viewModel.stage.detail == nil && viewModel.stage.progress == nil
    }

    /// The wrapp's icon, with a caution badge once the game has failed, as
    /// a critical alert's is.
    private var icon: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .frame(width: Self.iconSize, height: Self.iconSize)
            .overlay(alignment: .bottomTrailing) {
                if viewModel.phase.isFailure {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black, .yellow)
                        .font(.system(size: 26))
                        .offset(x: 4, y: 4)
                }
            }
            // After the overlay, so the badge is hidden too: the window's
            // text says what went wrong.
            .accessibilityHidden(true)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func informative(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Warning

    private var warningContent: some View {
        Group {
            message("Save your progress often")

            informative("This game was not designed to run on modern systems, so saving regularly is recommended to avoid losing progress if it crashes.")

            HStack {
                Toggle("Don't show this again", isOn: $viewModel.dontShowAgain)
                    .toggleStyle(.checkbox)
                    .font(.callout)

                Spacer()

                Button("I Understand") {
                    viewModel.confirm()
                }
                .accessibilityIdentifier("save-regularly-warning-confirm")
                .keyboardShortcut(.defaultAction)
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { viewModel.confirmButtonFrame = proxy.frame(in: .named(Self.rootSpace)) }
                        .onChange(of: proxy.frame(in: .named(Self.rootSpace))) { _, frame in viewModel.confirmButtonFrame = frame }
                })
            }
            .padding(.top, 6)
        }
    }

    // MARK: - Quitting

    private func quittingContent(_ step: InfoWindowViewModel.QuitStep) -> some View {
        Group {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                message(step.message(gameTitle: viewModel.gameTitle))
                    .accessibilityIdentifier("quitting-message")
            }
            informative(step.detail)
        }
    }

    // MARK: - Loading

    /// The spinner stays up for as long as the launch is still going: a
    /// launch that has definitely failed (the game or its launcher exited)
    /// shows the error content instead, so while this shows, the game may
    /// yet start.
    private var loadingContent: some View {
        Group {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                message(viewModel.showSuspectedHang ? viewModel.stage.messageOnceStalled ?? viewModel.stage.message : viewModel.stage.message)
                    .accessibilityIdentifier("loading-message")
            }

            if let detail = viewModel.stage.detail {
                informative(detail)
            }

            gameSettingsNote
                .accessibilityIdentifier("game-settings-repaired-loading")

            if let progress = viewModel.stage.progress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(progress.doneKB), total: Double(progress.totalKB))
                        .accessibilityIdentifier("loading-progress")
                    if let text = viewModel.stage.progressText {
                        Text(text)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            // On a heavily loaded Mac a long wait is expected, not a sign the
            // launch failed: say why instead.
            if let notice = viewModel.steamNotice {
                steamNoticeView(notice)
            } else if viewModel.stage == .lastSessionClosing {
                if viewModel.showSuspectedHang {
                    lastSessionNote
                }
            } else if let load = viewModel.heavyLoad {
                // The busy Mac explains a slow start; the clock has already
                // given the stage longer for it, so past that it may still
                // have failed, and the player should know (and can say so).
                heavyLoadNote(load)
                if viewModel.showSuspectedHang {
                    possibleFailureNote
                }
            } else if viewModel.showSuspectedHang {
                possibleFailureNote
            } else if viewModel.showSlowLoadingNote {
                informative("This is taking longer than usual.")
            }
        }
    }

    private func caution(_ title: String) -> some View {
        Label {
            Text(title).fontWeight(.semibold)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
        }
        .font(.callout)
    }

    /// What `SteamSignInNotice` says, as Second Chance's progress screen
    /// does: a countdown while Steam will be started again by itself, and
    /// once it's stuck the offer to sign in afresh.
    private func steamNoticeView(_ notice: SteamSignInNotice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            caution(notice.title)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                informative(notice.detail(now: context.date))
                    .monospacedDigit()
            }

            if notice == .stuck {
                buttonBar {
                    Button(SteamSignInNotice.signInAgainButton) {
                        viewModel.steamNotice = nil
                        viewModel.onSignInToSteamAfresh?()
                    }
                }
            }
        }
        .accessibilityIdentifier("steam-sign-in-notice")
    }

    private var possibleFailureNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            caution("The game may not be starting")

            informative(viewModel.stage.possibleFailureText(canTryAgain: viewModel.onTryAgain != nil))
                .textSelection(.enabled)

            newerReleaseNote

            launchWithoutSteamNote

            buttonBar {
                failureButtons(stillTrying: true)
            }
        }
        .accessibilityIdentifier("possible-launch-failure")
    }

    /// The last session's Wine is taking longer than usual to close: what the
    /// launch's alert used to ask. It goes away by itself if Wine closes
    /// before anyone answers.
    private var lastSessionNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            informative("Part of the game is still running in the background from the last time it was played, "
                + "which can stop it starting again properly. If the game window is not still up allowing you to save "
                + "(if you didn't save when it last quit) then pressing \"Stop Previous and Continue\" is probably your best bet.")

            // On one row when they fit, Quit apart at the leading edge;
            // newer macOS draws buttons wider, and a row too wide would push
            // the window's text out of it.
            ViewThatFits(in: .horizontal) {
                HStack {
                    lastSessionQuitButton
                    Spacer()
                    lastSessionCarryOnButtons
                }
                VStack(alignment: .trailing) {
                    lastSessionQuitButton
                    lastSessionCarryOnButtons
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.top, 6)
        }
        .accessibilityIdentifier("last-session-closing")
    }

    private var lastSessionQuitButton: some View {
        Button("Quit") { viewModel.onLastSessionChoice?(.dontStart) }
            .keyboardShortcut(.cancelAction)
            .fixedSize()
    }

    @ViewBuilder
    private var lastSessionCarryOnButtons: some View {
        Button("Continue Anyway") { viewModel.onLastSessionChoice?(.continueAnyway) }
            .fixedSize()
        Button("Stop Previous and Continue") { viewModel.onLastSessionChoice?(.stopItAndContinue) }
            .keyboardShortcut(.defaultAction)
            .fixedSize()
    }

    /// The log buttons at the leading edge and `actions` at the trailing
    /// one, on one row when they fit, else with the log buttons on a row
    /// of their own above, so that no button's title is cut short.
    private func buttonBar(@ViewBuilder actions: () -> some View) -> some View {
        let logButtons = LogActionButtons(logWindowTitle: "Game Log", saveFileNamePrefix: "nancy-drew-\(viewModel.gameSlug)")
            .fixedSize()
        let actions = HStack { actions() }.fixedSize()
        return ViewThatFits(in: .horizontal) {
            HStack {
                logButtons
                Spacer()
                actions
            }
            VStack(alignment: .leading, spacing: 12) {
                logButtons
                HStack {
                    Spacer()
                    actions
                }
            }
        }
        .padding(.top, 6)
    }

    /// For a game that can run without Steam, the offer to.
    @ViewBuilder
    private var launchWithoutSteamNote: some View {
        if viewModel.onLaunchWithoutSteam != nil {
            informative("You can start the game without Steam instead. Your saves stay on this Mac either way, but this time they won't sync with Steam Cloud.")
        }
    }

    /// Quit, and for a game that can run without Steam, Start Without Steam
    /// as the default. While the launch is `stillTrying` it may yet work, so
    /// Return doesn't quit it: Quit takes Escape instead.
    @ViewBuilder
    private func failureButtons(stillTrying: Bool) -> some View {
        Button("Quit") {
            NSApp.terminate(nil)
        }
        // The default only as the one way on from a launch that has failed.
        .keyboardShortcut(!stillTrying && viewModel.onLaunchWithoutSteam == nil ? .defaultAction : .cancelAction)
        if stillTrying, let tryAgain = viewModel.onTryAgain {
            Button("Try Again", action: tryAgain)
                .keyboardShortcut(viewModel.onLaunchWithoutSteam == nil ? .defaultAction : nil)
                .accessibilityIdentifier("try-again")
        }
        if let launchWithoutSteam = viewModel.onLaunchWithoutSteam {
            Button("Start Without Steam", action: launchWithoutSteam)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("launch-without-steam")
        }
    }

    private func heavyLoadNote(_ load: SystemLoadReading) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            caution("Your Mac is very busy")
            informative(Self.heavyLoadMessage(load))
        }
        .accessibilityIdentifier("heavy-load-warning")
    }

    /// For players, so names the programs rather than counting cores (the
    /// log has the numbers).
    static func heavyLoadMessage(_ load: SystemLoadReading) -> String {
        let names = load.topPrograms.map(\.name)
        let who = names.isEmpty
            ? "Other programs are using most of your Mac's processing power right now."
            : "Other programs (\(names.joined(separator: ", "))) are using most of your Mac's processing power right now."
        return "\(who) The game may take several minutes to start, and may not start at all. Quitting some of them will help."
    }

    /// When a newer Second Chance is out, the suggestion that it may fix
    /// this: a wrapp never updates itself, so the game has to be set up again.
    @ViewBuilder
    private var newerReleaseNote: some View {
        if let newer = viewModel.newerRelease {
            informative(Self.newerReleaseMessage(newer, builtWith: viewModel.builtWith))
                .accessibilityIdentifier("newer-release")
        }
    }

    static func newerReleaseMessage(_ newer: ReleaseVersion, builtWith: ReleaseVersion?) -> String {
        let versions = builtWith.map { "This game was set up with version \($0.shortVersion), and version \(newer.shortVersion) is now out." }
            ?? "Version \(newer.shortVersion) is now out."
        return "A newer Second Chance may fix this. \(versions) "
            + "Update Second Chance, then use it to set up this game again."
    }

    // MARK: - Gave up

    private var gaveUpContent: some View {
        Group {
            message("\(viewModel.stage.subject) didn't start")
            informative("It was still trying to start when you quit.")
            newerReleaseNote
            FailureReportCallout(model: viewModel.failureReport)
        }
    }

    // MARK: - Game settings

    /// What was done about the game's settings file, for the player: whole
    /// sentences for each case. Nil for a file left as it was, which never
    /// gets this far.
    private func gameSettingsText(_ repair: HerSettingsFile.Repair) -> String? {
        switch repair {
        case .restored:
            return String(localized: """
                This can happen if the game was closed while it was saving them. They've been put back as they were \
                the last time you played. Your saved games are fine.
                """)
        case .reset:
            return String(localized: """
                This can happen if the game was closed while it was saving them. They've been reset, so you may \
                need to choose your options again. Your saved games are fine.
                """)
        case .couldntMove:
            return nil
        }
    }

    /// Said as the game starts, and once it has, until OK.
    private var gameSettingsNote: some View {
        Group {
            if let repair = viewModel.gameSettingsRepair, let text = gameSettingsText(repair) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "\(viewModel.gameTitle) couldn't read its settings"))
                        .font(.callout)
                        .fontWeight(.semibold)
                    informative(text)
                }
            }
        }
    }

    private var gameSettingsRepairedContent: some View {
        Group {
            message(String(localized: "\(viewModel.gameTitle) couldn't read its settings"))
                .accessibilityIdentifier("game-settings-repaired")
            if let repair = viewModel.gameSettingsRepair, let text = gameSettingsText(repair) {
                informative(text)
            }
            HStack {
                Spacer()
                Button("OK") {
                    viewModel.onGameSettingsSeen?()
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("game-settings-repaired-ok")
            }
            .padding(.top, 6)
        }
    }

    // MARK: - Frozen

    private var frozenContent: some View {
        Group {
            message(String(localized: "\(viewModel.gameTitle) seems to have stopped responding"))
                .accessibilityIdentifier("game-frozen")
            informative(String(localized: """
                It hasn't moved for a while. It may carry on by itself, so you can keep waiting, or quit it. \
                If you quit, anything since you last saved will be lost.
                """))
            buttonBar {
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("frozen-quit")
                Button("Keep Waiting") {
                    viewModel.onKeepWaiting?()
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("frozen-keep-waiting")
            }
        }
    }

    private var gaveUpFrozenContent: some View {
        Group {
            message(String(localized: "\(viewModel.gameTitle) stopped responding"))
            informative(String(localized: "It still wasn't responding when you quit."))
            newerReleaseNote
            FailureReportCallout(model: viewModel.failureReport)
        }
    }

    // MARK: - Error

    private func errorContent(exitCode: Int32, explanation: String?) -> some View {
        Group {
            // The exit code is for the log and the report, not the player.
            message(explanation == nil ? "The game stopped unexpectedly" : "The game quit unexpectedly")
                .textSelection(.enabled)

            informative(explanation ?? (viewModel.gameHasLoaded
                ? "It stopped suddenly while it was running."
                : "It stopped before it could open. Try opening it again."))
                .textSelection(.enabled)

            newerReleaseNote

            FailureReportCallout(model: viewModel.failureReport)

            HiddenUntilReportAnswered(model: viewModel.failureReport) {
                launchWithoutSteamNote
            }

            buttonBar {
                HiddenUntilReportAnswered(model: viewModel.failureReport) {
                    failureButtons(stillTrying: false)
                }
            }
        }
    }
}

#Preview("Warning") {
    InfoWindowView(viewModel: InfoWindowViewModel(stage: .startingGame(title: "Stay Tuned for Danger"), saveWarningEnabled: true))
        .frame(width: InfoWindowView.width)
}

#Preview("Heavy load") {
    InfoWindowView(viewModel: {
        let vm = InfoWindowViewModel(stage: .startingGame(title: "Stay Tuned for Danger"), saveWarningEnabled: false)
        vm.heavyLoad = SystemLoadReading(
            otherCores: 7.4, fastCores: 8,
            topPrograms: [.init(name: "Google Chrome", cores: 4), .init(name: "node", cores: 2)]
        )
        return vm
    }())
    .frame(width: InfoWindowView.width)
}

#Preview("Possible launch failure, through Steam") {
    InfoWindowView(viewModel: {
        let vm = InfoWindowViewModel(stage: .steamStartingGame(title: "Curse of Blackmoor Manor"), saveWarningEnabled: false)
        vm.showSuspectedHang = true
        return vm
    }())
    .frame(width: InfoWindowView.width)
}

#Preview("Possible launch failure, can launch without Steam") {
    InfoWindowView(viewModel: {
        let vm = InfoWindowViewModel(stage: .steamStartingGame(title: "Danger on Deception Island"), saveWarningEnabled: false)
        vm.onLaunchWithoutSteam = {}
        vm.showSuspectedHang = true
        return vm
    }())
    .frame(width: InfoWindowView.width)
}

#Preview("Heavy load past the possible-failure point, can launch without Steam") {
    InfoWindowView(viewModel: {
        let vm = InfoWindowViewModel(stage: .steamStartingGame(title: "Danger on Deception Island"), saveWarningEnabled: false)
        vm.onLaunchWithoutSteam = {}
        vm.showSuspectedHang = true
        vm.heavyLoad = SystemLoadReading(
            otherCores: 7.4, fastCores: 8,
            topPrograms: [.init(name: "Google Chrome", cores: 4), .init(name: "node", cores: 2)]
        )
        return vm
    }())
    .frame(width: InfoWindowView.width)
}

#Preview("Last session still closing") {
    InfoWindowView(viewModel: {
        let vm = InfoWindowViewModel(stage: .lastSessionClosing, saveWarningEnabled: false)
        vm.showSuspectedHang = true
        return vm
    }())
    .frame(width: InfoWindowView.width)
}

#Preview("Closing, being made to stop") {
    InfoWindowView(viewModel: {
        let vm = InfoWindowViewModel(stage: .startingGame(title: "Stay Tuned for Danger"), saveWarningEnabled: false,
                                     gameTitle: "Stay Tuned for Danger")
        vm.phase = .quitting(.forcing)
        return vm
    }())
    .frame(width: InfoWindowView.width)
}

#Preview("Frozen") {
    InfoWindowView(viewModel: {
        let vm = InfoWindowViewModel(stage: .startingGame(title: "Key Fairy"), saveWarningEnabled: false, gameTitle: "Key Fairy")
        vm.phase = .frozen
        return vm
    }())
    .frame(width: InfoWindowView.width)
}

#Preview("Error") {
    InfoWindowView(viewModel: {
        let vm = InfoWindowViewModel(stage: .startingGame(title: "Stay Tuned for Danger"), saveWarningEnabled: false)
        vm.phase = .error(exitCode: 1, explanation: nil)
        return vm
    }())
    .frame(width: InfoWindowView.width)
}

#Preview("Error, with a newer Second Chance out") {
    InfoWindowView(viewModel: {
        let vm = InfoWindowViewModel(stage: .startingGame(title: "Stay Tuned for Danger"), saveWarningEnabled: false)
        vm.phase = .error(exitCode: 1, explanation: nil)
        vm.newerRelease = ReleaseVersion(shortVersion: "0.9.0", build: 400)
        return vm
    }())
    .frame(width: InfoWindowView.width)
}

#Preview("Quit unexpectedly") {
    InfoWindowView(viewModel: {
        let vm = InfoWindowViewModel(stage: .startingGame(title: "The White Wolf of Icicle Creek"), saveWarningEnabled: false)
        vm.phase = .error(exitCode: 0, explanation: "The game asked for a screen setting this Mac doesn't have, and quit when it couldn't have it.")
        return vm
    }())
    .frame(width: InfoWindowView.width)
}
