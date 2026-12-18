import Foundation
import CoreGraphics
import ImageIO

let targetRatios = [1, 2, 4, 8, 10, 16]
let previewEdge = 2400
let displaySpace = CGColorSpace(name: CGColorSpace.sRGB)!

struct StudioError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func jpegData(_ image: CGImage, quality: Double = 0.94) throws -> Data {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
        throw StudioError("无法创建 JPEG 图像。")
    }
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw StudioError("无法生成参考图。") }
    return data as Data
}

struct Reading {
    let area: MeterSelection
    let high: Double
    let low: Double
    let manual: Bool
    let warning: String
    var ratio: Double? { low > 1e-7 && high.isFinite && low.isFinite ? high / low : nil }

    init(_ photo: DecodedPhoto, _ selection: MeterSelection, manual: Bool) {
        self.manual = manual
        if let zones = selection.regions, !manual {
            area=selection
            high=zones.lit
            low=zones.shade
            warning = high/low<1.3 ? "面部光线较均匀，明暗分区仅供参考。" : high/low>50 ? "面部反差较大，请核对阴影区。" : ""
            return
        }
        let w = Double(photo.width), h = Double(photo.height)
        func clamp(_ p: MeterPoint) -> MeterPoint {
            MeterPoint(x: min(w-0.5, max(0.5, p.x)), y: min(h-0.5, max(0.5, p.y)))
        }
        let a = clamp(selection.a), b = clamp(selection.b)
        let d = hypot(a.x-b.x, a.y-b.y)
        let r = max(1, min(selection.radius, 0.4*d, min(w,h)*0.1))
        let ya = sampleLuma(photo, at: a, radius: r), yb = sampleLuma(photo, at: b, radius: r)
        let swapped = ya < yb
        high = max(ya, yb)
        low = d < 2.5 ? 0 : min(ya, yb)
        area = MeterSelection(a: swapped ? b : a, b: swapped ? a : b, radius: r, face: selection.face)
        if d < 2.5 { warning = "请将两个取样点分开。" }
        else if low <= 1e-7 { warning = "暗侧接近全黑，无法可靠计算。请移动取样点。" }
        else if high / low > 64 { warning = "亮暗相差超过 6 档，请确认暗部仍有细节。" }
        else if high > 0.96 { warning = "亮侧可能过曝，请避开高光。" }
        else { warning = "" }
    }

    // A square framing the two patches, used for all six comparisons and the export sheet.
    func framing(_ w: Int, _ h: Int) -> CGRect {
        let a = area.a, b = area.b, width = Double(w), height = Double(h)
        let dist = hypot(a.x-b.x,a.y-b.y)
        var x = (a.x+b.x)*0.5, y = (a.y+b.y)*0.5
        var side = max(dist*2.05, area.radius*12, min(width,height)*0.2)
        if let face = area.face, face.insetBy(dx: -face.width*0.22, dy: -face.height*0.22).contains(CGPoint(x: x,y: y)) {
            x = face.midX
            y = face.midY - face.height*0.08
            side = max(1.62*max(face.width, face.height), min(side, 1.95*max(face.width, face.height)),
                       2.4*max(abs(x-a.x), abs(x-b.x), abs(y-a.y), abs(y-b.y)))
        }
        side = min(side, width, height)
        return CGRect(x: max(0, min(width-side, x-side/2)), y: max(0, min(height-side, y-side/2)), width: side, height: side)
    }
}

@inline(__always) private func unit(_ x: Float) -> Float { min(1, max(0, x)) }
@inline(__always) private func smooth(_ x: Float) -> Float {
    let f = unit(x)
    return f*f*(3-2*f)
}
@inline(__always) private func luminance(_ buf: UnsafeBufferPointer<Float>, _ i: Int) -> Float {
    max(0, 0.2126*buf[i] + 0.7152*buf[i+1] + 0.0722*buf[i+2])
}

// One exposure for all views of a RAW. The 99.9th percentile excludes isolated
// speculars. This multiplier is never used to calculate a reading.
func previewExposure(_ photo: DecodedPhoto) -> Float {
    guard photo.isRaw else { return 1 }
    var hist = [Int](repeating: 0, count: 4097), n = 0
    photo.pixels.withUnsafeBufferPointer { rgb in
        for i in stride(from: 0, to: rgb.count, by: 28) {
            let y = luminance(rgb, i)
            hist[Int(min(4096, y*2048))] += 1
            n += 1
        }
    }
    var top = max(1, n / 1000)
    for i in hist.indices.reversed() {
        top -= hist[i]
        if top <= 0 { return max(0.28, min(12, 0.72 * 2048 / Float(max(1,i)))) }
    }
    return 1
}

// A low frequency illumination field suppresses skin texture, eyelashes and noise.
// Use a small integral image to make the variable-width blur independent of radius.
private struct LightField {
    let columns: Int, rows: Int, step: Int
    let sum: [Float]
    init(_ photo: DecodedPhoto, radius: Double) {
        let s = max(1, Int(radius/4))
        let w = photo.width, h = photo.height
        let cols = (w+s-1)/s+1, rows = (h+s-1)/s+1
        var data = [Float](repeating: 0, count: cols*rows)
        photo.pixels.withUnsafeBufferPointer { buf in
            for y in 0..<h {
                let base = (y/s+1)*cols+1
                for x in 0..<w {
                    data[base+x/s] += luminance(buf,(y*w+x)*4)
                }
            }
        }
        for y in 1..<rows {
            var across: Float = 0
            for x in 1..<cols {
                let i = y*cols+x
                across += data[i]/Float(s*s)
                data[i] = across + data[i-cols]
            }
        }
        self.step = s
        self.columns = cols
        self.rows = rows
        self.sum = data
    }
    func average(_ x: Int, _ y: Int, _ r: Int) -> Float {
        let a = max(0,x-r), b = min(columns-1,x+r+1)
        let c = max(0,y-r), d = min(rows-1,y+r+1)
        return max(0, (sum[d*columns+b] - sum[c*columns+b] - sum[d*columns+a] + sum[c*columns+a]) / Float((b-a)*(d-c)))
    }
}

struct Relighting {
    let weight: [Float]
    let regions: FaceLight?
    let fillPattern:[Float]
    let spotBaseline:Float

    // The bright patch stays fixed. Interpolate log exposure across the shadow
    // side using both lighting and position. Feather near the edges of the face.
    init(_ photo: DecodedPhoto, _ reading: Reading) {
        let p = reading.area, r = Float(p.radius)
        let w = photo.width, h = photo.height
        spotBaseline=Float(reading.low)
        regions = reading.area.regions
        fillPattern=regions?.fillPattern(photo,p) ?? []
        if regions != nil {
            weight = []
            return
        }
        let ax = Float(p.a.x), ay = Float(p.a.y), bx = Float(p.b.x), by = Float(p.b.y)
        let dx = bx-ax, dy = by-ay, d = max(1,hypotf(dx,dy))
        let hi = Float(reading.high), lo = Float(reading.low)
        let stops = max(0.10,log2f(hi/lo))
        let field = LightField(photo, radius: max(p.radius,Double(d)*0.06))
        let near = max(1,Int(max(r,d*0.075)/Float(field.step)))
        let far = near*2
        let cols = field.columns, rows = field.rows
        var light = [Float](repeating: 0, count: cols*rows)
        for j in 0..<rows-1 {
            for i in 0..<cols-1 {
                let mean = 0.65 * field.average(i,j,near) + 0.35 * field.average(i,j,far)
                light[j*cols+i] = unit(log2f(hi/max(1e-7,mean))/stops)
            }
            light[j*cols+cols-1] = light[j*cols+cols-2]
        }
        for i in 0..<cols { light[(rows-1)*cols+i] = light[(rows-2)*cols+i] }
        var length = max(d*1.8, r*8)
        let mid = CGPoint(x: (p.a.x+p.b.x)/2,y: (p.a.y+p.b.y)/2)
        let onFace = p.face?.contains(mid) == true
        if let face = p.face, onFace { length = max(d*1.38,r*6,Float(face.height)*0.71) }
        else { length = max(length,Float(min(w,h))*0.65) }
        let invStep: Float = 1/Float(field.step)
        let falloff = max(1,min(d*0.32,d*0.49-r))
        let amount = 0.56 * smooth(stops/2.2)
        var map = [Float](repeating: 0,count: w*h)
        let x0 = max(0, Int(bx-length)), x1 = min(w,Int(bx+length)+1)
        let y0 = max(0, Int(by-length)), y1 = min(h,Int(by+length)+1)
        for y in y0..<y1 {
            let v = Float(y)+0.5-ay, byDist = v-dy
            let fj = max(0, (Float(y)+0.5)*invStep-0.5), j = Int(fj), fy = fj-Float(j)
            for x in x0..<x1 {
                let u = Float(x)+0.5-ax, bxDist = u-dx
                let rb = sqrtf(bxDist*bxDist+byDist*byDist)
                if rb >= length { continue }
                let ra = sqrtf(u*u+v*v)
                let t = (dx*u+dy*v)/(d*d)
                let fi = max(0,(Float(x)+0.5)*invStep-0.5), i = Int(fi), fx = fi-Float(i)
                let k = j*cols+i
                let top = light[k]*(1-fx)+light[k+1]*fx
                let bottom = light[k+cols]*(1-fx)+light[k+cols+1]*fx
                let shadow = top*(1-fy)+bottom*fy
                let geometry = smooth((t+0.16)/1.16)
                var value = geometry*(1-amount) + shadow*amount*smooth((t+0.52)/1.19)
                value *= smooth((length-rb)/(length*0.78))
                value *= smooth((ra-r)/falloff)
                map[y*w+x] = 1-(1-value)*smooth((rb-r)/falloff)
            }
        }
        weight = map
    }
}

private let transfer: [UInt8] = (0...32768).map { i in
    let v = Float(i)/32768
    let encoded: Float = v <= 0.0031308 ? 12.92*v : 1.055*powf(v,1/2.4)-0.055
    return UInt8(clamping: Int((encoded*255).rounded()))
}

func renderPhoto(_ photo: DecodedPhoto, exposure: Float, field: Relighting? = nil, stops: Float = 0,
                 grade:Grade?=nil, subject:[UInt8]=[], step:Int=1) throws -> Data {
    let w = photo.width/step, h = photo.height/step
    var bytes = Data(count: w*h*4)
    let map=field?.weight ?? [], face=field?.regions
    let target=(face?.lit ?? 1)/(face?.shade ?? 1)/exp2(Double(stops))
    let pattern=field?.fillPattern ?? []
    var ev=grade?.fill ?? face?.solve(photo,exposure,target:target,pattern:pattern) ?? stops
    if !photo.isRaw,let light=field,face==nil,grade==nil {
        let base=min(1,light.spotBaseline*exposure)
        let adjusted=min(1,base*exp2f(stops))
        ev += log2f((1-0.60*base)/(1-0.60*adjusted))
    }
    let tint=face?.fillTint ?? RGB(repeating:1)
    let scale=(0...4096).map { fillGain(Float($0)/4096,ev) }
    bytes.withUnsafeMutableBytes { ptr in
        let dest = ptr.bindMemory(to: UInt8.self)
        photo.pixels.withUnsafeBufferPointer { rgb in
            for row in 0..<h {
                let y=row*step+step/2
                for col in 0..<w {
                    let x=col*step+step/2, p=y*photo.width+x, k=p*4, out=(row*w+col)*4
                    var skin:Float=0, shadeMask:Float=0, shadow:Float=map.isEmpty ? 0:map[p]
                    if let f=face,x>=f.x,x<f.x+f.w,y>=f.y,y<f.y+f.h {
                        let u=(y-f.y)*f.w+x-f.x
                        skin=Float(f.coverage[u])/255
                        shadeMask=skin*Float(f.weight[u])/255
                        shadow=ev>0 ? pattern[u]:shadeMask
                    }
                    if let f=face,ev<0 {
                        let a=x-f.x+f.margin,b=y-f.y+f.margin,sw=f.w+2*f.margin
                        shadow=a>=0 && b>=0 && a<sw && b<f.h+2*f.margin ? f.shadow[b*sw+a]:0
                    }
                    var c=positive(RGB(rgb[k],rgb[k+1],rgb[k+2])*exposure)
                    if shadow>0 {c=relit(c,scale[Int(unit(shadow)*4096)],photo.isRaw,tint)}
                    if let g=grade {c=g.apply(c,skin:skin,shadow:shadeMask,person:subject.isEmpty ? 0:Float(subject[p])/255)}
                    dest[out]=transfer[Int(unit(c.x)*32768)]
                    dest[out+1]=transfer[Int(unit(c.y)*32768)]
                    dest[out+2]=transfer[Int(unit(c.z)*32768)]
                    dest[out+3]=255
                }
            }
        }
    }
    guard let provider = CGDataProvider(data: bytes as CFData),
          let img = CGImage(width: w,height: h,bitsPerComponent: 8,bitsPerPixel: 32,bytesPerRow: 4*w,
                space: displaySpace,bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider,decode: nil,shouldInterpolate: true,intent: .defaultIntent) else {
        throw StudioError("该照片无法生成预览。")
    }
    return try jpegData(img)
}
