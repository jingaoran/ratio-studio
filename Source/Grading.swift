import Foundation
import CoreGraphics
import ImageIO
import Vision
import CoreImage

typealias RGB = SIMD3<Float>
@inline(__always) func yOf(_ c:RGB)->Float { 0.2126*c.x + 0.7152*c.y + 0.0722*c.z }
@inline(__always) func bounded(_ x:Float)->Float { min(1,max(0,x)) }
@inline(__always) func positive(_ c:RGB)->RGB { RGB(max(0,c.x),max(0,c.y),max(0,c.z)) }

// Fixed key plus variable fill. Interior shadows have little key. At the
// terminator retain the key component even when the fill goes to zero.
@inline(__always) func fillGain(_ w:Float,_ stops:Float)->Float {
    if stops>=0 { return 1+w*(exp2f(stops)-1) }
    let inv=1-w, cube=inv*inv*inv, key=cube*cube
    return key+(1-key)*exp2f(stops*w)
}

@inline(__always) func relit(_ input:RGB,_ gain:Float,_ raw:Bool,_ tint:RGB)->RGB {
    if gain == 1 { return input }
    let y=max(0,yOf(input))
    // Invert a mild display shoulder, change exposure and reapply the
    // shoulder. The composed transform is exactly identity at unity gain.
    let factor=raw ? gain : gain/(1+0.60*min(1,y)*(gain-1))
    let rgb=input*factor
    if factor>=1 { return rgb }
    let ev=min(5,-log2f(factor))
    let ambient=bounded((tint.x-tint.z)*0.5)
    let boost=ev*(0.04+0.02*ambient)
    return positive(rgb + (rgb-RGB(repeating:y*factor))*boost)
}

struct Grade {
    var exposure:Float=0, contrast:Float=0, highlights:Float=0, shadows:Float=0
    var temp:Float=0, tint:Float=0, saturation:Float=0, vibrance:Float=0
    var face:Float=0, fill:Float=0, cool:Float=0, subject:Float=0
    init(_ settings:[String:Double]=[:]) {
        func value(_ k:String,_ limit:Float=100)->Float {
            guard let x=settings[k], x.isFinite else {return 0}
            return max(-limit,min(limit,Float(x)))
        }
        exposure=value("exposure",3); contrast=value("contrast")/100
        highlights=value("highlights")/100; shadows=value("shadows")/100
        temp=value("temp")/100; tint=value("tint")/100
        saturation=value("saturation")/100; vibrance=value("vibrance")/100
        face=value("face",2); fill=value("fill",7)
        cool=max(0,value("cool")/100); subject=value("subject",1)
    }
    func apply(_ rgb:RGB,skin:Float,shadow:Float,person:Float)->RGB {
        var c=rgb*exp2f(exposure+skin*face+person*subject)
        c *= RGB(exp2f(0.46*temp+0.12*tint),exp2f(-0.32*tint),exp2f(-0.55*temp+0.12*tint))
        if cool*shadow>0 {
            let y=yOf(c), t=cool*shadow
            c += RGB(-0.05,0.08,0.46)*t*y
            c *= y/max(1e-7,yOf(c))
        }
        let y=max(1e-6,yOf(c))
        let light=bounded((y-0.14)/0.73), dark=bounded(1-y/0.34)
        let stops=contrast*0.46*log2f(y/0.18)+1.6*(light*highlights+dark*shadows)
        let m=max(c.x,c.y,c.z)
        let chroma=(m-min(c.x,c.y,c.z))/max(1e-6,m)
        let sat=(1+saturation)*(1+vibrance*(1-chroma))
        return positive((RGB(repeating:y)+(c-RGB(repeating:y))*sat)*exp2f(stops))
    }
}

extension FaceLight {
    // Solve on a stratified sample of the same two original zones. Evaluate
    // the display curve, adjustments and clipping, then verify the JPEG separately.
    func solve(_ p:DecodedPhoto,_ exposure:Float,target:Double,grade:Grade?=nil,
               subject:[UInt8]=[],pattern:[Float]=[])->Float {
        struct Patch {
            let k:Int, rgb:RGB, skin:Float, shadow:Float, shadeMask:Float, person:Float, zone:UInt8
        }
        var samples=[Patch]()
        let step=max(1,(litCount+shadeCount)/9000)
        for k in stride(from:0,to:labels.count,by:step) where labels[k] != 0 {
            let i=((k/w+y)*p.width+k%w+x), b=i*4
            let rgb=RGB(p.pixels[b],p.pixels[b+1],p.pixels[b+2])*exposure
            let skin=Float(coverage[k])/255
            samples.append(Patch(k:k,rgb:positive(rgb),skin:skin,shadow:shadow[(k/w+margin)*(w+2*margin)+k%w+margin],
                                 shadeMask:skin*Float(weight[k])/255,person:subject.isEmpty ? 0:Float(subject[i])/255,zone:labels[k]))
        }
        func ratio(_ ev:Float)->Double {
            var lit=0.0,shade=0.0,lc=0,sc=0
            for a in samples {
                let shadow=ev>0 && !pattern.isEmpty ? pattern[a.k]:a.shadow
                var c=relit(a.rgb,fillGain(shadow,ev),p.isRaw,fillTint)
                if let g=grade { c=g.apply(c,skin:a.skin,shadow:a.shadeMask,person:a.person) }
                let y=Double(yOf(RGB(bounded(c.x),bounded(c.y),bounded(c.z))))
                if a.zone==1 {lit+=y;lc+=1} else {shade+=y;sc+=1}
            }
            return lit*Double(sc)/max(1e-10,shade*Double(lc))
        }
        var a:Float = -7, b:Float = 7
        for _ in 0..<14 {
            let mid=(a+b)/2
            if ratio(mid)>target { a=mid } else { b=mid }
        }
        return (a+b)/2
    }
}

extension FaceLight {
    // Fit the spread of the additional light, not the values of individual
    // pixels. Solve for equal cheek samples at 1:1 while keeping the original
    // region means as an independent constraint. Limit the beam width so
    // unreliable patches cannot create a pinpoint highlight.
    func fillPattern(_ p:DecodedPhoto,_ s:MeterSelection)->[Float] {
        let a=s.a, b=s.b
        var broad=[Float](repeating:0,count:weight.count), beam=broad
        let cx=Float(b.x-Double(x)), cy=Float(b.y-Double(y))
        let width=Float(s.face?.width ?? CGFloat(w))
        let delta=SIMD2(Float(b.x-a.x),Float(b.y-a.y))
        let shift=delta*(0.082/max(1,hypotf(delta.x,delta.y)))
        var zones=[SIMD2<Double>](repeating:.zero,count:3)
        var patches=[SIMD2<Double>](repeating:.zero,count:2)
        var count=[0,0]
        for k in weight.indices where coverage[k]>0 && weight[k]>0 {
            let u=Float(k%w)+0.5, v=Float(k/w)+0.5
            let dx=(u-cx)/width, dy=(v-cy)/width
            let t=Float(coverage[k])/255*Float(weight[k])/255
            let rim=0.24+0.76*expf(-5*(dx*dx+dy*dy))
            broad[k]=t*rim
            beam[k]=t*expf(-19*((dx+shift.x)*(dx+shift.x)+0.75*(dy+shift.y)*(dy+shift.y)))
            let i=((y+k/w)*p.width+x+k%w)*4
            let yy=Double(max(0,yOf(RGB(p.pixels[i],p.pixels[i+1],p.pixels[i+2]))))
            zones[Int(labels[k])] += SIMD2(Double(broad[k]),Double(beam[k]))*yy
        }
        for (j,pt) in [a,b].enumerated() {
            let px=pt.x-Double(x), py=pt.y-Double(y),r=s.radius
            for row in max(0,Int(py-r))..<max(0,min(h,Int(py+r)+1)) {
                for col in max(0,Int(px-r))..<max(0,min(w,Int(px+r)+1)) {
                    guard hypot(Double(col)+0.5-px,Double(row)+0.5-py)<=r else {continue}
                    let k=row*w+col
                    patches[j] += SIMD2(Double(broad[k]),Double(beam[k]))
                    count[j]+=1
                }
            }
        }
        let ya=sampleLuma(p,at:a,radius:s.radius),yb=sampleLuma(p,at:b,radius:s.radius)
        let cheek=patches[1]*(yb/Double(max(1,count[1])))-patches[0]*(ya/Double(max(1,count[0])))
        let zone=zones[2]/Double(shadeCount)-zones[1]/Double(litCount)
        let diff=cheek*(lit-shade)-zone*(ya-yb)
        let mix=Float(abs(diff.x-diff.y)>1e-12 ? min(0.98,max(0,diff.x/(diff.x-diff.y))) : 0)
        for i in broad.indices {broad[i]+=mix*(beam[i]-broad[i])}
        return broad
    }
}

// The portrait preset needs a subject matte as well as the face. Generate
// this on demand and keep it with the decoded frame, never in the source file.
func personMask(_ jpeg:Data,width:Int,height:Int)->[UInt8] {
    let request=VNGeneratePersonSegmentationRequest()
    request.qualityLevel = .balanced
    request.outputPixelFormat=kCVPixelFormatType_OneComponent8
    guard (try? VNImageRequestHandler(data:jpeg,options:[:]).perform([request])) != nil,
          let buffer=request.results?.first?.pixelBuffer else {return []}
    let image=CIImage(cvPixelBuffer:buffer)
    let bounds=CGRect(x:0,y:0,width:width,height:height)
    let mask=image.transformed(by:CGAffineTransform(scaleX:bounds.width/image.extent.width,
                                                    y:bounds.height/image.extent.height))
                  .clampedToExtent().applyingGaussianBlur(sigma:Double(max(width,height))*0.003)
                  .cropped(to:bounds).oriented(.downMirrored)
    var out=[UInt8](repeating:0,count:width*height)
    CIContext().render(mask,toBitmap:&out,rowBytes:width,bounds:bounds,format:.L8,colorSpace:nil)
    return out.max() ?? 0 > 64 ? out:[]
}

extension Reading {
    func measureJPEG(_ jpeg:Data)->Double {
        if let zones=area.regions {return zones.measureJPEG(jpeg)}
        guard let src=CGImageSourceCreateWithData(jpeg as CFData,nil),
              let img=CGImageSourceCreateImageAtIndex(src,0,nil) else {return 0}
        func spot(_ p:MeterPoint)->Double {
            let r=area.radius
            let box=CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r).integral
                .intersection(CGRect(x:0,y:0,width:img.width,height:img.height))
            guard !box.isEmpty,let crop=img.cropping(to:box) else {return 0}
            let w=crop.width,h=crop.height
            var bytes=[UInt8](repeating:0,count:w*h*4)
            bytes.withUnsafeMutableBytes { ptr in
                let ctx=CGContext(data:ptr.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,
                                  space:displaySpace,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
                ctx?.draw(crop,in:CGRect(x:0,y:0,width:w,height:h))
            }
            let patch=DecodedPhoto(pixels:bytes.map {Float(FaceLight.lin[Int($0)])},width:w,height:h,
                                   originalWidth:w,originalHeight:h,isRaw:false,camera:"",exif:"")
            return sampleLuma(patch,at:MeterPoint(x:p.x-box.minX,y:p.y-box.minY),radius:r)
        }
        let a=spot(area.a),b=spot(area.b)
        return b>1e-7 ? a/b:0
    }
}
