import Foundation

/// Synthetic, scene-linear, two-tone charts in both orientations. These tests
/// do not depend on a camera file, a window, or any installed RAW decoder.
@main struct MeasurementTest {
    static func main() throws {
        let w=240,h=160
        func chart(_ left:Float,_ right:Float) -> DecodedPhoto {
            var pixels=[Float](repeating:1,count:w*h*4)
            for i in 0..<w*h {
                let y = (i%w<w/2 ? left:right)
                for channel in 0..<3 { pixels[4*i+channel]=y }
            }
            return DecodedPhoto(pixels:pixels,width:w,height:h,originalWidth:w,originalHeight:h,
                                isRaw:true,camera:"",exif:"")
        }
        let left=MeterPoint(x:55,y:80),right=MeterPoint(x:185,y:80)
        let area=MeterSelection(a:left,b:right,radius:9,face:nil)
        for value in targetRatios {
            let a:Float=0.41, b=a/Float(value)
            for p in [chart(a,b),chart(b,a)] {
                let r=Reading(p,area,manual:true)
                precondition(abs(r.ratio!-Double(value))<1e-5)
                let auto=Reading(p,autoMeter(p),manual:false)
                precondition(abs(auto.ratio!-Double(value))<1e-5)
                let field=Relighting(p,r)
                precondition(field.weight[Int(r.area.a.x)+w*80]==0)
                precondition(field.weight[Int(r.area.b.x)+w*80]==1)
                for target in targetRatios {
                    let jpeg=try renderPhoto(p,exposure:1,field:field,stops:Float(log2(r.ratio!/Double(target))))
                    precondition(jpeg.count>100)
                    precondition(abs(r.measureJPEG(jpeg)/Double(target)-1)<0.15)
                }
            }
        }
        let skin=RGB(0.42,0.24,0.17), tint=skin/yOf(skin)
        let dim=relit(skin,0.25,true,tint)
        precondition(abs(yOf(dim)/yOf(skin)-0.25)<1e-5)
        precondition(dim.x/dim.z>skin.x/skin.z)
        let fill=fillGain(0.65,2)
        let A=relit(skin,fill,true,tint),B=relit(skin*0.9,fill,true,tint)
        precondition(abs(yOf(B)/yOf(A)-0.9)<1e-4)
        let blue=Grade(["cool":80])
        let cooled=blue.apply(skin,skin:1,shadow:1,person:0)
        let lit=blue.apply(skin,skin:1,shadow:0,person:0)
        precondition(cooled.z>skin.z && abs(lit.z-skin.z)<0.00001)
        let mono=Grade(["saturation":-100]).apply(skin,skin:0,shadow:0,person:0)
        precondition(mono.x==mono.y && mono.y==mono.z)
        let black=chart(0.5,0)
        precondition(Reading(black,area,manual:true).ratio==nil)
        let flat=chart(0,0)
        precondition(Reading(flat,autoMeter(flat),manual:false).ratio==nil)
        print("PASS · 12 linear charts, 72 renders, 2 invalid shadows")
    }
}
