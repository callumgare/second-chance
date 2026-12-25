import CoreGraphics
import Foundation
import ImageIO
@testable import PictureMatching
import Testing

/// Reading it isn't tested here: Vision may have its models to compile
/// first, which can take minutes on a busy Mac.
@Suite("Getting text recognition ready")
struct PrepareTests {
    @Test("The picture it reads is drawn, with words on it")
    func picture() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "prepare-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(TextRecognizer.writePreparationPicture(to: file))
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 1280 && image.height == 960)
        let pixels = try #require(image.dataProvider?.data as Data?)
        #expect(Set(pixels).count > 2)
    }
}
