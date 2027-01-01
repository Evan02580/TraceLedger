import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import TraceLedger

final class CoverTests: XCTestCase {
    func testCropClampedWithinCard() {
        let size = CGSize(width: 400, height: 300)
        let full = CGSize(width: 320, height: 150)
        let origin = CoverCrop()
        XCTAssertEqual(origin.overflow(image: size, card: full), CGSize(width: 0, height: 90))
        let shifted = origin.moved(by: CGSize(width: 200, height: 100), image: size, card: full)
        XCTAssertEqual(shifted.horizontal, 0.5)
        XCTAssertEqual(shifted.vertical, 0)
        let zoomed = CoverCrop(zoom: 2)
        let dragged = zoomed.moved(by: CGSize(width: -1000, height: -1000), image: size, card: full)
        XCTAssertEqual(dragged.horizontal, 1)
        XCTAssertEqual(dragged.vertical, 1)
    }

    @MainActor func testCoverResizesStripsLocationPersistsAndResets() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Cover.plist")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let test = UIGraphicsImageRenderer(size: CGSize(width: 2800, height: 900), format: format).image {
            context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2800, height: 900))
        }
        let raw = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(raw, UTType.jpeg.identifier as CFString, 1, nil))
        let gps = [kCGImagePropertyGPSLatitude: 39.0, kCGImagePropertyGPSLongitude: 117.0]
        CGImageDestinationAddImage(
            dest, try XCTUnwrap(test.cgImage), [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        func properties(_ data: Data) throws -> [CFString: Any] {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        }
        XCTAssertNotNil(try properties(raw as Data)[kCGImagePropertyGPSDictionary])
        let small = try await CoverChoice.thumbnail(raw as Data)
        XCTAssertNil(try properties(small)[kCGImagePropertyGPSDictionary])
        let choice = try XCTUnwrap(
            CoverChoice(jpeg: small, crop: CoverCrop(horizontal: 0.72, vertical: 0.52, zoom: 2)))
        XCTAssertEqual(choice.image.size.width, 2048)
        let library = CoverLibrary(url: file)
        try library.save(choice)
        let loaded = CoverLibrary(url: file)
        XCTAssertEqual(loaded.choice, choice)
        try loaded.save(nil)
        XCTAssertNil(CoverLibrary(url: file).choice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(CoverChoice(jpeg: Data("not a picture".utf8)))
        do {
            _ = try await CoverChoice.thumbnail(Data("text".utf8))
            XCTFail("无效图片不能覆盖封面")
        } catch {}
    }
}
