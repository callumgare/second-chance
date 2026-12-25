//
//  TextRecognizer+Prepare.swift
//  PictureMatching
//
//  Having Vision ready to read before there is anything to read.

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Logging
import UniformTypeIdentifiers

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.TextRecognizer")

nonisolated extension TextRecognizer {
    /// The words `prepare` reads.
    static let preparationWords = ["Start", "Options", "Exit"]

    /// Read a picture of a few words, so that whatever Vision sets up on its
    /// first read is done, and whether it read them. It compiles its models
    /// for each program and user, and again once macOS has deleted them
    /// (`cannotReadHere`), which took 131 s and 141 s for two users at once:
    /// a test calls this before it launches what it tests, or that time is
    /// taken from the program, whose screens come and go meanwhile.
    @discardableResult
    public static func prepare() -> Bool {
        let started = Date()
        let picture = FileManager.default.temporaryDirectory.appending(path: "read-text-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: picture) }
        guard writePreparationPicture(to: picture) else {
            logger.warning("⚠️  Couldn't draw a picture to get text recognition ready with")
            return false
        }
        // Read as a menu is, but with no annotated copy left behind.
        let read = findText(preparationWords, in: picture.path, annotating: false)
        let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
        guard read.count == preparationWords.count else {
            logger.warning("⚠️  Text recognition read \(read.count) of \(preparationWords.count) words getting ready, in \(seconds)s")
            return false
        }
        logger.notice("🔤 Text recognition is ready (\(seconds)s)")
        return true
    }

    /// Draw `preparationWords` one under another, as a menu has them.
    static func writePreparationPicture(to file: URL) -> Bool {
        let size = CGSize(width: 1280, height: 960)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let font = CTFontCreateWithName("Helvetica" as CFString, 72, nil)
        for (index, word) in preparationWords.enumerated() {
            let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: 0, alpha: 1)] as CFDictionary
            guard let text = CFAttributedStringCreate(nil, word as CFString, attributes) else { return false }
            context.textPosition = CGPoint(x: 500, y: 660 - 180 * CGFloat(index))
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }
}
