import Foundation
import ImageIO
import Observation
import UIKit
import UniformTypeIdentifiers

struct CoverCrop: Codable, Equatable {
    var horizontal = 0.5
    var vertical = 0.5
    var zoom = 1.0

    func overflow(image: CGSize, card: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0 else { return .zero }
        let scale = max(card.width / image.width, card.height / image.height) * min(3, max(1, zoom))
        return CGSize(
            width: max(0, image.width * scale - card.width), height: max(0, image.height * scale - card.height))
    }

    func moved(by amount: CGSize, image: CGSize, card: CGSize) -> Self {
        let space = overflow(image: image, card: card)
        var result = self
        if space.width > 0.5 { result.horizontal = min(1, max(0, horizontal - amount.width / space.width)) }
        if space.height > 0.5 { result.vertical = min(1, max(0, vertical - amount.height / space.height)) }
        return result
    }
}

struct CoverChoice: Equatable {
    struct File: Codable, Equatable {
        let jpeg: Data
        var crop: CoverCrop
    }
    let image: UIImage
    var file: File
    init?(jpeg: Data, crop: CoverCrop = CoverCrop()) {
        guard let image = UIImage(data: jpeg), image.size.width > 0, image.size.height > 0,
            (1...3).contains(crop.zoom), (0...1).contains(crop.horizontal), (0...1).contains(crop.vertical)
        else { return nil }
        self.image = image
        self.file = File(jpeg: jpeg, crop: crop)
    }
    static func == (a: Self, b: Self) -> Bool {
        a.file == b.file
    }

    /// Only the oriented, reduced pixels reach the cover file. No upstream photo metadata is copied.
    static func thumbnail(_ input: Data) async throws -> Data {
        try Task.checkCancellation()
        let failure = LedgerError.model("无法读取这张图片，请换一张照片再试。")
        guard input.count <= 80_000_000,
            let source = CGImageSourceCreateWithData(input as CFData, nil),
            CGImageSourceGetCount(source) > 0,
            let reduced = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048,
                ] as CFDictionary)
        else { throw failure }
        try Task.checkCancellation()
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(buffer, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw failure }
        CGImageDestinationAddImage(
            destination, reduced, [kCGImageDestinationLossyCompressionQuality: 0.87] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw failure }
        return buffer as Data
    }
}

@MainActor @Observable
final class CoverLibrary {
    private let url: URL?
    private(set) var choice: CoverChoice?
    init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
            let file = try? PropertyListDecoder().decode(CoverChoice.File.self, from: data)
        {
            choice = CoverChoice(jpeg: file.jpeg, crop: file.crop)
        }
    }

    func save(_ new: CoverChoice?) throws {
        if let url {
            if let new {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                try encoder.encode(new.file).write(to: url, options: [.atomic, .completeFileProtection])
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
        choice = new
    }
}
