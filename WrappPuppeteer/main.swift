#!/usr/bin/env swift

import Foundation
import CoreGraphics
import AppKit
import ImageIO
import Logging
import SecondChanceKit
import Synchronization
import PuppeteerCore
import WrappBuilder

// Bootstrap logging before anything else can construct a Logger — top-level
// code in main.swift runs in source order, and the logger below (like any
// earlier Logger construction) must resolve its handler after this call.
AppLogging.bootstrap(subsystem: "au.gare.callum.second-chance.WrappPuppeteer")

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.main")
RunContext.logHeader(logger)

// Reading one picture's text for another WrappPuppeteer, whose own Vision has
// failed (TextRecognizer.newProcessArguments); it does nothing else.
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--answer-text-query" {
    exit(TextRecognizer.answerQuery(at: URL(filePath: CommandLine.arguments[2]), to: URL(filePath: CommandLine.arguments[3])) ? 0 : 1)
}
TextRecognizer.newProcessArguments.withLock { $0 = ["--answer-text-query"] }

func printUsage() {
    logger.notice("""
    WrappPuppeteer - drives a wrapp's program through its bundle's test, from launch to quit

    Usage:
        WrappPuppeteer <app-path> [options]
        WrappPuppeteer --analyze <screenshot-path>
        WrappPuppeteer --classify <game-slug> <frame.png|dir>...
        WrappPuppeteer --make-splash-reference <frame.png> <out.png>
        WrappPuppeteer --check-frames <program> <test-id> <frame.png|dir>...

    Options:
        --max-runtime <s>      Fail, killing the wrapp, if the run is still going
                               after <s> seconds (default: 2700)
        --exit-code-file <f>   Write the exit code to <f> as the run ends, for a
                               caller that launched this through LaunchServices
        --test <id>            Run the bundle's test with this id (menu, play), not its first
        --result-file <f>      Write the run's result to <f> as JSON (ProgramTestResult):
                               its outcome, stages, warnings and captures
        --debug                Launch the wrapp in debug mode
        --parent-pid <pid>     Stop, killing the wrapp, once this process exits
        --analyze <path>       Look for the nancy-drew module's needles on a
                               screenshot (no launch)
        --record <dir>         Save the game window to <dir> from when it appears
                               until the run ends
        --record-seconds <s>   Click nothing: record for <s> seconds, then quit
        --record-click-at <s,…>  With --record-seconds, click the game's picture
                               near its top-left corner this many seconds after
                               its window went fullscreen: what a click skips
        --screen-recording <f> Record the whole screen to the video <f> (.mp4) from
                               the start, if WrappPuppeteer has Screen Recording;
                               then replace it with a .mov beside it, with its
                               steps and the wrapp's marked as chapters and captions
        --screen-recording-limit <s>
                               Stop that recording after <s> seconds (default: 120)
        --quit-from-menu       Once at the menu, quit with the game's Quit menu item
                               (as Cmd-Opt-Q does) rather than its Exit button
        --classify             Print each frame's nearest splash screen of the game,
                               how near it is, and anything light where the bars
                               beside a 4:3 picture should be (no launch)
        --make-splash-reference
                               Save a frame's picture, bars trimmed, as a splash
                               reference image (no launch)
        --check-frames         Print which of a test's tags (its handlers' and
                               goals') each frame shows, and where each would be
                               clicked, as a run would find them (no launch)
        --help                 Show this help

    Exit codes:
        0   App exited cleanly
        2   App required force-quit (acceptable — some Wine games need this)
        1   Test failed (launch failure, OCR failure, etc.)
    """)
}

var appPath: String?
var options = ProgramRun.Options()
var analyzePath: String?
var screenRecording: URL?
var screenRecordingLimit: TimeInterval = 120
var classifyArguments: [String]?
var splashReferenceArguments: [String]?
var checkFramesArguments: [String]?

var i = 1
while i < CommandLine.arguments.count {
    let arg = CommandLine.arguments[i]

    switch arg {
    case "--help", "-h":
        printUsage()
        exit(0)
    case "--max-runtime":
        i += 1
        guard i < CommandLine.arguments.count, let seconds = TimeInterval(CommandLine.arguments[i]), seconds > 0 else {
            logger.critical("--max-runtime needs a number of seconds")
            exit(1)
        }
        options.maxRuntime = seconds
    case "--exit-code-file":
        i += 1
        guard i < CommandLine.arguments.count else {
            logger.critical("--exit-code-file needs a path")
            exit(1)
        }
        ExitCodeFile.set(CommandLine.arguments[i])
    case "--test":
        i += 1
        guard i < CommandLine.arguments.count else {
            logger.critical("--test needs one of the bundle's tests' ids")
            exit(1)
        }
        options.testID = CommandLine.arguments[i]
    case "--result-file":
        i += 1
        guard i < CommandLine.arguments.count else {
            logger.critical("--result-file needs a path")
            exit(1)
        }
        options.resultFile = CommandLine.arguments[i]
    case "--debug":
        options.debugMode = true
    case "--parent-pid":
        i += 1
        if i < CommandLine.arguments.count, let pid = Int32(CommandLine.arguments[i]) {
            ProcessCleanup.watchParent(pid)
        }
    case "--record":
        i += 1
        if i < CommandLine.arguments.count {
            options.recordDirectory = URL(fileURLWithPath: CommandLine.arguments[i])
        }
    case "--record-seconds":
        i += 1
        if i < CommandLine.arguments.count, let seconds = TimeInterval(CommandLine.arguments[i]) {
            options.watchOnlySeconds = seconds
        }
    case "--record-click-at":
        i += 1
        if i < CommandLine.arguments.count {
            options.watchClicks = CommandLine.arguments[i].split(separator: ",").compactMap { TimeInterval(String($0)) }.sorted()
        }
    case "--screen-recording":
        i += 1
        if i < CommandLine.arguments.count {
            screenRecording = URL(fileURLWithPath: CommandLine.arguments[i])
        }
    case "--screen-recording-limit":
        i += 1
        if i < CommandLine.arguments.count, let seconds = TimeInterval(CommandLine.arguments[i]) {
            screenRecordingLimit = seconds
        }
    case "--quit-from-menu":
        options.quitFromMenu = true
    case "--classify":
        classifyArguments = Array(CommandLine.arguments.dropFirst(i + 1))
        i = CommandLine.arguments.count
    case "--check-frames":
        checkFramesArguments = Array(CommandLine.arguments.dropFirst(i + 1))
        i = CommandLine.arguments.count
    case "--make-splash-reference":
        splashReferenceArguments = Array(CommandLine.arguments.dropFirst(i + 1))
        i = CommandLine.arguments.count
    case "--analyze":
        i += 1
        if i < CommandLine.arguments.count {
            analyzePath = CommandLine.arguments[i]
        }
    default:
        // A mistyped option fails, rather than running without it.
        guard appPath == nil, !arg.hasPrefix("-") else {
            logger.critical("Unknown argument: \(arg)")
            printUsage()
            exit(1)
        }
        appPath = arg
    }

    i += 1
}

// --classify mode: which of a game's splash screens each frame is closest to
if let arguments = classifyArguments {
    guard arguments.count >= 2 else {
        fputs("Usage: --classify <game-slug> <frame.png|dir>...\n", stderr)
        exit(1)
    }
    // The game's splash screens, from its bundle and the module its
    // scenario is in.
    let screens: [SplashScreen]
    do {
        let program = arguments[0].contains("/") ? arguments[0] : "nancy-drew/" + arguments[0]
        screens = SplashScreen.screens(tagged: "splash", in: try TestData.test(forProgram: program).needles)
    } catch {
        fputs("Couldn't read \(arguments[0])'s test: \(error)\n", stderr)
        exit(1)
    }
    if screens.isEmpty { fputs("No splash references for \(arguments[0])\n", stderr) }
    var frames: [String] = []
    for argument in arguments.dropFirst() {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: argument, isDirectory: &isDirectory), isDirectory.boolValue {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: argument)) ?? []
            frames += files.filter { $0.hasSuffix(".png") || $0.hasSuffix(".jpg") }.sorted()
                .map { (argument as NSString).appendingPathComponent($0) }
        } else {
            frames.append(argument)
        }
    }
    for frame in frames {
        let name = (frame as NSString).lastPathComponent
        guard let image = PictureFrameCheck.image(atPath: frame),
              let fingerprint = ImageFingerprint(image: image) else {
            print("\(name)\tblank")
            continue
        }
        // Light where the bars beside a 4:3 picture should be, as the quit
        // scenario checks the menu for. A frame doesn't say its scale, so
        // the title bar's place is reckoned at this Mac's, where frames are
        // usually recorded.
        let scale = Double(NSScreen.main?.backingScaleFactor ?? 1)
        let titleBar = CGRect(x: 0, y: 0, width: 1, height: min(1, Double(Wrapp.titleBarHeight) * scale / Double(image.height)))
        let framing = PictureFrameCheck.findings(in: image, pictureAspect: Wrapp.pictureAspect, ignoring: [titleBar]).map { finding in
            "\(finding.bar)=\(finding.flatColour ?? String(format: "%.0f%%", finding.lightFraction * 100))"
        }
        let frameColumn = "light-in-bars:" + (framing.isEmpty ? "none" : framing.joined(separator: ","))
        guard let nearest = SplashScreen.closest(fingerprint, among: screens) else {
            print("\(name)\t-\t\(frameColumn)")
            continue
        }
        let verdict = nearest.distance <= SplashScreen.matchDistance ? "SPLASH" : "-"
        print("\(name)\t\(verdict)\t\(nearest.screen.name)\t\(String(format: "%.3f", nearest.distance))\t\(frameColumn)")
    }
    exit(0)
}

// --check-frames mode: which of a test's tags each frame shows
if let arguments = checkFramesArguments {
    guard arguments.count >= 3 else {
        fputs("Usage: --check-frames <program> <test-id> <frame.png|dir>...\n", stderr)
        exit(1)
    }
    let program = arguments[0].contains("/") ? arguments[0] : "nancy-drew/" + arguments[0]
    let manifestEditions: ProgramTest
    do {
        // Any edition with a fixture will do: the needles and scenario are the same.
        let bundle = TestData.bundles.map { ExtraBundles.folder(of: program, shippedRoot: $0) }
        let edition = try bundle.flatMap { try ProgramTest.runs(bundleFolder: $0).first { $0.id == arguments[1] }?.fixtures?.keys.sorted().first }
        manifestEditions = try TestData.test(forProgram: program, run: arguments[1], edition: edition == "*" ? nil : edition)
    } catch {
        fputs("Couldn't read \(program)'s \(arguments[1]) test: \(error)\n", stderr)
        exit(1)
    }
    let test = manifestEditions
    let goalTags = test.scenario.stages.compactMap { stage -> String? in if case .seen(let tag) = stage.goal { tag } else { nil } }
    let tags = Array(Set(test.scenario.handlers.map(\.when) + goalTags).subtracting(["blank"])).sorted()
    let screens = Dictionary(uniqueKeysWithValues: tags.map { ($0, SplashScreen.screens(tagged: $0, in: test.needles)) })
    let readNeedles = tags.filter { screens[$0]?.isEmpty != false }.flatMap { test.needles.tagged($0) }.filter { $0.spec.kind != .screen }
    for frame in frameFiles(arguments.dropFirst(2)) {
        print((frame as NSString).lastPathComponent)
        guard let image = PictureFrameCheck.image(atPath: frame) else { print("  unreadable"); continue }
        let fingerprint = ImageFingerprint(image: image)
        for tag in tags {
            guard let list = screens[tag], !list.isEmpty else { continue }
            if let fingerprint, let match = SplashScreen.match(fingerprint, among: list) {
                let point = match.clickFraction
                let distance = String(format: "%.3f", match.distance), at = String(format: "%.3f,%.3f", point.x, point.y)
                print("  \(tag): screen \(match.screen.name) (distance \(distance)), click at \(at) of the window")
            } else if let fingerprint, let nearest = SplashScreen.closest(fingerprint, among: list) {
                print("  \(tag): -  nearest \(nearest.screen.name) at \(String(format: "%.3f", nearest.distance)) (a match is within \(SplashScreen.matchDistance))")
            }
        }
        for (tag, found) in MainMenuScreen.analyze(screenshotPath: frame, needles: readNeedles).sorted(by: { $0.key < $1.key }) {
            let point = found.clickPoint
            print("  \(tag): \(found.needle.id), click at \(Int(point.x)),\(Int(point.y)) of \(image.width)x\(image.height)")
        }
    }
    exit(0)
}

/// Frames named, a folder's PNGs and JPEGs in order.
func frameFiles(_ arguments: ArraySlice<String>) -> [String] {
    arguments.flatMap { argument -> [String] in
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: argument, isDirectory: &isDirectory), isDirectory.boolValue else { return [argument] }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: argument)) ?? []
        return files.filter { $0.hasSuffix(".png") || $0.hasSuffix(".jpg") }.sorted().map { (argument as NSString).appendingPathComponent($0) }
    }
}

// --make-splash-reference mode: a frame's picture as a splash reference
if let arguments = splashReferenceArguments {
    guard arguments.count == 2,
          let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: arguments[0]) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fputs("Usage: --make-splash-reference <frame.png> <out.png>\n", stderr)
        exit(1)
    }
    guard let content = ImageFingerprint.content(of: image, width: 160),
          let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: arguments[1]) as CFURL, "public.png" as CFString, 1, nil) else {
        fputs("\(arguments[0]) is blank\n", stderr)
        exit(1)
    }
    CGImageDestinationAddImage(destination, content, nil)
    exit(CGImageDestinationFinalize(destination) ? 0 : 1)
}

// --analyze mode: run screen analysis against a saved screenshot and exit
if let screenshotPath = analyzePath {
    guard FileManager.default.fileExists(atPath: screenshotPath) else {
        fputs("Error: Screenshot not found at \(screenshotPath)\n", stderr)
        exit(1)
    }
    // The nancy-drew module's needles that are read off a screen.
    let needles: [Needle]
    do {
        needles = try TestData.moduleNeedles("nancy-drew").needles.filter { $0.spec.kind != .screen }
    } catch {
        fputs("Couldn't read the needles: \(error)\n", stderr)
        exit(1)
    }
    let result = MainMenuScreen.analyze(screenshotPath: screenshotPath, needles: needles)
    // Human-readable summary on stdout, for use from a terminal
    print("Screenshot analysis: \(screenshotPath)")
    for (tag, found) in result.sorted(by: { $0.key < $1.key }) {
        let r = found.rect
        print("  \(tag) (\(found.needle.id)): x=\(Int(r.minX)) y=\(Int(r.minY)) w=\(Int(r.width)) h=\(Int(r.height))")
    }
    if result.isEmpty {
        print("  (nothing found)")
    }
    exit(0)
}

guard let path = appPath else {
    logger.critical("Error: No app path provided")
    printUsage()
    exit(1)
}

// No permissions to ask for: the wrapp and the game capture and click their
// own windows for us (InProcessControl). An accessory app (no Dock icon),
// because macOS keeps a regular app's windows out of another app's
// fullscreen Space, so the click animation would never show over a
// fullscreen game.
NSApplication.shared.setActivationPolicy(.accessory)

ProcessCleanup.limitRuntime(to: options.maxRuntime)
// The whole screen while the game starts, for working out a failure: a
// launch that's fine takes seconds, so the limit stops it well before a long
// run ends (ScreenRecorder).
// Once it's finished, what happened is marked in it, beside it as a .mov: a
// second or so, so whether or not the run then fails, and at the limit even
// if the run is later killed.
let wrapp = Wrapp(appPath: path)
let gameSlug = wrapp.gameSlug
let recorder = screenRecording.flatMap {
    ScreenRecorder.start(to: $0, limit: screenRecordingLimit) { file, firstFrame in
        RecordingEvents.annotate(file, firstFrame: firstFrame, gameSlug: gameSlug)
    }
}
let result = ProgramRun(wrapp: wrapp, options: options).run()
recorder?.stop()
switch result {
case .passed:
    logger.notice("WRAPP_PUPPETEER: run_succeeded")
case .failed(let reason):
    // The integration test quotes this in its failure, so the reason reads
    // there and not only in the attached log.
    logger.error("WRAPP_PUPPETEER: run_failed: \(reason)")
case .forcedQuit:
    break
}
ExitCodeFile.write(result.exitCode)
LogStore.shared.flush()
exit(result.exitCode)
