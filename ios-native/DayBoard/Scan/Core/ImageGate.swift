import Foundation
import ImageIO
import CoreGraphics

/// Checks an image file before Smart Scan reads it, and makes the small copy that gets read.
/// The file's own bytes decide what it is (never its name or extension), its size is read from the header
/// before anything is decoded, and the full-size picture is never held in memory: ImageIO draws a copy at most
/// 2,560 px on the long side straight from the file. Metadata (location, camera, dates) isn't kept.
nonisolated enum ImageGate {
    enum Failure: Error, Equatable {
        case tooLarge, unsupported, animated, tooManyPixels, unreadable

        var message: String {
            switch self {
            case .tooLarge: "This image is over 10 MB. Try a screenshot or a smaller photo."
            case .unsupported: "Smart Scan reads JPEG, PNG and HEIC pictures only."
            case .animated: "Animated images can't be scanned. Try a still picture."
            case .tooManyPixels: "This image is too large to scan. Try a screenshot or a smaller photo."
            case .unreadable: "This image couldn't be opened. It may be damaged."
            }
        }
    }

    enum Format: Equatable { case jpeg, png, heic }

    /// What the first bytes say the file is.
    static func format(of data: Data) -> Format? {
        let b = [UInt8](data.prefix(12))
        guard b.count >= 12 else { return nil }
        if b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return .jpeg }
        if b[0...7].elementsEqual([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        // HEIC: an ISO box "ftyp" with a still-image brand. Image sequences (msf1, hevs) are refused.
        if b[4...7].elementsEqual(Array("ftyp".utf8)) {
            let brand = String(decoding: b[8...11], as: UTF8.self)
            if ["heic", "heix", "mif1"].contains(brand) { return .heic }
        }
        return nil
    }

    /// A PNG must end with its IEND block and a JPEG with its end marker; ImageIO would otherwise draw a
    /// cut-off file with the missing part blank.
    static func isCutOff(_ data: Data, _ format: Format) -> Bool {
        let tail = [UInt8](data.suffix(format == .jpeg ? 1024 : 12))
        switch format {
        case .png: return !tail.starts(with: [0, 0, 0, 0]) || !tail[4...7].elementsEqual(Array("IEND".utf8))
        case .jpeg: return !zip(tail, tail.dropFirst()).contains { $0 == 0xFF && $1 == 0xD9 }
        case .heic: return false
        }
    }

    private static let typeFor: [Format: String] = [.jpeg: "public.jpeg", .png: "public.png", .heic: "public.heic"]

    /// Checks the file and returns the copy to read.
    static func prepare(_ data: Data) throws -> CGImage {
        guard data.count <= ScanLimits.maxFileBytes else { throw Failure.tooLarge }
        guard let format = format(of: data) else { throw Failure.unsupported }
        guard !isCutOff(data, format) else { throw Failure.unreadable }
        let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, noCache),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw Failure.unreadable }
        // ImageIO must agree with the bytes (a renamed video or a disguised file fails here).
        guard let type = CGImageSourceGetType(source) as String?, type == typeFor[format]
                || (format == .heic && type == "public.heif") else { throw Failure.unsupported }
        guard CGImageSourceGetCount(source) == 1 else { throw Failure.animated }
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { throw Failure.unreadable }
        guard width.multipliedReportingOverflow(by: height).partialValue <= ScanLimits.maxPixels,
              width <= 20_000, height <= 20_000 else { throw Failure.tooManyPixels }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // applies the photo's rotation
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: ScanLimits.maxSide
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { throw Failure.unreadable }
        return image
    }

    /// A picture from the camera is already decoded; this only makes it small enough to read.
    static func shrink(_ image: CGImage) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > ScanLimits.maxSide else { return image }
        let scale = CGFloat(ScanLimits.maxSide) / CGFloat(longest)
        let w = max(1, Int(CGFloat(image.width) * scale)), h = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage() ?? image
    }

    /// Turns the picture a quarter turn clockwise.
    static func rotateClockwise(_ image: CGImage) -> CGImage? {
        let w = image.height, h = image.width
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(h))
        context.rotate(by: -.pi / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    /// Keeps the part of the picture inside `rect`, given in 0…1 of the width and height (top-left origin).
    static func crop(_ image: CGImage, to rect: CGRect) -> CGImage? {
        let r = CGRect(x: rect.minX * CGFloat(image.width), y: rect.minY * CGFloat(image.height),
                       width: rect.width * CGFloat(image.width), height: rect.height * CGFloat(image.height)).integral
        guard r.width >= 40, r.height >= 40 else { return nil }
        return image.cropping(to: r)
    }
}
