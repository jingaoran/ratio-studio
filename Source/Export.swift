import Foundation
import CoreGraphics
import CoreText
import ImageIO

struct ExportPhoto {
    let name: String
    let camera: String
    let exif: String
    let isRaw: Bool
    let width: Int
    let height: Int
    let reading: Reading
    let jpegs: [Data]  // Preview, then one full-frame JPEG per target ratio.

    var actual: [Double] = []

    fileprivate var method: String {
        if reading.manual { return "手动取样" }
        if reading.area.regions != nil {return "面部受光区与阴影区"}
        return reading.area.face == nil ? "画面两点估算" : "脸颊两点估算"
    }
}

private func decimal(_ value: Double, _ digits: Int = 2) -> String {
    String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), digits, value)
}

// Treat all metadata as untrusted, including camera fields. Quoting alone does
// not stop spreadsheets from interpreting a leading equals sign as a formula.
private func csvCell(_ text: String) -> String {
    var s = text.components(separatedBy: .controlCharacters).joined(separator: " ")
    let cleaned = s.precomposedStringWithCompatibilityMapping
        .trimmingCharacters(in: .whitespacesAndNewlines.union(.illegalCharacters)
            .union(CharacterSet(charactersIn: "\u{feff}\u{200b}")))
    if let initial = cleaned.first, "=+-@".contains(initial) { s = "'" + s }
    return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
}

private func summarySheet(_ photo: ExportPhoto, ratio: Double) throws -> Data {
    let w = 2340, margin = 66, gap = 24, tile = (w - margin * 2 - 2 * gap) / 3
    let reading = photo.reading
    let frame = reading.area.face == nil ? CGRect(x: 0, y: 0, width: photo.width, height: photo.height)
                                         : reading.framing(photo.width, photo.height)
    let tileHeight = Int((Double(tile) * min(1.5, max(0.5, frame.height / frame.width))).rounded())
    let top = reading.warning.isEmpty ? 244 : 298
    let rowHeight = tileHeight + 120
    let h = top + rowHeight * 2 + 104
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w,
                            space: displaySpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
        throw StudioError("内存不足，无法生成对比总览。")
    }
    func ink(_ rgb: Int) -> CGColor {
        CGColor(colorSpace: displaySpace, components: [CGFloat(rgb >> 16) / 255,
            CGFloat((rgb >> 8) & 255) / 255, CGFloat(rgb & 255) / 255, 1])!
    }
    let white = ink(0xf5f3ef), muted = ink(0xb2b2b6), orange = ink(0xffa35c)
    c.setFillColor(ink(0x19191b))
    c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.interpolationQuality = .high

    // The input baseline is measured from the top, just like image cropping.
    func label(_ text: String, x: Int, y: Int, width: Int, size: CGFloat,
               _ color: CGColor, bold: Bool = false, right: Bool = false) {
        let font = CTFontCreateWithName((bold ? "PingFangSC-Semibold" : "PingFangSC-Regular") as CFString, size, nil)
        func line(_ str: String) -> CTLine {
            let attrs = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
            return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, str as CFString, attrs))
        }
        let clean = text.components(separatedBy: .controlCharacters).joined(separator: " ")
        let source = line(clean)
        let result = CTLineCreateTruncatedLine(source, Double(width - 8), .middle, line("…")) ?? source
        let shift = right ? Double(width) - CTLineGetTypographicBounds(result, nil, nil, nil) : 0
        c.saveGState()
        c.clip(to: CGRect(x: x, y: 0, width: width, height: h))
        c.textPosition = CGPoint(x: CGFloat(x) + max(0, shift), y: CGFloat(h - y))
        CTLineDraw(result, c)
        c.restoreGState()
    }
    let content = w - 2 * margin
    let split = content - 825
    label("光比工作室    /    六档参考", x: margin, y: 75, width: split, size: 33, orange, bold: true)
    label(photo.name, x: margin, y: 155, width: split, size: 61, white, bold: true)
    let details = [photo.isRaw ? "RAW" : "非 RAW", photo.camera, photo.exif].filter { !$0.isEmpty }
    label(details.joined(separator: "    ·    "), x: margin, y: 208, width: split, size: 29, muted)
    let rightX = w - margin - 800
    label("原图测算光比    /    " + photo.method, x: rightX, y: 75, width: 800, size: 31, muted, right: true)
    label("\(decimal(ratio)) ∶ 1", x: rightX, y: 155, width: 800, size: 66, orange, bold: true, right: true)
    label("亮暗相差 \(decimal(log2(ratio))) EV", x: rightX, y: 208, width: 800, size: 30, white, right: true)
    if !reading.warning.isEmpty {
        label(reading.warning, x: margin, y: 259, width: content, size: 29, orange)
    }

    for (i, target) in targetRatios.enumerated() {
        try autoreleasepool {
            guard let src = CGImageSourceCreateWithData(photo.jpegs[i+1] as CFData, nil),
                  let full = CGImageSourceCreateImageAtIndex(src, 0, nil),
                  let image = full.cropping(to: frame.integral) else {
                throw StudioError("无法读取第 \(i + 1) 档参考图。")
            }
            let x = margin + (tile + gap) * (i % 3), y = top + rowHeight * (i / 3)
            let box = CGRect(x: x, y: h - y - tileHeight, width: tile, height: tileHeight)
            let scale = min(box.width / CGFloat(image.width), box.height / CGFloat(image.height))
            let dx = (box.width - CGFloat(image.width) * scale) / 2
            let dy = (box.height - CGFloat(image.height) * scale) / 2
            c.setFillColor(ink(0x0a0a0b))
            c.fill(box)
            c.draw(image, in: box.insetBy(dx: dx, dy: dy).integral)
            label("\(target) ∶ 1", x: x, y: y + tileHeight + 66, width: 146, size: 48, white, bold: true)
            c.setFillColor(ink(0x59595d))
            c.fill(CGRect(x: x + 154, y: h - y - tileHeight - 66, width: 2, height: 36))
            label("\(decimal(log2(Double(target)))) EV", x: x + 188, y: y + tileHeight + 62,
                  width: tile - 188, size: 34, muted)
            if photo.actual.indices.contains(i) {
                let actual=photo.actual[i]
                let value=actual>0 ? decimal(actual)+" ∶ 1" : "无法复测"
                label("复测 "+value, x:x+380,y:y+62,width:tile-380,size:29,muted,right:true)
            }
        }
    }
    c.setFillColor(ink(0x414144))
    c.fill(CGRect(x: margin, y: 104, width: content, height: 2))
    let foot=reading.area.regions != nil ? "按原片相同区域复测。光比 = 受光区平均线性亮度 ÷ 阴影区平均线性亮度。六档为面部明暗模拟。" : "六档均为同一张照片的局部明暗模拟。光比取自两处样本的线性亮度，不能直接推算灯具功率。"
    label(foot,
          x: margin, y: h - 42, width: content, size: 30, muted)
    guard let result = c.makeImage() else { throw StudioError("无法生成对比总览。") }
    return try jpegData(result, quality: 0.94)
}

private func exportFolderName(_ name: String, number: Int) -> String {
    let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\?*<>|\""))
    let stem = (name as NSString).deletingPathExtension.components(separatedBy: forbidden)
        .joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
    var short = ""
    for ch in stem {
        if short.utf8.count + ch.utf8.count > 160 { break }
        short.append(ch)
    }
    return String(format: "%02d ", number) + (short.isEmpty ? "照片" : short)
}

/// Publish the whole batch together. Never overwrite an older export or modify the source files.
func exportPhotos(_ photos: [ExportPhoto], to parent: URL) throws -> URL {
    guard !photos.isEmpty else { throw StudioError("请先选择已测算的照片。") }
    let fm = FileManager.default
    let staging = parent.appendingPathComponent(".studio-\(UUID())", isDirectory: true)
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    var published = false
    defer { if !published { try? fm.removeItem(at: staging) } }
    var rows = [["序号", "文件名", "测算光比（亮/暗）", "亮暗差（EV）", "取样方式", "亮侧线性亮度", "暗侧线性亮度",
                 "亮侧 X（px）", "亮侧 Y（px）", "暗侧 X（px）", "暗侧 Y（px）", "半径（px）", "预览宽（px）", "预览高（px）",
                 "解码类型", "相机", "拍摄参数", "提示", "参考图目录"]]
    rows[0] += ["受光区像素数","阴影区像素数","分区图左上 X","分区图左上 Y"] + targetRatios.map{"目标 "+String($0)+":1 的 JPG 复测光比"}
    for (i, photo) in photos.enumerated() {
        let reading = photo.reading, area = reading.area
        guard photo.width > 0, photo.height > 0, photo.jpegs.count == targetRatios.count + 1,
              let ratio = reading.ratio, ratio.isFinite, ratio >= 1 else {
            throw StudioError("第 \(i + 1) 张照片尚未完成测算，请确认取样点。")
        }
        let name = exportFolderName(photo.name, number: i+1)
        let folder = staging.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        for (index, target) in targetRatios.enumerated() {
            let file = String(format: "%02d-1.jpg", target)
            try photo.jpegs[index+1].write(to: folder.appendingPathComponent(file))
        }
        let overview = try autoreleasepool { try summarySheet(photo, ratio: ratio) }
        try overview.write(to: folder.appendingPathComponent("光比总览.jpg"))
        let z=area.regions
        if let z=z {
            try z.mask.write(to:folder.appendingPathComponent("测光区域.png"))
            let overlay=try faceSheet(photo,z)
            try overlay.write(to:folder.appendingPathComponent("面部测光.jpg"))
        }
        rows.append([String(i+1), photo.name, decimal(ratio, 4), decimal(log2(ratio), 4), photo.method,
                     decimal(reading.high, 9), decimal(reading.low, 9), decimal(area.a.x), decimal(area.a.y),
                     decimal(area.b.x), decimal(area.b.y), decimal(area.radius), String(photo.width), String(photo.height),
                     photo.isRaw ? "RAW" : "非 RAW", photo.camera, photo.exif, reading.warning, name])
        let row=rows.count-1
        if let z=z {
            for col in 7...11 {rows[row][col]=""}
            rows[row] += [String(z.litCount),String(z.shadeCount),String(z.x),String(z.y)]
            rows[row] += targetRatios.indices.map { photo.actual.indices.contains($0) ? decimal(photo.actual[$0],4) : "" }
        } else {rows[row] += Array(repeating:"",count:4+targetRatios.count)}
    }
    let csv = "\u{feff}" + rows.map { $0.map(csvCell).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    try Data(csv.utf8).write(to: staging.appendingPathComponent("光比测算.csv"))
    var n = 1
    while true {
        let folder = parent.appendingPathComponent(n == 1 ? "光比参考" : "光比参考 \(n)", isDirectory: true)
        do {
            try fm.moveItem(at: staging, to: folder)
            published = true
            return folder
        } catch CocoaError.fileWriteFileExists { n += 1 }
    }
}

private func faceSheet(_ photo:ExportPhoto, _ z:FaceLight)throws->Data {
    let bounds=photo.reading.framing(photo.width,photo.height).integral
    let w=1180,h=1340
    guard let src=CGImageSourceCreateWithData(photo.jpegs[0] as CFData,nil),
          let image=CGImageSourceCreateImageAtIndex(src,0,nil)?.cropping(to:bounds),
          let mask=CGImage(pngDataProviderSource:CGDataProvider(data:z.mask as CFData)!,decode:nil,shouldInterpolate:true,intent:.defaultIntent),
          let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:displaySpace,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
    else {throw StudioError("无法读取面部明暗分区。")}
    let scale=Double(w)/bounds.width
    c.setFillColor(gray:0.095,alpha:1)
    c.fill(CGRect(x:0,y:0,width:w,height:h))
    c.interpolationQuality = .high
    c.draw(image,in:CGRect(x:0,y:h-w,width:w,height:w))
    c.setAlpha(0.48)
    c.draw(mask,in:CGRect(x:(Double(z.x)-bounds.minX)*scale,y:Double(h)-(Double(z.y+z.h)-bounds.minY)*scale,
                           width:Double(z.w)*scale,height:Double(z.h)*scale))
    c.setAlpha(1)
    func label(_ s:String,_ x:Int,_ y:Int,_ color:CGColor,_ size:CGFloat) {
        let font=CTFontCreateWithName("PingFangSC-Medium" as CFString,size,nil)
        let attrs=[kCTForegroundColorAttributeName:color,kCTFontAttributeName:font] as CFDictionary
        let line=CTLineCreateWithAttributedString(CFAttributedStringCreate(nil,s as CFString,attrs))
        c.textPosition=CGPoint(x:x,y:y)
        CTLineDraw(line,c)
    }
    let white=CGColor(gray:0.95,alpha:1)
    label("面部光比   "+decimal(z.lit/z.shade)+" ∶ 1     /     "+decimal(log2(z.lit/z.shade))+" EV",42,96,white,40)
    label("●  受光区均值   "+decimal(z.lit,5),42,34,CGColor(red:1,green:0.69,blue:0.28,alpha:1),31)
    label("●  阴影区均值   "+decimal(z.shade,5),594,34,CGColor(red:0.33,green:0.78,blue:1,alpha:1),31)
    guard let rendered=c.makeImage() else {throw StudioError("无法生成面部测光图。")}
    return try jpegData(rendered)
}
