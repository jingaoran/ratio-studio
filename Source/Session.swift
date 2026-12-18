import Foundation

// Only the most recently used linear frames are retained. Inactive rows need
// compressed previews only. Reopening an evicted frame reuses its source URL.
private final class Frame {
    let photo: DecodedPhoto
    let initial: MeterSelection
    let exposure: Float
    let original: Data
    lazy var lighting:Relighting? = initial.regions == nil ? nil : Relighting(photo,Reading(photo,initial,manual:false))
    lazy var subjectMask = personMask(original,width:photo.width,height:photo.height)
    let cheekRatio:Double
    init(_ url: URL) throws {
        let p = try decodePhoto(url, maxEdge: previewEdge)
        guard min(p.width,p.height) >= 16 else { throw StudioError("图像尺寸过小，请选择较大的照片。") }
        photo = p
        initial = autoMeter(p)
        let spots=Reading(p,initial,manual:true)
        cheekRatio=initial.face == nil ? 0:(spots.ratio ?? 0)
        exposure = previewExposure(p)
        original = try renderPhoto(p, exposure: exposure)
    }
}

struct RowResult {
    let photo: ExportPhoto
    let originalWidth: Int
    let originalHeight: Int
    let initial: MeterSelection
    let cheekRatio:Double
    var displayInfo: [String:Any] {
        let p = photo, reading = p.reading, s = reading.area
        let crop = reading.framing(p.width,p.height)
        func point(_ a: MeterPoint) -> [Double] { [a.x, a.y] }
        let m=s.regions
        let zone=[m?.x ?? 0,m?.y ?? 0,m?.w ?? 0,m?.h ?? 0]
        func rgb(_ c:RGB?)->[Float] {
            guard let c=c else {return []}
            return [c.x,c.y,c.z]
        }
        return [
            "cheekRatio":cheekRatio, "litRGB":rgb(initial.regions?.litRGB), "shadeRGB":rgb(initial.regions?.shadeRGB),
            "zoneRatio":(initial.regions?.lit ?? 0)/(initial.regions?.shade ?? 1),
            "zones":m != nil,"zoneBox":zone,"litCount":m?.litCount ?? 0,"shadeCount":m?.shadeCount ?? 0,
            "actual":p.actual,"autoFace":initial.regions != nil,
            "name":p.name,"camera":p.camera,"exif":p.exif,"raw":p.isRaw,
            "w":p.width,"h":p.height,"ow":originalWidth,"oh":originalHeight,
            "a":point(s.a),"b":point(s.b),"radius":s.radius, "high":reading.high,"low":reading.low,
            "ratio":reading.ratio ?? 0, "manual":reading.manual, "face":s.face != nil,
            "focus":[crop.minX,crop.minY,crop.width], "warning":reading.warning,
            "ready":p.jpegs.count == 7
        ]
    }
}

final class StudioRow {
    let id = UUID().uuidString.lowercased()
    let url: URL
    let example: Bool
    var revision = 0
    var operation: Operation?
    var output: RowResult?
    var editJob:Operation?
    var editID=0
    var edited:Data?
    var editFinal=false
    init(_ url: URL, example: Bool) { self.url = url; self.example = example }
    var summary: [String:Any] { ["id":id, "name":url.lastPathComponent, "example":example] }
}

final class StudioSession {
    private let jobs = OperationQueue()
    private let frames = NSCache<NSString,Frame>()
    private(set) var rows = [StudioRow]()
    var onMessage: ((String,[String:Any]) -> Void)?

    init() {
        jobs.qualityOfService = .userInitiated
        jobs.maxConcurrentOperationCount = 1
        frames.totalCostLimit = 192*1024*1024
        frames.countLimit = 4
    }
    func row(_ id: String) -> StudioRow? { rows.first { $0.id == id } }

    func add(_ urls: [URL], example: Bool = false) {
        guard !urls.isEmpty else { return }
        if !example {
            for r in rows where r.example { remove(r.id) }
        }
        let items = urls.map { StudioRow($0, example: example) }
        rows += items
        onMessage?("add", ["rows": items.map(\.summary)])
        for entry in items { process(entry) }
    }

    func remove(_ id: String) {
        guard let r = row(id) else { return }
        r.operation?.cancel()
        r.editJob?.cancel()
        r.edited=nil
        r.editFinal=false
        frames.removeObject(forKey: id as NSString)
        rows.removeAll { $0 === r }
        onMessage?("remove", ["id":id])
    }

    func edit(_ id: String, _ message: [String:Any]) {
        guard let r = row(id), let old = r.output,
              let a = message["a"] as? [Double], a.count == 2,
              let b = message["b"] as? [Double], b.count == 2,
              let radius = message["radius"] as? Double,
              (a+b+[radius]).allSatisfy({ $0.isFinite }) else { return }
        let user = MeterSelection(a: MeterPoint(x:a[0],y:a[1]), b: MeterPoint(x:b[0],y:b[1]),
                                  radius: radius,face: old.initial.face)
        process(r, selection: user)
    }

    func grade(_ id:String,_ message:[String:Any]) {
        guard let r=row(id), r.operation==nil, let output=r.output,
              let seq=message["seq"] as? Int,let settings=message["settings"] as? [String:Double],
              let rev=message["rev"] as? Int,rev==r.revision else {return}
        let target=message["target"] as? Int ?? 0
        let quick=message["quick"] as? Bool ?? false
        let url=r.url,frames=self.frames
        r.editJob?.cancel()
        r.editID=seq
        r.editFinal=false
        let op=BlockOperation()
        op.queuePriority = .veryHigh
        r.editJob=op
        op.addExecutionBlock { [weak self,weak r,weak op] in
            guard let op=op,!op.isCancelled else {return}
            autoreleasepool {
                do {
                    let frame:Frame
                    if let cached=frames.object(forKey:id as NSString) {frame=cached}
                    else {
                        frame=try Frame(url)
                        guard frame.photo.width==output.photo.width,frame.photo.height==output.photo.height
                            else {throw StudioError("照片已改变，请重新导入。")}
                        frames.setObject(frame,forKey:id as NSString,cost:frame.photo.pixels.count*4)
                    }
                    let p=frame.photo, field=frame.lighting, zones=field?.regions
                    var grade=Grade(settings)
                    let person=grade.subject==0 ? []:frame.subjectMask
                    if op.isCancelled {return}
                    if [2,4,8].contains(target), let f=zones {
                        grade.fill=f.solve(p,frame.exposure,target:Double(target),grade:grade,
                                           subject:person,pattern:field?.fillPattern ?? [])
                    }
                    let step=quick ? max(1,max(p.width,p.height)/760):1
                    let data=try renderPhoto(p,exposure:frame.exposure,field:field,grade:grade,subject:person,step:step)
                    if op.isCancelled {return}
                    let measured=quick ? 0:(zones?.measureJPEG(data) ?? 0)
                    let fill=grade.fill, missed=grade.subject != 0 && person.isEmpty
                    DispatchQueue.main.async { [weak self,weak r] in
                        guard let r=r,!op.isCancelled,r.revision==rev,r.editID==seq else {return}
                        r.edited=data
                        r.editFinal = !quick
                        r.editJob=nil
                        self?.onMessage?("graded",["id":id,"seq":seq,"rev":rev,"quick":quick,"actual":measured,
                                                   "fill":fill,"missed":missed])
                    }
                } catch {
                    let errorText=error.localizedDescription
                    DispatchQueue.main.async { [weak self,weak r] in
                        guard let r=r,!op.isCancelled,r.revision==rev,r.editID==seq else {return}
                        r.editJob=nil
                        self?.onMessage?("gradeError",["id":id,"seq":seq,"rev":rev,"text":errorText])
                    }
                }
            }
        }
        jobs.addOperation(op)
    }

    func process(_ r: StudioRow, selection: MeterSelection? = nil) {
        r.operation?.cancel()
        r.editJob?.cancel()
        r.edited=nil
        r.editFinal=false
        r.revision += 1
        let id = r.id, url = r.url, version = r.revision, frames = self.frames
        let old = r.output
        let op = BlockOperation()
        if old != nil { op.queuePriority = .veryHigh }
        r.operation = op
        func deliver(_ work: @escaping (StudioSession,StudioRow) -> Void) {
            DispatchQueue.main.async { [weak self, weak r] in
                guard let self = self, let r = r, r.revision == version, self.row(id) != nil else { return }
                work(self, r)
            }
        }
        op.addExecutionBlock { [weak op] in
            guard let op = op, !op.isCancelled else { return }
            autoreleasepool {
                do {
                    deliver { session, _ in session.onMessage?("working", ["id":id, "stage":"正在读取照片"]) }
                    let frame: Frame
                    if let cached = frames.object(forKey: id as NSString) { frame = cached }
                    else {
                        let f = try Frame(url)
                        if op.isCancelled { return }
                        frames.setObject(f,forKey:id as NSString,cost:f.photo.pixels.count*MemoryLayout<Float>.stride)
                        frame = f
                    }
                    let p = frame.photo
                    let reading = Reading(p, selection ?? frame.initial, manual: selection != nil)
                    var ratios=[Double]()
                    func result(_ images: [Data]) -> RowResult {
                        let p = ExportPhoto(name: url.lastPathComponent, camera: p.camera,exif: p.exif,isRaw:p.isRaw,
                                          width:p.width,height:p.height,reading:reading,jpegs:images,actual:ratios)
                        return RowResult(photo:p,originalWidth:frame.photo.originalWidth,originalHeight:frame.photo.originalHeight,initial:frame.initial,cheekRatio:frame.cheekRatio)
                    }
                    var images = [frame.original]
                    if let ratio = reading.ratio {
                        let partial = result(images)
                        deliver { session, item in
                            item.output = partial
                            var details = partial.displayInfo
                            details["id"] = id
                            details["rev"] = version
                            session.onMessage?("preview", details)
                        }
                        let map = selection == nil ? (frame.lighting ?? Relighting(p,reading)) : Relighting(p,reading)
                        for target in targetRatios {
                            if op.isCancelled { return }
                            let gain = Float(log2(ratio/Double(target)))
                            let data=try renderPhoto(p, exposure: frame.exposure,field:map, stops:gain)
                            ratios.append(reading.measureJPEG(data))
                            images.append(data)
                        }
                    }
                    let final = result(images)
                    deliver { session, item in
                        item.operation = nil
                        item.output = final
                        var details = final.displayInfo
                        details["id"] = id
                        details["rev"] = version
                        session.onMessage?("done",details)
                    }
                } catch {
                    let message = error.localizedDescription
                    deliver { session, item in
                        item.operation = nil
                        item.output = old
                        session.onMessage?("failure", ["id":id,"error":message])
                    }
                }
            }
        }
        jobs.addOperation(op)
    }
}
