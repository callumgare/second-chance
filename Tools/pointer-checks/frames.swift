// frames <seconds> <folder>: records the main display at 60 frames a second
// for the frame checks (pointer-checks.sh), each frame a 640-wide PNG in the
// folder (f0001.png, …), and writes the folder's `started` file once the
// first frame is in hand, so the check acts only once frames are coming,
// however long the capture takes to start on a loaded Mac.
import CoreImage
import CoreMedia
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 3, let seconds = Double(arguments[1]) else {
    FileHandle.standardError.write(Data("usage: frames <seconds> <folder>\n".utf8))
    exit(64)
}
let folder = URL(fileURLWithPath: arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

final class Writer: NSObject, SCStreamOutput, @unchecked Sendable {
    let folder: URL
    let context = CIContext()
    var count = 0
    var started = false
    let lock = NSLock()

    init(folder: URL) { self.folder = folder }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid, let pixels = buffer.imageBuffer else { return }
        // A frame the display didn't change carries no picture.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) != .complete { return }
        guard let image = context.createCGImage(CIImage(cvPixelBuffer: pixels), from: CGRect(x: 0, y: 0,
                width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))) else { return }
        lock.lock()
        count += 1
        let name = String(format: "f%04d.png", count)
        let first = !started
        started = true
        lock.unlock()
        let url = folder.appendingPathComponent(name)
        if let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
        if first { FileManager.default.createFile(atPath: folder.appendingPathComponent("started").path, contents: nil) }
    }
}

let writer = Writer(folder: folder)
let queue = DispatchQueue(label: "frames")
Task {
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            FileHandle.standardError.write(Data("frames: no display\n".utf8))
            exit(1)
        }
        let configuration = SCStreamConfiguration()
        configuration.width = 640
        configuration.height = Int(640 * Double(display.height) / Double(display.width))
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.showsCursor = false
        configuration.queueDepth = 8
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration, delegate: nil)
        try stream.addStreamOutput(writer, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        try await Task.sleep(for: .seconds(seconds))
        try await stream.stopCapture()
        queue.sync {}
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("frames: \(error)\n".utf8))
        exit(1)
    }
}
dispatchMain()
