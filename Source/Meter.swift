import Foundation
import CoreGraphics
import Vision

/// Image pixel coordinates, origin at the top left.
struct MeterPoint {
    let x: Double
    let y: Double
}

struct MeterSelection {
    let a: MeterPoint
    let b: MeterPoint
    let radius: Double
    let face: CGRect?
    var regions: FaceLight? = nil
}

private func luma(_ photo: DecodedPhoto, _ offset: Int) -> Float {
    let p = photo.pixels
    return max(0, 0.2126 * p[offset] + 0.7152 * p[offset + 1] + 0.0722 * p[offset + 2])
}

/// Symmetric 10% trimming reduces sensitivity to skin highlights, noise and bad pixels.
/// The display transform below is never applied to metered pixels.
func sampleLuma(_ photo: DecodedPhoto, at point: MeterPoint, radius: Double) -> Double {
    spotStats(photo, at: point, radius: radius).y
}

private func spotStats(_ photo: DecodedPhoto, at point: MeterPoint, radius: Double) -> (y: Double, spread: Double) {
    guard photo.width > 0, photo.height > 0 else { return (0, 0) }
    let x = max(0.5, min(Double(photo.width) - 0.5, point.x))
    let y = max(0.5, min(Double(photo.height) - 0.5, point.y))
    let r = max(0.71, min(Double(max(photo.width, photo.height)), radius))
    let x0 = max(0, Int(x - r)), x1 = min(photo.width - 1, Int(x + r))
    let y0 = max(0, Int(y - r)), y1 = min(photo.height - 1, Int(y + r))
    var values = [Float]()
    values.reserveCapacity((x1 - x0 + 1) * (y1 - y0 + 1))
    for row in y0...y1 {
        let dy = Double(row) + 0.5 - y
        for col in x0...x1 {
            let dx = Double(col) + 0.5 - x
            if dx * dx + dy * dy <= r * r {
                let value = luma(photo, (row * photo.width + col) * 4)
                if value.isFinite { values.append(value) }
            }
        }
    }
    guard !values.isEmpty else { return (0, 0) }
    values.sort()
    let trim = values.count / 10
    let middle = values[trim..<(values.count - trim)]
    let mean = middle.reduce(0.0) { $0 + Double($1) } / Double(middle.count)
    let q20 = Double(values[values.count / 5]), q80 = Double(values[values.count * 4 / 5])
    return (mean, log2((q80 + 1e-7) / (q20 + 1e-7)))
}

private func detectionImage(_ photo: DecodedPhoto) -> CGImage? {
    // Make a separate, exposure-normalized proxy. Dark studio RAWs need lifting
    // for reliable landmark detection even when their linear data is usable.
    var levels = [Float]()
    for i in stride(from: 0, to: photo.pixels.count, by: 4 * 113) {
        let y = luma(photo, i)
        if y.isFinite { levels.append(y) }
    }
    guard !levels.isEmpty else { return nil }
    levels.sort()
    let exposure = 1 / max(0.001, levels[Int(Double(levels.count - 1) * 0.995)])
    let scale = min(1, 1440 / Double(max(photo.width, photo.height)))
    let w = max(1, Int(Double(photo.width) * scale))
    let h = max(1, Int(Double(photo.height) * scale))
    var data = Data(count: w * h)
    data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
        for row in 0..<h {
            let start = (row * photo.height / h) * photo.width
            for col in 0..<w {
                let y = min(16, luma(photo, (start + col * photo.width / w) * 4) * exposure)
                buffer[row * w + col] = UInt8(255 * sqrt(y / (y + 0.35)))
            }
        }
    }
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8,
                   bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                   bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: true,
                   intent: .defaultIntent)
}

private func cheeks(_ photo: DecodedPhoto, _ face: VNFaceObservation) -> MeterSelection? {
    guard let landmarks = face.landmarks,
          let contour = landmarks.faceContour?.normalizedPoints, contour.count == 17,
          let nose = landmarks.nose?.normalizedPoints, nose.count == 8 else { return nil }
    let bounds = VNImageRectForNormalizedRect(face.boundingBox, photo.width, photo.height)
    let rect = CGRect(x: bounds.minX, y: Double(photo.height) - bounds.maxY,
                      width: bounds.width, height: bounds.height)
    func pixel(_ p: CGPoint) -> MeterPoint {
        MeterPoint(x: rect.minX + p.x * rect.width, y: rect.maxY - p.y * rect.height)
    }
    func between(_ p: MeterPoint, _ q: MeterPoint, _ fraction: Double) -> MeterPoint {
        MeterPoint(x: p.x + (q.x - p.x) * fraction, y: p.y + (q.y - p.y) * fraction)
    }
    // In a three-quarter view, the far cheek may be hidden by the nose.
    // Sample the lit and shaded regions of the visible cheek in that case.
    let left = pixel(contour[14]), right = pixel(contour[2])
    let noseL = pixel(nose[1]), noseR = pixel(nose[7])
    let spanL = hypot(left.x - noseL.x, left.y - noseL.y)
    let spanR = hypot(right.x - noseR.x, right.y - noseR.y)
    let r = max(1.5, rect.width * 0.043)
    let norm = max(1, hypot(left.x - right.x, left.y - right.y))
    let dx = (left.y - right.y) / norm, dy = (right.x - left.x) / norm
    var candidates = [(p: MeterPoint, y: Double, side: Int, cost: Double)]()
    for (side, rim, nose, span) in [(0, left, noseL, spanL), (1, right, noseR, spanR)] {
        guard span > 3.4 * r else { continue }
        let start = max(1.5 * r / span, span > 0.45 * rect.width ? 0.465 : 0.39)
        let end = min(1 - 1.3 * r / span, 0.80)
        let first = candidates.count
        var noisy = 0
        for step in 0...6 {
            let t = start + (end - start) * Double(step) / 6
            let center = between(rim, nose, t)
            for row in -1...1 {
                let shift = r * Double(row)
                let p = MeterPoint(x: center.x + shift * dx, y: center.y + shift * dy)
                guard p.x > r, p.x < Double(photo.width) - r,
                      p.y > r, p.y < Double(photo.height) - r else { continue }
                let stats = spotStats(photo, at: p, radius: r)
                guard stats.y > 0 else { continue }
                // Prefer evenly lit patches near each cheek's center. Steep
                // local variation often means hair, an edge or a highlight.
                if stats.spread > 0.9 { noisy += 1 }
                let cost = stats.spread * 1.4 + abs(0.60 - t) + 0.12 * Double(abs(row))
                candidates.append((p, stats.y, side, cost))
            }
        }
        // A heavily textured cheek may be covered by hair. Keep its spots as
        // a fallback for hard lighting with strong gradients on both sides.
        if noisy > 10 {
            for i in first..<candidates.count { candidates[i].cost += 2.5 }
        }
    }
    var result: MeterSelection?
    var best = -Double.infinity
    for a in candidates {
        for b in candidates where a.y >= b.y {
            let distance = hypot(a.p.x - b.p.x, a.p.y - b.p.y)
            guard distance > r * 2.8 else { continue }
            let score = log2(a.y / b.y) - a.cost - b.cost + (a.side == b.side ? 0 : 0.45)
            if score > best {
                result = MeterSelection(a: a.p, b: b.p, radius: r, face: rect)
                best = score
            }
        }
    }
    return result
}

private func sceneMeter(_ photo: DecodedPhoto) -> MeterSelection {
    let w = Double(photo.width), h = Double(photo.height)
    let radius = max(0.75, min(w, h) * 0.025)
    var grid = [(spot: MeterPoint, y: Double)]()
    for row in 1...11 {
        for col in 1...15 {
            let spot = MeterPoint(x: w * Double(col) / 16, y: h * Double(row) / 12)
            grid.append((spot, sampleLuma(photo, at: spot, radius: radius)))
        }
    }
    grid.sort { $0.y < $1.y }
    // Avoid empty black borders when there is sufficient tonal range inside.
    // Keep pure black in an otherwise uniform two-tone image so the caller
    // can flag an unmeasurable shadow instead of reporting a flat reading.
    let peak = grid.last?.y ?? 0
    let usable = grid.filter { $0.y > peak * 0.001 }
    if usable.count > 10, usable[usable.count / 5].y < usable[usable.count * 4 / 5].y * 0.98 {
        grid = usable
    }
    let low = grid[grid.count / 5].y, high = grid[grid.count * 4 / 5].y
    func bestSpot(_ reference: Double, near x: Double, avoid: MeterPoint? = nil) -> MeterPoint {
        var best = MeterPoint(x: x * w, y: h * 0.5)
        var cost = Double.infinity
        for entry in grid {
            let p = entry.spot
            if let other = avoid, hypot(p.x - other.x, p.y - other.y) < radius * 4 { continue }
            let deviation = abs(entry.y - reference) / max(1e-7, reference)
            let penalty = deviation + 0.25 * hypot(p.x / w - x, p.y / h - 0.5)
            if penalty < cost { cost = penalty; best = p }
        }
        return best
    }
    let a = bestSpot(high, near: 0.32)
    let b = bestSpot(low, near: 0.68, avoid: a)
    let ya = sampleLuma(photo, at: a, radius: radius)
    let yb = sampleLuma(photo, at: b, radius: radius)
    return MeterSelection(a: ya >= yb ? a : b, b: ya >= yb ? b : a, radius: radius, face: nil)
}

func autoMeter(_ photo: DecodedPhoto) -> MeterSelection {
    if min(photo.width, photo.height) >= 64, let proxy = detectionImage(photo) {
        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        request.constellation = .constellation76Points
        let handler = VNImageRequestHandler(cgImage: proxy, options: [:])
        if (try? handler.perform([request])) != nil {
            let faces = (request.results ?? []).sorted { $0.boundingBox.width > $1.boundingBox.width }
            for face in faces where face.confidence >= 0.5 {
                if var selection = cheeks(photo, face), let bounds=selection.face {
                    selection.regions = FaceLight(photo,face,bounds)
                    return selection
                }
            }
        }
    }
    return sceneMeter(photo)
}
