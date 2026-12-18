import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct DecodedPhoto {
    /// Extended linear sRGB, opaque RGBA, top left first. Keep values outside 0...1 for metering.
    let pixels: [Float]
    let width: Int
    let height: Int
    let originalWidth: Int
    let originalHeight: Int
    let isRaw: Bool
    let camera: String
    let exif: String
}

private enum DecodeError: LocalizedError {
    case invalid, rawUnsupported, render

    var errorDescription: String? {
        switch self {
        case .invalid: return "无法读取照片，请检查文件是否完整、可访问且格式受支持。"
        case .rawUnsupported: return "系统无法解码这份 RAW。请检查机型和压缩格式，或转为 DNG 再试。"
        case .render: return "照片解码失败，请检查文件或换一张照片。"
        }
    }
}

private let linearSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
private let decodeContext = CIContext(options: [
    .workingColorSpace: linearSpace, .workingFormat: CIFormat.RGBAf, .cacheIntermediates: false
])

private func cameraInfo(_ properties: NSDictionary) -> (String, String) {
    let tiff = properties[kCGImagePropertyTIFFDictionary] as? NSDictionary
    let model = (tiff?[kCGImagePropertyTIFFModel] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let exif = properties[kCGImagePropertyExifDictionary] as? NSDictionary
    func decimal(_ value: Double) -> String {
        String(format: "%.1f", value).replacingOccurrences(of: #".0$"#, with: "", options: .regularExpression)
    }
    var parts = [String]()
    if let focal = (exif?[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue, focal > 0 {
        parts.append("\(decimal(focal)) mm")
    }
    if let f = (exif?[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue, f > 0 {
        parts.append("ƒ/\(decimal(f))")
    }
    if let t = (exif?[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue, t > 0 {
        parts.append(t <= 0.5 ? String(format: "1/%.0f s", 1 / t) : "\(decimal(t)) s")
    }
    if let iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first, iso.intValue > 0 {
        parts.append("ISO \(iso.intValue)")
    }
    return (model, parts.joined(separator: " · "))
}

private func developRaw(_ url: URL, maxEdge: Int) throws -> (CIImage, CGSize) {
    guard let raw = CIRAWFilter(imageURL: url), !raw.supportedDecoderVersions.isEmpty else {
        throw DecodeError.rawUnsupported
    }
    // Keep the as-shot white balance. Remove display curves, exposure offsets and local adjustments.
    raw.boostAmount = 0
    raw.boostShadowAmount = 0
    raw.exposure = 0
    raw.baselineExposure = 0
    raw.shadowBias = 0
    raw.extendedDynamicRangeAmount = 1
    raw.isGamutMappingEnabled = false
    if raw.isLocalToneMapSupported { raw.localToneMapAmount = 0 }
    if raw.isContrastSupported { raw.contrastAmount = 0 }
    if raw.isDetailSupported { raw.detailAmount = 0 }
    if raw.isSharpnessSupported { raw.sharpnessAmount = 0 }
    if raw.isLuminanceNoiseReductionSupported { raw.luminanceNoiseReductionAmount = 0 }
    if raw.isColorNoiseReductionSupported { raw.colorNoiseReductionAmount = 0 }
    if #available(macOS 26.0, *), raw.isHighlightRecoverySupported { raw.isHighlightRecoveryEnabled = false }

    let size = raw.nativeSize
    let oriented = raw.orientation.rawValue >= 5 ? CGSize(width: size.height, height: size.width) : size
    raw.scaleFactor = min(1, Float(maxEdge) / Float(max(size.width, size.height)))
    guard let image = raw.outputImage else { throw DecodeError.rawUnsupported }
    return (image, oriented)
}

func decodePhoto(_ url: URL, maxEdge: Int) throws -> DecodedPhoto {
    guard maxEdge > 0,
          let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let type = CGImageSourceGetType(source) as String?,
          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary? else {
        throw DecodeError.invalid
    }
    // Some RAW files also contain a valid JPEG. Never let a failed RAW develop use that preview.
    let rawSuffixes: Set<String> = ["nef", "nrw", "cr2", "cr3", "crw", "arw", "srf", "sr2", "raf", "dng",
                                   "rw2", "rwl", "orf", "ori", "pef", "iiq", "3fr", "erf", "mos", "raw", "kdc"]
    let isRaw = UTType(type)?.conforms(to: .rawImage) == true || type.hasSuffix(".raw-image")
    let image: CIImage
    let size: CGSize
    if isRaw {
        (image, size) = try developRaw(url, maxEdge: maxEdge)
    } else {
        if rawSuffixes.contains(url.pathExtension.lowercased()) { throw DecodeError.rawUnsupported }
        guard let photo = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw DecodeError.invalid
        }
        size = photo.extent.size
        image = photo.composited(over: CIImage(color: .black).cropped(to: photo.extent))
    }
    guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite,
          !image.extent.isEmpty, !image.extent.isInfinite else { throw DecodeError.invalid }

    let scale = min(1, CGFloat(maxEdge) / max(size.width, size.height))
    let width = max(1, Int((size.width * scale).rounded()))
    let height = max(1, Int((size.height * scale).rounded()))
    let transform = CGAffineTransform(scaleX: CGFloat(width) / image.extent.width,
                                      y: CGFloat(height) / image.extent.height)
        .translatedBy(x: -image.extent.minX, y: -image.extent.minY)
    let output = image.clampedToExtent().transformed(by: transform, highQualityDownsample: true)
        .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    var pixels = [Float](repeating: 0, count: width * height * 4)
    do {
        try pixels.withUnsafeMutableBytes { buffer in
            let target = CIRenderDestination(bitmapData: buffer.baseAddress!, width: width, height: height,
                bytesPerRow: width * 4 * MemoryLayout<Float>.stride, format: .RGBAf)
            target.colorSpace = linearSpace
            target.isFlipped = true
            target.isClamped = false
            target.alphaMode = .unpremultiplied
            let task = try decodeContext.startTask(toRender: output, to: target)
            _ = try task.waitUntilCompleted()
        }
    } catch {
        throw isRaw ? DecodeError.rawUnsupported : DecodeError.render
    }
    guard pixels[(height / 2 * width + width / 2) * 4 + 3] > 0 else { throw DecodeError.render }
    let (camera, exif) = cameraInfo(info)
    return DecodedPhoto(pixels: pixels, width: width, height: height,
                        originalWidth: Int(size.width), originalHeight: Int(size.height),
                        isRaw: isRaw, camera: camera, exif: exif)
}
