//
//  FailureReportModel.swift
//  Shared
//
//  The failure report an error screen is showing, for `FailureReportCallout`:
//  whether it was sent and as what, the first-failure question of how
//  detailed to send it, the Manual choice, and a comment to add. The build's
//  error screen and a wrapp's error window each own one.

import Foundation
import Combine

@MainActor
public final class FailureReportModel: ObservableObject {
    /// The failure on screen, if anything has failed.
    @Published private(set) var report: FailureReport?
    /// What became of it: nil while it is being sent.
    @Published public private(set) var outcome: ReportOutcome?
    /// Whether the person sent a comment about this failure.
    @Published private(set) var commentSent = false
    /// Set while the report goes basic because the person quit without
    /// answering how detailed to send it.
    @Published private(set) var sendingBeforeQuit = false

    private let preferencesDirectory: URL
    private var quitObserver: AnyCancellable?
    private var settingsObserver: AnyCancellable?

    public init(preferencesDirectory: URL = ReportingPreferences.defaultDirectory) {
        self.preferencesDirectory = preferencesDirectory
        quitObserver = NotificationCenter.default.publisher(for: FailureReporter.sendingUnansweredOnQuit)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self, let id = note.object as? UUID, self.report?.id == id else { return }
                self.outcome = nil
                self.sendingBeforeQuit = true
            }
        settingsObserver = DistributedNotificationCenter.default()
            .publisher(for: ReportingPreferences.changedNotification, object: preferencesDirectory.path as NSString)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.followSettings() }
    }

    /// Reports were set in Settings while this screen asked how detailed
    /// to send its report: the setting answers it, sending at its level,
    /// or nothing for Off or Manual.
    func followSettings() {
        guard outcome == .askingHowDetailed else { return }
        let preferences = ReportingPreferences.load(from: preferencesDirectory)
        guard preferences.promptShown else { return }
        send(preferences.detailWithoutAsking)
    }

    /// Whether the error screen must keep its way out (Quit, Start Over)
    /// back: until the first-failure question is answered, and while the
    /// app is already quitting.
    var holdsBackWayOut: Bool { outcome == .askingHowDetailed || sendingBeforeQuit }

    /// Report a failure at the detail the setting asks for.
    public func report(_ report: FailureReport) {
        track(report, sending: Task.detached { await FailureReporter.report(report) })
    }

    /// Show a failure whose report is already under way.
    public func track(_ report: FailureReport, sending task: Task<ReportOutcome, Never>) {
        self.report = report
        outcome = nil
        commentSent = false
        Task {
            let outcome = await task.value
            guard self.report?.id == report.id else { return }
            self.outcome = outcome
        }
    }

    /// The Manual choice: send at `detail`, or not at all (nil).
    func send(_ detail: ReportDetail?) {
        guard let report else { return }
        guard let detail else {
            FailureReporter.decline(report)
            outcome = .declined
            return
        }
        outcome = nil
        let sending = FailureReporter.sendInBackground(report, detail: detail)
        Task {
            let outcome = await sending.value
            guard self.report?.id == report.id else { return }
            self.outcome = outcome
        }
    }

    /// A basic report went, and the person chose to send the detailed one
    /// too: a second event of the same failure, which groups with the
    /// first, tagged with its id (`follows_basic`).
    func sendDetailedToo() {
        guard var detailed = report, case .sent(let basicID, .basic) = outcome else { return }
        detailed.tags["follows_basic"] = basicID
        outcome = nil
        let sending = FailureReporter.sendInBackground(detailed, detail: .detailed)
        Task {
            let outcome = await sending.value
            guard self.report?.id == detailed.id else { return }
            self.outcome = outcome
        }
    }

    /// The answer to the first-failure question: send this report at
    /// `detail`, and send later ones the same way.
    func choose(_ detail: ReportDetail) {
        ReportingPreferences.update(in: preferencesDirectory) { $0.answerFirstQuestion(detail) }
        send(detail)
    }

    /// Open a window with what this report would send.
    func showPreview() {
        guard let report, let process = FailureReporter.process else { return }
        ReportPreviewWindow.show { await ReportPreview.failure(report, process: process) }
    }

    func sendComment(_ text: String, email: String) {
        guard case .sent(let eventID, _) = outcome else { return }
        FailureReporter.sendComment(text, email: email, about: eventID)
        commentSent = true
    }

    public func clear() {
        report = nil
        outcome = nil
        commentSent = false
        sendingBeforeQuit = false
    }
}
