//
//  ReportPreviewWindow.swift
//  Shared
//
//  "Show What's Sent…": a window with what a failure report would send, at
//  either level, before the person chooses. Opened from the error screen's
//  report question (`FailureReportCallout`) and from the alert asking about
//  the previous run's crash (`CrashReportPrompt`), where it runs modally.
//  For a sample of a disc nothing recognised (`ProgramSampleReport`) it is
//  the question itself: what would go, a note, and Send or Don't Send.
//  It shows the log, so screenshots for a report leave it out
//  (`WindowScreenshots.mayCapture`).

import AppKit
import Combine
import SecondChanceKit
import SwiftUI

@MainActor
final class ReportPreviewModel: ObservableObject {
    /// Nil while it is being put together.
    @Published var preview: ReportPreview?
    /// The files stay when the window closes, for whoever sends them.
    var keepFiles = false
}

/// What the window asks of a sample: send it, with a note, or not.
struct SampleActions {
    let send: (String) -> Void
    let dontSend: () -> Void
}

@MainActor
enum ReportPreviewWindow {

    static let identifier = NSUserInterfaceItemIdentifier("report-preview")

    /// The open windows' delegates, which a window holds only weakly.
    private static var delegates: [ObjectIdentifier: Delegate] = [:]

    /// Open the window at once, and fill it when `make` has put the preview
    /// together (off the main actor).
    static func show(making make: @escaping @Sendable () async -> ReportPreview) {
        let model = ReportPreviewModel()
        let window = window(model: model, modal: false)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task {
            let preview = await Task.detached { await make() }.value
            guard window.isVisible else {
                preview.removeFiles()
                return
            }
            model.preview = preview
        }
    }

    /// Show what a sample would send, put together by `make` (off the main
    /// actor), and wait for the person: the preview and their note if they
    /// chose Send, whose files are then the caller's to remove; nil if not.
    static func askToSend(making make: @escaping @Sendable () async -> ReportPreview)
        async -> (preview: ReportPreview, note: String)? {
        let model = ReportPreviewModel()
        return await withCheckedContinuation { continuation in
            var answered = false
            var window: NSWindow?
            let finish = { (answer: (preview: ReportPreview, note: String)?) in
                guard !answered else { return }
                answered = true
                model.keepFiles = answer != nil
                continuation.resume(returning: answer)
                window?.close()
            }
            let actions = SampleActions(
                send: { note in
                    guard let preview = model.preview else { return }
                    finish((preview, note))
                },
                dontSend: { finish(nil) })
            let made = self.window(model: model, modal: false, sample: actions) { finish(nil) }
            made.title = String(localized: "Send Installer Info")
            window = made
            made.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            Task {
                let preview = await Task.detached { await make() }.value
                guard made.isVisible, !answered else {
                    preview.removeFiles()
                    return
                }
                model.preview = preview
            }
        }
    }

    /// Show `preview` modally, for an alert that is itself modal, and
    /// return once it is closed.
    static func runModal(_ preview: ReportPreview) {
        let model = ReportPreviewModel()
        model.preview = preview
        let window = window(model: model, modal: true)
        window.level = .modalPanel
        NSApp.runModal(for: window)
        window.orderOut(nil)
    }

    private static func window(model: ReportPreviewModel, modal: Bool, sample: SampleActions? = nil,
                               onClose: (() -> Void)? = nil) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 620),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = String(localized: "What's Sent in a Report")
        window.identifier = identifier
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 560, height: 400)
        let hosting = NSHostingController(rootView: ReportPreviewView(model: model, sample: sample) { [weak window] in
            window?.close()
        })
        // The window's size is its own, `contentMinSize` its floor. Left
        // to SwiftUI, the first resize took its minimum from the text
        // wrapped narrow (the footer, a long summary), and the window
        // jumped far taller and couldn't be made shorter again.
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 980, height: 620))
        window.center()
        let delegate = Delegate(model: model, modal: modal, onClose: onClose)
        delegates[ObjectIdentifier(window)] = delegate
        window.delegate = delegate
        return window
    }

    /// Removes the preview's files when its window closes, and ends a modal
    /// run.
    private final class Delegate: NSObject, NSWindowDelegate {
        let model: ReportPreviewModel
        let modal: Bool
        /// A sample's question: closing the window is Don't Send.
        let onClose: (() -> Void)?

        init(model: ReportPreviewModel, modal: Bool, onClose: (() -> Void)?) {
            self.model = model
            self.modal = modal
            self.onClose = onClose
        }

        func windowWillClose(_ notification: Notification) {
            onClose?()
            if !model.keepFiles { model.preview?.removeFiles() }
            if modal { NSApp.stopModal() }
            if let window = notification.object as? NSWindow {
                ReportPreviewWindow.delegates[ObjectIdentifier(window)] = nil
            }
        }
    }
}

struct ReportPreviewView: View {
    @ObservedObject var model: ReportPreviewModel
    /// Set for a sample, whose window asks whether to send it.
    let sample: SampleActions?
    let close: () -> Void
    @State private var detail: ReportDetail
    @State private var selectedFile: String?
    @State private var note = ""

    init(model: ReportPreviewModel, detail: ReportDetail = .detailed, selectedFile: String? = nil,
         sample: SampleActions? = nil, close: @escaping () -> Void) {
        self.model = model
        self.sample = sample
        self.close = close
        _detail = State(initialValue: detail)
        _selectedFile = State(initialValue: selectedFile)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if sample == nil {
                Picker("Report", selection: $detail) {
                    Text("Detailed Report").tag(ReportDetail.detailed)
                    Text("Basic Report").tag(ReportDetail.basic)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 320)
                .frame(maxWidth: .infinity)
            } else {
                Text("""
                    With this, Second Chance's maker can add this disc or download, so that Second Chance can install it. \
                    It lists the files and what they are, with the start of each program file, but not a full copy of the files themselves.
                    """)
                    .font(.callout)
                    .lineLimit(3, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let preview = model.preview {
                content(preview)
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                    Text(sample == nil ? "Putting the report together…" : "Looking over the files…")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if sample != nil {
                TextField("Which game or program is it? (Optional)", text: $note)
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                Text("Your name, your Mac's name and your folders are taken out of everything above.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let sample {
                    Button("Don't Send", action: sample.dontSend)
                        .keyboardShortcut(.cancelAction)
                    Button("Send") { sample.send(note) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.preview == nil)
                } else {
                    Button("Close", action: close)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private func content(_ preview: ReportPreview) -> some View {
        switch sample == nil ? detail : .detailed {
        case .basic:
            ScrollView {
                fieldsGrid(preview.fields)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .detailed:
            HSplitView {
                List(selection: $selectedFile) {
                    Section("Details") {
                        Text(sample == nil ? "About the failure" : "About it").tag(Self.detailsTag)
                    }
                    let files = preview.files.filter { !ReportPreview.isStartupFile($0.id) }
                    let startupFiles = preview.files.filter { ReportPreview.isStartupFile($0.id) }
                    if !files.isEmpty {
                        Section("Files") {
                            ForEach(files) { file in
                                Text(file.id).tag(file.id)
                            }
                        }
                    }
                    if !startupFiles.isEmpty {
                        Section("The Game's Settings Files") {
                            ForEach(startupFiles) { file in
                                Text(file.id.dropFirst(ReportBundle.startupFilesFolder.count + 1)).tag(file.id)
                            }
                        }
                    }
                }
                .frame(minWidth: 180, idealWidth: 200, maxWidth: 260)

                Group {
                    if let id = selectedFile, let file = preview.files.first(where: { $0.id == id }) {
                        if ReportPreview.isStartupFile(id) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("These are the game's settings files, which it reads by itself as it starts.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3, reservesSpace: false)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                fileView(file)
                            }
                        } else {
                            fileView(file)
                        }
                    } else {
                        ScrollView {
                            fieldsGrid(preview.fields + preview.detailedFields)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
            }
            .onAppear {
                if selectedFile == nil { selectedFile = preview.openFile }
            }
        }
    }

    private static let detailsTag = "\u{0}details"

    private func fieldsGrid(_ fields: [ReportPreview.Field]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(sample != nil ? "This is sent, and the files listed beside it:"
                 : detail == .basic ? "A basic report sends only this:"
                 : "A detailed report sends this, and the files listed beside it:")
                .font(.callout)
                .foregroundStyle(.secondary)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(fields, id: \.self) { field in
                    GridRow {
                        Text(field.label)
                            .fontWeight(.medium)
                            .gridColumnAlignment(.trailing)
                        Text(field.value)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.callout)
        }
        .padding(8)
    }

    @ViewBuilder
    private func fileView(_ file: ReportPreview.File) -> some View {
        switch file.content {
        case .text(let text) where file.id == ReportBundle.logFileName:
            // In the log window's own table, levels tinted and filterable.
            LogFileView(text: text)
                .id(file.id)
        case .text(let text):
            ReadOnlyTextView(text: text)
        case .image(let url):
            ScrollView([.horizontal, .vertical]) {
                if let image = NSImage(contentsOf: url) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 700)
                        .accessibilityLabel(Text("Picture of a window: \(file.id)"))
                }
            }
        }
    }
}

/// A log can run to megabytes, which SwiftUI's `Text` lays out slowly; an
/// `NSTextView` doesn't mind.
private struct ReadOnlyTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            textView.textContainerInset = NSSize(width: 6, height: 6)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
        textView.scrollToBeginningOfDocument(nil)
    }
}

/// The window filled with made-up values, for `sc screenshot`'s catalogue
/// (`UIStateCatalog`): `detail` showing, and `file` selected if given.
public enum ReportPreviewSample {
    public static let size = CGSize(width: 980, height: 620)

    @MainActor
    public static func view(detail: ReportDetail, file: String? = nil) -> some View {
        let model = ReportPreviewModel()
        model.preview = sample
        return ReportPreviewView(model: model, detail: detail, selectedFile: file) {}
    }

    /// A detailed report of a start that failed before the game drew
    /// anything, carrying the game's start-up files, `file` selected.
    @MainActor
    public static func startupFilesView(file: String? = nil) -> some View {
        let model = ReportPreviewModel()
        model.preview = startupFilesSample
        return ReportPreviewView(model: model, detail: .detailed, selectedFile: file) {}
    }

    /// The window asking whether to send a sample of an unrecognised disc,
    /// `file` selected if given.
    @MainActor
    public static func sampleView(file: String? = nil) -> some View {
        let model = ReportPreviewModel()
        model.preview = programSample
        return ReportPreviewView(model: model, selectedFile: file,
                                 sample: SampleActions(send: { _ in }, dontSend: {})) {}
    }

    private static let programSample = ReportPreview(
        fields: [
            .init(label: "Second Chance version", value: "2.2.0 (build 1210)"),
            .init(label: "macOS version", value: "15.6.1"),
            .init(label: "Mac", value: "Mac14,2, x86_64 under Rosetta"),
            .init(label: "Memory", value: "16 GB"),
            .init(label: "Memory running short", value: "normal"),
            .init(label: "Opened from a temporary copy", value: "No"),
            .init(label: "Where it happened", value: "Second Chance"),
            .init(label: "Installation ID", value: "A random number for this copy of Second Chance, not linked to you"),
            .init(label: "What it is", value: "A description of a disc or download Second Chance doesn't recognise"),
            .init(label: "Chosen", value: "A disc"),
            .init(label: "Looks a little like", value: "Last Train to Blue Moon Canyon"),
            .init(label: "Why it looks like it", value: "Its name shares words with that game's title"),
        ],
        files: [
            .init(id: "summary.txt", content: .text("""
                Installed from: disk
                Nearly: nancy-drew/blue-moon, by title-words
                Read: folder-name: BLUEMOON_SE
                Read: autorun.inf: Last Train to Blue Moon Canyon Special Edition

                Chosen: BLUEMOON_SE (volume)
                Volume name: BLUEMOON_SE
                Files: 214, 612.4 MB

                At the top:
                  AUTORUN.INF
                  Data/
                  Setup.exe
                  Video/

                Installer makers' marks: installshield

                Windows programs:
                  Setup.exe  1.2 MB  ProductName=Blue Moon Canyon Special Edition  CompanyName=Her Interactive

                """)),
            .init(id: "files.json", content: .text("""
                {
                  "files" : [
                    {
                      "headIncluded" : true,
                      "kind" : "pe",
                      "md5Head" : "3c1e0ab2f4de55e0b1b6a4a0f23c5b77",
                      "path" : "Setup.exe",
                      "sha256" : "9f2b…",
                      "size" : 1258291
                    }
                  ]
                }
                """)),
            .init(id: "heads/Setup.exe.hex", content: .text("""
                00000000: 4d5a 9000 0300 0000 0400 0000 ffff 0000  MZ..............
                00000010: b800 0000 0000 0000 4000 0000 0000 0000  ........@.......
                """)),
            .init(id: "log.txt", content: .text("")),
        ],
        openFile: "summary.txt"
    )

    private static let startupFilesSample = ReportPreview(
        fields: [
            .init(label: "Second Chance version", value: "2.3.0 (build 1302)"),
            .init(label: "macOS version", value: "15.6.1"),
            .init(label: "Mac", value: "Mac14,2, x86_64 under Rosetta"),
            .init(label: "Memory", value: "16 GB"),
            .init(label: "Memory running short", value: "normal"),
            .init(label: "Opened from a temporary copy", value: "No"),
            .init(label: "Where it happened", value: "The game's app"),
            .init(label: "Installation ID", value: "A random number for this copy of Second Chance, not linked to you"),
            .init(label: "What failed", value: "Running the game"),
            .init(label: "How it failed", value: "no-window"),
            .init(label: "Step", value: "Starting the game"),
            .init(label: "Game", value: "labyrinth-of-lies"),
            .init(label: "Engine", value: "wine"),
            .init(label: "Exit code", value: "1"),
            .init(label: "The game's settings files", value: "One of them is damaged or couldn't be read"),
            .init(label: "diagnostics", value: "exited-before-window"),
        ],
        files: [
            .init(id: "log.txt", content: .text("")),
            .init(id: "startup-files/listing.txt", content: .text("""
                The files the game reads by itself as it starts, as its bundle names them.

                wine-documents/Labyrinth of Lies/Attic.hia
                  64 bytes, changed 2026-12-07T09:41:12Z, malformed
                  sha256 5b0e3d6f1c9a47e2b8d06f4c3a9e7d215c8b4f60a1e93d7c2b5f8e0a4d6c1b39
                  its contents are in this report

                wine-documents/Labyrinth of Lies/Labyrinth.INI
                  1182 bytes, changed 2026-12-07T09:41:12Z, well-formed
                  sha256 e41f9c07b2d85a6e3c1f4b7a90d2e8c56b3a1f7d4e09c82b6a5d3f1e7c4b9a20
                  its contents are in this report

                """)),
            .init(id: "startup-files/wine-documents/Labyrinth of Lies/Attic.hia", content: .text("""
                00000000: 0000 0000 0100 0000 4641 5354 434f 4e56  ........FASTCONV
                00000010: 4f00 0000 0000 0000 0000 0000 0000 0000  O...............
                00000020: 0000 0000 0000 0000 0000 0000 0000 0000  ................
                00000030: 0000 0000 0000 0000 0000 0000 0000 0000  ................

                """)),
            .init(id: "startup-files/wine-documents/Labyrinth of Lies/Labyrinth.INI", content: .text("""
                [Nancy Data]
                DebugOutput=0\t\t\t\t; 1=enable debug output
                WindowMode=2
                ClosedCaptioning=1
                AutoSave=0
                VoiceMasterVolume=85
                MusicMasterVolume=68

                """)),
            .init(id: "screenshots/window-1.png", content: .text("")),
        ]
    )

    private static let sample = ReportPreview(
        fields: [
            .init(label: "Second Chance version", value: "1.1.0 (build 412)"),
            .init(label: "macOS version", value: "15.6.1"),
            .init(label: "Mac", value: "Mac14,2, x86_64 under Rosetta"),
            .init(label: "Memory", value: "16 GB"),
            .init(label: "Memory running short", value: "normal"),
            .init(label: "Opened from a temporary copy", value: "No"),
            .init(label: "Where it happened", value: "The game's app"),
            .init(label: "Installation ID", value: "A random number for this copy of Second Chance, not linked to you"),
            .init(label: "What failed", value: "Running the game"),
            .init(label: "How it failed", value: "exit-code"),
            .init(label: "Step", value: "Starting the game"),
            .init(label: "Game", value: "stay-tuned"),
            .init(label: "Installed from", value: "disk"),
            .init(label: "Engine", value: "wine"),
            .init(label: "Exit code", value: "1"),
        ],
        detailedFields: [
            .init(label: "Summary of the failure", value: """
                Running the game failed: the game exited with code 1 after 3.2 s, before its window appeared.
                Game: ~/Applications/Nancy Drew Stay Tuned for Danger.app
                Last Wine error: err:module:import_dll Library MSVCRT.dll not found
                """),
        ],
        files: [
            .init(id: "log.txt", content: .text("""
                2026-11-02T06:02:11.204Z  notice  au.gare.callum.second-chance.WrappTemplate.Launch  ━━━ Nancy Drew Stay Tuned for Danger 1.1.0 (build 412), run 7F3A ━━━
                2026-11-02T06:02:11.391Z  notice  au.gare.callum.second-chance.WrappTemplate.Launch  Game: ~/Applications/Nancy Drew Stay Tuned for Danger.app
                2026-11-02T06:02:11.402Z  notice  au.gare.callum.second-chance.WrappTemplate.WineDesktop  Started Wine's desktop; display devices registered after 0.8 s
                2026-11-02T06:02:12.633Z  notice  au.gare.callum.second-chance.WrappTemplate.Launch  Starting C:\\Program Files\\Nancy Drew\\Stay Tuned for Danger\\STFD.exe
                2026-11-02T06:02:13.112Z  warning  au.gare.callum.second-chance.WrappTemplate.Launch  The Mac is heavily loaded: 7.4 of 8 cores busy
                2026-11-02T06:02:13.870Z  error  au.gare.callum.second-chance.WrappTemplate.Wine  err:module:import_dll Library MSVCRT.dll not found
                2026-11-02T06:02:15.851Z  error  au.gare.callum.second-chance.WrappTemplate.Launch  The game exited with code 1 after 3.2 s, before its window appeared
                2026-11-02T06:02:15.852Z  notice  au.gare.callum.second-chance.WrappTemplate.Reporting  Asking how detailed a failure report to send

                """)),
            .init(id: "screenshots/window-1.png", content: .text("")),
        ]
    )
}
