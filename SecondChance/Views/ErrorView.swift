//
//  ErrorView.swift
//  SecondChance
//
//  The summary of a build that failed: why, its failure report, and the way
//  back to the start

import SwiftUI
import SecondChanceKit
import SecondChanceReporting

struct ErrorView: View {
    let message: String
    @Environment(WrappBuildViewModel.self) var viewModel

    var body: some View {
        InstallerPage(title: "Installation failed") {
            ScrollView {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "xmark.octagon.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    // The callout in the message's column, so their text lines up.
                    VStack(alignment: .leading, spacing: 16) {
                        Text(message)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)

                        if let holder = viewModel.steamInUseHolder, holder.canQuit, let name = holder.name {
                            SteamHolderFallback(name: name)
                        }

                        FailureReportCallout(model: viewModel.failureReport)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } leading: {
            LogActionButtons(logWindowTitle: "Installation Log")
        } trailing: {
            HiddenUntilReportAnswered(model: viewModel.failureReport) {
                HStack {
                    Button("Start Over") {
                        viewModel.reset()
                    }
                    if viewModel.movedTo != nil {
                        // Trying again would fail the same way.
                        Button("Reopen Second Chance") {
                            viewModel.reopenMovedApp()
                        }
                        .keyboardShortcut(.defaultAction)
                    } else if let source = viewModel.selectedWrappSource {
                        // The same source again, with the same disc or
                        // download if it's still there, or asking for
                        // another when that was what failed.
                        Button {
                            viewModel.retryBuild()
                        } label: {
                            retryLabel(source)
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(viewModel.isQuittingSteamHolder)
                    }
                }
            }
        }
    }
}

extension ErrorView {
    /// Try Again, or, when the disc or download chosen is what failed,
    /// the choice of another.
    @ViewBuilder
    func retryLabel(_ source: WrappSource) -> some View {
        if !viewModel.failedOnChosenInstaller {
            Text("Try Again")
        } else if source == .herDownload {
            Text("Choose Another Download…")
        } else {
            Text("Choose Another Disc…")
        }
    }
}

/// The fallback when a game holding Steam won't quit: Second Chance quits
/// it, at the cost of anything unsaved in it. Quitting it themselves, then
/// Try Again, stays the suggestion; this sits below it, plainly worded.
private struct SteamHolderFallback: View {
    let name: String
    @Environment(WrappBuildViewModel.self) var viewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("If \(SteamLockHolder.quoted(name)) won't quit, Second Chance can quit it for you, but anything you haven't saved in it will be lost.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                // Red text marks it as losing work; `role: .destructive`
                // alone draws no colour on a macOS push button.
                Button(role: .destructive) {
                    viewModel.quitSteamHolderAndRetry()
                } label: {
                    Text("Quit It Without Saving").foregroundStyle(.red)
                }
                .disabled(viewModel.isQuittingSteamHolder)
                if viewModel.isQuittingSteamHolder {
                    ProgressView().controlSize(.small)
                    Text("Quitting \(SteamLockHolder.quoted(name))…")
                        .foregroundStyle(.secondary)
                } else if viewModel.steamHolderDidNotQuit {
                    Text("\(SteamLockHolder.quoted(name)) didn't quit.")
                        .foregroundStyle(.red)
                }
            }
        }
    }
}

#Preview("Error") {
    ErrorView(message: "Could not find the game installer executable")
        .environment(WrappBuildViewModel())
        .frame(width: 500, height: 460)
}
