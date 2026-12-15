import ImageIO
import UIKit

/// Loads the card face and back PNGs from the app bundle.
///
/// Each 71x96 bitmap is upscaled four times with nearest-neighbour sampling
/// when it loads. The board then shrinks the large image with linear
/// filtering, which keeps the pixel-art edges sharp but smooth at the
/// fractional scales an iPhone screen needs (for example 0.69 or 0.85).
@MainActor
final class CardImages {
    static let shared = CardImages()

    /// How many device pixels each original card pixel becomes at load time.
    static let upscale = 4

    private(set) var faces: [Int: CGImage] = [:]
    private(set) var backs: [Int: CGImage] = [:]
    private(set) var emptyCard: CGImage?
    private(set) var stockEmptyBlocked: CGImage?
    private(set) var stockEmptyRecycle: CGImage?

    var hasAllCards: Bool { faces.count == 52 && backs.count == 12 }

    var hasAllImages: Bool {
        hasAllCards && emptyCard != nil && stockEmptyBlocked != nil && stockEmptyRecycle != nil
    }

    private init() {
        for id in 0..<52 {
            if let image = Self.load(String(format: "face_%02d", id), folder: "CardFaces") {
                faces[id] = image
            }
        }
        for id in 54...65 {
            if let image = Self.load("back_\(id)", folder: "CardBacks") {
                backs[id] = image
            }
        }
        emptyCard = Self.load("empty_card", folder: nil)
        stockEmptyBlocked = Self.load("stock_empty_blocked", folder: nil)
        stockEmptyRecycle = Self.load("stock_empty_recycle", folder: nil)
        if !hasAllImages {
            fputs("XP Solitaire: card assets missing from app bundle\n", stderr)
        }
    }

    func face(_ card: Card) -> CGImage? { faces[card.id] }

    func back(_ id: Int) -> CGImage? {
        if let image = backs[id] { return image }
        return backs[54]
    }

    /// A UIImage of a card back at its original 71x96 point size, for SwiftUI.
    func backImage(_ id: Int) -> UIImage? {
        guard let image = back(id) else { return nil }
        return UIImage(cgImage: image, scale: CGFloat(Self.upscale), orientation: .up)
    }

    // MARK: - Loading

    /// Xcode may copy the PNGs flat into the bundle root or keep their
    /// folders, so try the root first and then the likely subfolders.
    private static func url(for name: String, folder: String?) -> URL? {
        let bundle = Bundle.main
        if let url = bundle.url(forResource: name, withExtension: "png") {
            return url
        }
        var subdirectories: [String] = []
        if let folder = folder {
            subdirectories.append(folder)
            subdirectories.append("Generated/\(folder)")
        }
        subdirectories.append("Generated")
        for subdirectory in subdirectories {
            if let url = bundle.url(forResource: name, withExtension: "png", subdirectory: subdirectory) {
                return url
            }
        }
        return nil
    }

    private static func load(_ name: String, folder: String?) -> CGImage? {
        guard let url = url(for: name, folder: folder),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return upscaled(image)
    }

    private static func upscaled(_ image: CGImage) -> CGImage {
        let width = image.width * upscale
        let height = image.height * upscale
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return image
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }
}
