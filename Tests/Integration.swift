import WebKit
import AppKit

// This file is compiled only by build.command --qa <app>. Pass a writable
// scratch folder followed by at least two different, readable photos.
@MainActor func runStudioQA(_ s: Studio) {
    Task { @MainActor in
        let args = CommandLine.arguments
        guard args.count >= 4 else { exit(1) }
        let root = URL(fileURLWithPath:args[1],isDirectory:true)
        func delay(_ ms:UInt64) async { try? await Task.sleep(nanoseconds:ms*1_000_000) }
        func js(_ code:String) async throws -> Any? {
            try await s.view.evaluateJavaScript(code)
        }
        func check(_ code:String) async throws {
            for _ in 0...260 {
                if try await js("Boolean("+code+")") as? Bool == true { return }
                await delay(100)
            }
            throw StudioError("界面验证失败 "+code)
        }
        @MainActor func capture(_ name:String) async throws {
            await delay(220)
            let cfg = WKSnapshotConfiguration()
            cfg.snapshotWidth = NSNumber(value: s.view.bounds.width/2)
            let im = try await s.view.takeSnapshot(configuration:cfg)
            if let data = im.tiffRepresentation,let jpg = NSBitmapImageRep(data:data)?.representation(using:.png,properties:[:]) {
                try jpg.write(to:root.appendingPathComponent(name+".png"))
            }
        }
        do {
            s.window.setContentSize(NSSize(width:1280,height:800))
            for _ in 0...60 { if s.ready {break}; await delay(120) }
            try await capture("home")
            guard s.ready else { throw StudioError("页面未加载") }
            var paths=args.dropFirst(2).map { URL(fileURLWithPath:$0) }
            let invalid = root.appendingPathComponent(UUID().uuidString + ".nef")
            try Data([1,2,3,4]).write(to:invalid)
            paths.insert(invalid,at:1)
            s.openFiles(paths)

            await delay(1550)
            try await capture("first")
            try await check("photos.size === \(paths.count) && [...photos.values()].every(d=>!d.busy) && $$('.alert-row').length===1")
            try await check("document.querySelector('article .reference img').naturalWidth>0 && $('article .stage img').naturalWidth>0")
            _ = try await js("document.querySelectorAll('.entry')[1].querySelector('[data-act=remove]').click()")
            try await check("photos.size === \(paths.count-1)")
            try? FileManager.default.removeItem(at:invalid)
            try await check("document.querySelector('article .zones').naturalWidth>0 && [...photos.values()][0].actual.length===6")
            _ = try await js("if(viewer.open)viewer.close();$('.entry').click();true")
            try await capture("analysis")
            try await check("$('.cheek-read') && $$('.actual').length>=12 && $('.actual').textContent.includes('复测')")
            _ = try await js("$('.grade-toggle').click()")
            try await check("!$('[data-grade=save]').disabled && $('.grade-result').textContent.includes('分区均值')")
            try await capture("grade")
            _ = try await js("let slider=$('[data-param=exposure]');slider.value=.3;slider.dispatchEvent(new Event('input',{bubbles:true}));true")
            try await check("!$('[data-grade=save]').disabled && $('[data-param=exposure]').value==='0.3'")
            _ = try await js("$('[data-grade=zero]').click()")
            try await check("!$('[data-grade=save]').disabled && $('[data-param=exposure]').value==='0'")
            for t in [2,4,8] {
                _ = try await js("$('[data-t=\"\(t)\"]').click()")
                try await check("!$('[data-grade=save]').disabled && !$('.grade-result').textContent.includes('未达')")
                let row=s.session.rows[0]
                guard let jpg=row.edited,let zone=row.output?.initial.regions,
                      abs(zone.measureJPEG(jpg)/Double(t)-1)<=0.15 else {throw StudioError("调色档位误差过大")}
                print("target",t,"actual",zone.measureJPEG(jpg))
            }
            _ = try await js("$('[data-grade=portrait]').click()")
            try await check("!$('[data-grade=save]').disabled && $('[data-param=face]').value==='0.17'")
            try await capture("portrait")
            try await check("lightroom([...photos.values()][0]).includes('暗面局部蒙版')")
            _ = try await js("$('[data-grade=mono]').click()")
            try await check("!$('[data-grade=save]').disabled && $('[data-param=saturation]').value==='-100'")
            try await capture("mono")
            _ = try await js("$('[data-grade=compress]').click()")
            try await check("!$('[data-grade=save]').disabled && $('.grade-result').textContent.includes('分区均值')")
            _ = try await js("$('[data-grade=hold]').dispatchEvent(new PointerEvent('pointerdown',{bubbles:true}));true")
            try await check("$('.edit-frame .tag').textContent==='原片'")
            _ = try await js("$('[data-grade=hold]').dispatchEvent(new PointerEvent('pointerup',{bubbles:true}));true")
            try await check("$('.edit-frame .tag').textContent==='调色预览'")
            s.window.setContentSize(NSSize(width:910,height:620))
            _ = try await js("$('.grading').scrollIntoView({block:'start'})")
            await delay(200)
            try await capture("gradeSmall")
            s.window.setContentSize(NSSize(width:1280,height:800))
            _ = try await js("$('.grade-toggle').click();$('.entry').click()")
            _ = try await js("$('[data-act=mask]').click()")
            try await check("$('article .zones').hidden")
            _ = try await js("$('[data-act=mask]').click()")
            _ = try await js("document.querySelectorAll('article .reference')[4].click()")
            try await check("viewer.open && detail.index===5 && $('#v-tag').textContent.includes('复测')")
            try await capture("ten")
            _ = try await js("$('#v-mask').click()")
            try await check("!$('#v-image .zones').hidden")
            _ = try await js("viewer.close()")
            await delay(150)
            _ = try await js("document.querySelectorAll('.entry')[1].click()")
            try await check("Array.from(photos.keys())[1]===activeID")
            try await capture("second")
            _ = try await js("document.querySelectorAll('article')[1].querySelector('[data-act=refs][data-mode=full]').click()")
            try await capture("whole")
            _ = try await js("document.querySelectorAll('article')[1].querySelector('.reference').click()")
            try await check("viewer.open && detail.index===1 && $('#v-image img').naturalHeight>0")
            _ = try await js("$('.next').click(); $('#v-zoom').click()")
            try await check("detail.index===2 && detail.zoom")
            try await capture("viewer")
            _ = try await js("viewer.close();$('.entry').click()")
            let one=s.session.rows[0], other=s.session.rows[1]
            let prior=other.output!.photo.reading.high
            _ = try await js("$('[data-act=manual]').click()")
            try await check("[...photos.values()][0].manual && [...photos.values()][0].ready && !!$('.point.b')")
            _ = try await js("$('.point.b').click(); let target = $('.stage .picture'), rect = target.getBoundingClientRect(); target.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,clientX:rect.left+.58*rect.width,clientY:rect.top+.55*rect.height,pointerId:1})); target.dispatchEvent(new PointerEvent('pointerup',{bubbles:true,pointerId:1}));true")
            await delay(500)
            try await check("[...photos.values()][0].manual && [...photos.values()][0].ready")
            guard one.output!.photo.reading.manual,other.output!.photo.reading.high==prior else {throw StudioError("逐张独立取样失败")}
            try await capture("manual")
            _ = try await js("$('article [data-act=reset]').click()")
            try await check("[...photos.values()][0].rev>=4 && ![...photos.values()][0].manual && [...photos.values()][0].ready")
            s.window.setContentSize(NSSize(width:910,height:620))
            try await capture("small")
            let batch = s.session.rows.compactMap { $0.output?.photo }
            let exported = try exportPhotos(batch,to:root)
            for p in batch { print(p.name,p.reading.ratio ?? -1,p.jpegs.count) }
            print(exported.path)
            _ = try await js("document.querySelector('article [data-act=remove]').click()")
            try await check("photos.size===\(paths.count-2)")
            _ = try await js("$('[data-act=clear]').click();$('[data-act=confirm]').click()")
            try await check("photos.size===0 && !home.hidden")
            print("UI PASS")
            exit(0)
        } catch {
            print("ERROR",error)
            print((try? await js("document.body.innerText")) ?? "")
            exit(2)
        }
    }
}
