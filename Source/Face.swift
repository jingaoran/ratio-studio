import Foundation
import CoreGraphics
import ImageIO
import Vision

// Coordinates and labels are fixed on the original frame. All six variants
// are judged on precisely the same patches, without reclassifying their skin.
final class FaceLight {
    let x, y, w, h: Int
    let lit, shade: Double
    let fillTint: SIMD3<Float>
    let litCount, shadeCount: Int
    let mask: Data
    let labels:[UInt8]
    let weight, coverage: [UInt8]
    let shadow:[Float], margin:Int
    let litRGB, shadeRGB: SIMD3<Float>

    private static func smooth(_ v: Float) -> Float {
        let u = min(1,max(0,v))
        return u*u*(3-2*u)
    }

    // Two perpendicular sliding windows. No extrapolation from outside the ROI.
    private static func blur(_ p: [Float],_ w:Int,_ h:Int,_ r:Int) -> [Float] {
        func pass(_ a:[Float],_ width:Int,_ height:Int)->[Float] {
            var out = [Float](repeating:0,count:a.count)
            for j in 0..<height {
                let base = j*width
                var sum: Double = 0
                for i in 0..<min(r,width) { sum += Double(a[base+i]) }
                for i in 0..<width {
                    if i+r<width { sum += Double(a[base+i+r]) }
                    if i>r { sum -= Double(a[base+i-r-1]) }
                    out[i*height+j] = Float(sum/Double(2*r+1))
                }
            }
            return out
        }
        return pass(pass(p,w,h),h,w)
    }

    init?(_ photo:DecodedPhoto,_ face:VNFaceObservation,_ rect:CGRect) {
        guard let l=face.landmarks, rect.width>=50,
              let outline=l.faceContour?.normalizedPoints,outline.count>=15 else {return nil}
        func position(_ p:CGPoint)->CGPoint {
            CGPoint(x:rect.minX+rect.width*p.x,y:rect.maxY-rect.height*p.y)
        }
        var border=outline.map(position)
        let left=border.last!, right=border.first!
        let ux=right.x-left.x, uy=right.y-left.y
        let size=hypot(ux,uy)
        guard size>38 else {return nil}
        // Complete the open jaw contour with an arc above the brow line.
        for j in 1..<33 {
            let angle=Double(j)*Double.pi/33
            let u=0.5-0.5*cos(angle), v=0.475*sin(angle)
            border.append(CGPoint(x:left.x+u*ux+v*uy,y:left.y+u*uy-v*ux))
        }
        let pad=0.095*size
        let x0=max(0,Int((border.map(\.x).min()!-pad).rounded(.down)))
        let y0=max(0,Int((border.map(\.y).min()!-pad).rounded(.down)))
        let w=min(photo.width,Int(ceil(border.map(\.x).max()!+pad)))-x0
        let h=min(photo.height,Int(ceil(border.map(\.y).max()!+pad)))-y0
        guard w>24,h>24 else {return nil}
        self.x=x0;self.y=y0;self.w=w;self.h=h
        let count=w*h
        guard let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                              space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{return nil}
        c.translateBy(x:0,y:Double(h))
        c.scaleBy(x:1,y:-1)
        c.translateBy(x:-Double(x0),y:-Double(y0))
        c.setAllowsAntialiasing(false)
        func shape(_ points:[CGPoint],_ color:CGFloat,_ stroke:CGFloat=0) {
            guard let first=points.first else{return}
            c.setFillColor(gray:color,alpha:1)
            c.setStrokeColor(gray:color,alpha:1)
            c.beginPath();c.move(to:first)
            for p in points.dropFirst() { c.addLine(to:p) }
            c.closePath()
            c.setLineJoin(.round); c.setLineWidth(stroke)
            c.drawPath(using:stroke>0 ? .fillStroke:.fill)
        }
        shape(border,1)
        let bytes=c.data!.assumingMemoryBound(to:UInt8.self)
        var silhouette=(0..<count).map {Float(bytes[$0])/255}
        let edgeRadius=max(2,Int(size*0.04))
        silhouette=Self.blur(silhouette,w,h,edgeRadius)
        silhouette=Self.blur(silhouette,w,h,edgeRadius)
        // This separate protection mask is for rendering only. Leave the
        // original, wider landmark exclusions below intact for metering.
        for region in [l.leftEye,l.rightEye,l.leftEyebrow,l.rightEyebrow,l.outerLips] {
            if let points=region?.normalizedPoints { shape(points.map(position),0,size*0.013) }
        }
        let features=withExtendedLifetime(c) { (0..<count).map {Float(bytes[$0])/255} }
        // Eyebrows, eyes, nostrils and lips are not skin light meters. Inpaint
        // their illumination from nearby skin later instead of lifting pupils.
        for (region,margin) in [(l.leftEye,0.086),(l.rightEye,0.086),(l.leftEyebrow,0.084),
                                (l.rightEyebrow,0.084),(l.outerLips,0.063),(l.nose,0.023)] {
            if let points=region?.normalizedPoints {shape(points.map(position),0,size*margin)}
        }
        let anatomy=withExtendedLifetime(c) { (0..<count).map {Float(bytes[$0])/255} }
        var valid=[Float](repeating:0,count:count)
        var values=valid
        var distribution=[Float]()
        for j in 0..<h {
            for i in 0..<w {
                let k=j*w+i,p=((y0+j)*photo.width+x0+i)*4
                let yy=max(0,0.2126*photo.pixels[p]+0.7152*photo.pixels[p+1]+0.0722*photo.pixels[p+2])
                guard yy.isFinite else {continue}
                values[k]=yy
                if anatomy[k]>0.5 && yy>1e-7 && silhouette[k]>0.94 {
                    distribution.append(yy)
                    valid[k]=1
                }
            }
        }
        guard distribution.count>100 else{return nil}
        distribution.sort()
        let peak=distribution[distribution.count*95/100]
        let median=distribution[distribution.count/2]
        let black=max(1e-7,min(peak/70,median/15))
        let white=min(peak*1.22,distribution[distribution.count*99/100])
        var weighted=[Float](repeating:0,count:count)
        for k in 0..<count where valid[k]>0 {
            let yy=values[k]
            if yy<black || yy>white {valid[k]=0;continue}
            weighted[k]=log2f(yy)
        }
        // Fill/shading follows facial highlights and occlusion edges. Measure
        // the light envelope on a finer scale than the segmentation.
        let rs=max(1,Int(size*0.012))
        let fine=Self.blur(Self.blur(values,w,h,rs),w,h,rs)
        // Hair strands and veils tend to have much higher local variation than
        // adjacent skin. Use a relative texture measure and a color reference
        // estimated from this face, with no absolute skin brightness test.
        var texture=valid, warmth=valid, skin=[Float]()
        for k in 0..<count {
            let i=((y0+k/w)*photo.width+x0+k%w)*4
            let diff=abs(log2f(max(1e-7,values[k])/max(1e-7,fine[k])))
            texture[k]=min(1.2,diff)
            warmth[k]=(photo.pixels[i]-photo.pixels[i+2])/max(1e-6,values[k])
            if valid[k]>0 && values[k]>=median && diff<0.15 { skin.append(warmth[k]) }
        }
        skin.sort()
        let warm=skin.isEmpty ? Float(0) : skin[skin.count/2]
        let denoise=Self.blur(texture,w,h,rs*2)
        let color=Self.blur(warmth,w,h,rs)
        var trust=valid
        for k in 0..<count {
            let rough=Self.smooth((denoise[k]-0.14)/0.26)
            let cool=warm>0.2 ? Self.smooth((warm*0.76-color[k])/max(0.17,warm*0.55)) : 0
            trust[k]=(1-rough)*(1-cool)
            if trust[k]<0.58 {valid[k]=0;weighted[k]=0}
        }
        trust=Self.blur(trust,w,h,rs)
        // Smooth log luminance over *valid skin only*. Hair or the studio
        // background cannot pull the local light estimate down at the jawline.
        func field(_ r:Int)->([Float],[Float]) {
            let support=Self.blur(Self.blur(valid,w,h,r),w,h,r)
            var v=Self.blur(Self.blur(weighted,w,h,r),w,h,r)
            for i in 0..<count { v[i] /= max(0.0001,support[i]) }
            return (v,support)
        }
        let (local,n)=field(max(1,Int(size*0.025)))
        let (wide,nw)=field(max(2,Int(size*0.089)))
        var illumination=[Float](repeating:0,count:count)
        var usable=[Int]()
        for k in 0..<count {
            let weight=Self.smooth((n[k]-0.015)/0.33)
            illumination[k]=weight*local[k]+(1-weight)*wide[k]
            if valid[k]>0 && n[k]>0.5 && abs(weighted[k]-local[k])<0.76 {
                usable.append(k)
            }
        }
        guard usable.count>100 else{return nil}
        let levels=usable.map { illumination[$0] }.sorted()
        var dim=levels[levels.count/5],bright=levels[levels.count*4/5]
        // Estimate the two broad illumination modes in stops. Do not set a
        // left/right split: a nose shadow can be on the lit side of the face.
        for _ in 0..<14 {
            let mid=(dim+bright)/2
            var low=0.0,high=0.0,lc=0,hc=0
            for y in levels {
                if y<mid {low+=Double(y);lc+=1} else {high+=Double(y);hc+=1}
            }
            if lc==0 || hc==0 {break}
            dim=Float(low/Double(lc));bright=Float(high/Double(hc))
        }
        let middle=(dim+bright)*0.5
        let band=(bright-dim)*0.14
        let cutLow=max(levels[levels.count*12/100],min(middle-band,levels[levels.count*40/100]))
        let cutHigh=min(levels[levels.count*81/100],max(middle+band,levels[levels.count*60/100]))
        let lowLimit=levels[levels.count/100],highLimit=levels[levels.count*97/100]
        var labels=[UInt8](repeating:0,count:count)
        for k in usable {
            let v=illumination[k]
            if v>=cutHigh && v<=highLimit {labels[k]=1}
            else if v<=cutLow && v>=lowLimit {labels[k]=2}
        }
        // Drop isolated islands smaller than a useful skin patch.
        let minArea=max(12,Int(size*size*0.0028))
        var visited=[Bool](repeating:false,count:count)
        for k in usable where labels[k] != 0 && !visited[k] {
            var queue=[k],j=0
            visited[k]=true
            while j<queue.count {
                let node=queue[j];j+=1
                for next in [node-w,node+w,node-1,node+1] where next>=0 && next<count {
                    if !visited[next] && labels[next]==labels[k] && abs(next%w-node%w)<=1 {
                        visited[next]=true;queue.append(next)
                    }
                }
            }
            if queue.count<minArea { for a in queue {labels[a]=0} }
        }
        var sum=[Double](repeating:0,count:3), num=[Int](repeating:0,count:3)
        for k in usable {
            let z=Int(labels[k])
            sum[z]+=Double(values[k]);num[z]+=1
        }
        guard num[1]>max(24,usable.count/20),num[2]>max(24,usable.count/20) else{return nil}
        let high=sum[1]/Double(num[1]), low=sum[2]/Double(num[2])
        guard high>=low, low>1e-7 else{return nil}
        var colors=[SIMD3<Double>](repeating:.zero,count:3)
        var center=[SIMD2<Float>](repeating:.zero,count:3)
        for k in usable where labels[k] != 0 {
            let z=Int(labels[k]), i=((k/w+y0)*photo.width+k%w+x0)*4
            colors[z] += SIMD3(Double(photo.pixels[i]),Double(photo.pixels[i+1]),Double(photo.pixels[i+2]))
            center[z] += SIMD2(Float(k%w),Float(k/w))
        }
        litRGB=SIMD3<Float>(colors[1]/Double(num[1]))
        shadeRGB=SIMD3<Float>(colors[2]/Double(num[2]))
        fillTint=shadeRGB/Float(low)
        lit=high;shade=low
        litCount=num[1];shadeCount=num[2]

        // Approximate a Gaussian with three separable box convolutions.
        // Normalize by skin support to keep hair, eyes and lips from seeding
        // the light field. The hard labels never become an opacity mask.
        func gaussian(_ a:[Float],_ radius:Double)->[Float] {
            let r=max(1,Int(size*radius/2))
            return Self.blur(Self.blur(Self.blur(a,w,h,r),w,h,r),w,h,r)
        }
        let support=gaussian(valid,0.084), light=gaussian(weighted,0.084)
        let protected=gaussian(features,0.049), confidence=gaussian(trust,0.044)
        let start=center[1]/Float(num[1]), end=center[2]/Float(num[2])
        let axis=end-start
        let length=max(Float(size)*0.24,hypotf(axis.x,axis.y))
        let span=max(0.08,log2f(Float(high/low))), ref=log2f(Float(high))
        var weights=[UInt8](repeating:0,count:count), feather=weights
        for k in 0..<count {
            let xy=SIMD2(Float(k%w),Float(k/w))-end
            let dist=(xy.x*axis.x+xy.y*axis.y)/(length*length)
            let direction=0.72+0.28*Self.smooth(1+dist*0.83)
            let v=light[k]/max(1e-6,support[k])
            let delta=(ref-v)/span
            let shade=Self.smooth((delta-0.21)/0.69)
            let edge=Self.smooth((silhouette[k]-0.08)/0.8)*Self.smooth(nw[k]/0.12)
            let skin=Self.smooth((protected[k]-0.10)/0.8)*Self.smooth((confidence[k]-0.05)/0.68)
            weights[k]=UInt8(255*shade*direction+0.5)
            feather[k]=UInt8(255*edge*skin+0.5)
        }
        // A second, wider field fades beyond the jaw instead of tracing
        // its contour. Normalize through holes before feathering protected
        // landmarks, so an eye cannot cut a bright notch through a shadow.
        let m=Int(ceil(size*0.42)), stride=w+2*m, rows=h+2*m
        margin=m
        var field=[Float](repeating:0,count:stride*rows), norm=field
        for k in 0..<count {
            let j=(k/w+m)*stride+k%w+m
            let delta=(ref-light[k]/max(1e-6,support[k]))/span
            let xy=SIMD2(Float(k%w),Float(k/w))-end
            let dist=(xy.x*axis.x+xy.y*axis.y)/(length*length)
            let direction=0.78+0.22*Self.smooth(1+dist*0.83)
            norm[j]=silhouette[k]*Self.smooth(support[k]/0.14)
            field[j]=norm[j]*Self.smooth((delta+0.075)/1.14)*direction
        }
        func spread(_ v:[Float],_ radius:Double)->[Float] {
            let r=max(1,Int(size*radius))
            return Self.blur(Self.blur(Self.blur(v,stride,rows,r),stride,rows,r),stride,rows,r)
        }
        let nearby=spread(norm,0.064), numerator=spread(field,0.064)
        for k in field.indices {
            field[k]=numerator[k]/max(0.035,nearby[k])
        }
        field=spread(field,0.058)
        // Use the narrow landmark contours as exclusions. The wide
        // silhouette already has a soft boundary, so do not cut it again.
        var exclusion=[Float](repeating:0,count:count)
        for k in 0..<count {
            exclusion[k]=max(0,1-features[k])*Self.smooth((silhouette[k]-0.52)/0.36)
        }
        let holes=gaussian(exclusion,0.062)
        // Extend the same relative chroma check across the feather so
        // hair *outside* the contour does not receive a dark outline.
        var skinConfidence=[Float](repeating:0,count:field.count)
        for k in field.indices where field[k]>0 {
            let px=x0+k%stride-m,py=y0+k/stride-m
            guard px>=0 && py>=0 && px<photo.width && py<photo.height else {continue}
            let i=(py*photo.width+px)*4
            let red=photo.pixels[i], green=photo.pixels[i+1], blue=photo.pixels[i+2]
            let yy=max(1e-7,0.2126*red+0.7152*green+0.0722*blue)
            let chroma=(red-blue)/yy
            let score=warm>0.18 ? Self.smooth((chroma/warm-0.38)/0.53):1
            skinConfidence[k]=score*Self.smooth(yy/black)
        }
        let softSkin=spread(skinConfidence,0.033)
        for k in field.indices {
            let u=k%stride-m,v=k/stride-m
            var strength=softSkin[k]
            if u>=0 && u<w && v>=0 && v<h {
                let j=v*w+u
                let trustSkin=Self.smooth((confidence[j]-0.1)/0.75)
                let inside=Self.smooth(silhouette[j]/0.85)
                strength += inside*(trustSkin-strength)
                strength *= 1-Self.smooth(holes[j]/0.6)
            }
            field[k] *= strength
        }
        shadow=spread(field,0.016)
        weight=weights; coverage=feather; self.labels=labels
        // The exact same label raster drives the overlay, CSV and calibration.
        var rgba=Data(count:count*4)
        rgba.withUnsafeMutableBytes { ptr in
            let b=ptr.bindMemory(to:UInt8.self)
            for k in 0..<count where labels[k]>0 {
                let warm=labels[k]==1
                b[k*4]=warm ? 255:45; b[k*4+1]=warm ? 169:184
                b[k*4+2]=warm ? 43:255; b[k*4+3]=255
            }
        }
        guard let provider=CGDataProvider(data:rgba as CFData),
              let image=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:displaySpace,
                     bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),provider:provider,
                     decode:nil,shouldInterpolate:false,intent:.defaultIntent) else{return nil}
        let data=NSMutableData()
        guard let dest=CGImageDestinationCreateWithData(data,"public.png" as CFString,1,nil) else{return nil}
        CGImageDestinationAddImage(dest,image,nil)
        guard CGImageDestinationFinalize(dest) else{return nil}
        mask=data as Data
    }

    // Re-read the encoded JPEG in sRGB and evaluate the fixed original masks.
    // This includes any clipping, quantization and color conversion on output.
    func measureJPEG(_ data:Data)->Double {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),
              let image=CGImageSourceCreateImageAtIndex(source,0,nil),
              let crop=image.cropping(to:CGRect(x:x,y:y,width:w,height:h)),
              let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,space:displaySpace,
                   bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
              else {return 0}
        c.draw(crop,in:CGRect(x:0,y:0,width:w,height:h))
        return withExtendedLifetime(c) {
            let buf=c.data!.assumingMemoryBound(to:UInt8.self)
            var means=[Double](repeating:0,count:3)
            for k in labels.indices where labels[k] != 0 {
                let i=k*4
                let red=Self.lin[Int(buf[i])],green=Self.lin[Int(buf[i+1])],blue=Self.lin[Int(buf[i+2])]
                means[Int(labels[k])]+=0.2126*red+0.7152*green+0.0722*blue
            }
            return means[2]>0 ? (means[1]/Double(litCount))/(means[2]/Double(shadeCount)) : 0
        }
    }
    static let lin:[Double]=(0...255).map { i in
        let v = Double(i)/255
        return v <= 0.04045 ? v/12.92 : pow((v+0.055)/1.055,2.4)
    }

}
