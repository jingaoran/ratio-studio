import AppKit
import WebKit
import UniformTypeIdentifiers

private let background = NSColor(srgbRed: 0.079, green: 0.083, blue: 0.09, alpha: 1)
private let extensions = "nef nrw arw sr2 srf cr2 cr3 crw dng raf rw2 rwl orf ori pef iiq 3fr erf mos raw kdc jpg jpeg png heic heif tiff tif webp".split(separator: " ").map(String.init)

final class StudioView: WKWebView {
    var receiveFiles: (([URL]) -> Void)?
    var dragging: ((Bool) -> Void)?
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.availableType(from: [.fileURL]) != nil else { return [] }
        dragging?(true)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.availableType(from: [.fileURL]) != nil ? .copy : []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { dragging?(false) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dragging?(false)
        let links = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly:true]) as? [URL] ?? []
        if !links.isEmpty { receiveFiles?(links) }
        return !links.isEmpty
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { dragging?(false) }
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) { menu.removeAllItems() }
}

@main
final class Studio: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKURLSchemeHandler, WKNavigationDelegate {
    var window: NSWindow!
    var view: StudioView!
    var ready = false
    let session = StudioSession()
    private var pending: [URL] = []
    private var lastExport: URL?
    private var isExporting = false
    static func main() {
        let app = NSApplication.shared
        let delegate = Studio()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenus()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController.add(self,name:"studio")
        cfg.setURLSchemeHandler(self, forURLScheme:"studio-photo")
        let bounds = NSScreen.main?.visibleFrame ?? CGRect(x:0,y:0,width:1280,height:850)
        let frame = NSRect(x:0,y:0,width:min(1420, bounds.width-48),height:min(980,bounds.height-50))
        let win = NSWindow(contentRect:frame, styleMask:[.titled,.closable,.resizable,.miniaturizable], backing:.buffered,defer:false)
        win.title = "光比工作室 1.2"
        win.minSize = NSSize(width:900,height:600)
        win.isReleasedWhenClosed = false
        win.backgroundColor = background
        win.center()
        #if !STUDIO_QA
        win.setFrameAutosaveName("MainStudioFrame")
        #endif
        window = win
        view = StudioView(frame: frame,configuration:cfg)
        view.autoresizingMask = [.width, .height]
        view.underPageBackgroundColor = background
        view.navigationDelegate = self
        view.registerForDraggedTypes([.fileURL])
        view.receiveFiles = { [weak self] in self?.openFiles($0) }
        view.dragging = { [weak self] in self?.send("drag",["show":$0]) }
        session.onMessage = { [weak self] in self?.send($0,$1) }
        win.contentView = view
        let web = Bundle.main.resourceURL!.appendingPathComponent("Web")
        view.loadFileURL(web.appendingPathComponent("index.html"), allowingReadAccessTo:web)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        #if STUDIO_QA
        runStudioQA(self)
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
    func application(_ application:NSApplication, open urls:[URL]) { openFiles(urls) }

    func configureMenus() {
        let bar = NSMenu()
        func section(_ title:String) -> NSMenu {
            let m = NSMenu(title:title)
            let item = bar.addItem(withTitle:title,action:nil,keyEquivalent:"")
            item.submenu = m
            return m
        }
        let app = section("光比工作室")
        app.addItem(withTitle:"关于光比工作室",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏光比工作室",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"退出光比工作室",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file = section("文件")
        file.addItem(withTitle:"导入照片…",action:#selector(pick),keyEquivalent:"o").target = self
        file.addItem(withTitle:"导出全部…",action:#selector(exportAll),keyEquivalent:"e").target = self
        file.addItem(.separator())
        file.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit = section("编辑")
        edit.addItem(withTitle:"拷贝",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        let win = section("窗口")
        win.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        win.addItem(withTitle:"缩放",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        NSApp.windowsMenu = win
        let help = section("帮助")
        help.addItem(withTitle:"测光说明",action:#selector(explain),keyEquivalent:"?").target = self
        NSApp.mainMenu = bar
    }

    @objc func explain() { send("help") }
    @objc func pick() {
        guard ready, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image,.rawImage] + extensions.compactMap { UTType(filenameExtension:$0) }
        panel.allowsMultipleSelection = true
        panel.prompt = "导入照片"
        panel.canChooseDirectories = false
        panel.beginSheetModal(for:window) { [weak self] response in
            if response == .OK { self?.openFiles(panel.urls) }
        }
    }

    func openFiles(_ urls:[URL]) {
        if !ready { pending += urls; return }
        var paths = [URL]()
        for url in urls where url.isFileURL {
            if (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true {
                let content = (try? FileManager.default.contentsOfDirectory(at:url,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []
                paths += content.filter { extensions.contains($0.pathExtension.lowercased()) }
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            } else { paths.append(url) }
        }
        guard !paths.isEmpty else { toast("没有找到可导入的照片。"); return }
        session.add(paths)
    }

    func send(_ event:String, _ data:[String:Any] = [:]) {
        guard ready else { return }
        view.callAsyncJavaScript("window.receive(eventName, payload)", arguments:["eventName":event,"payload":data],in:nil,in:.page) { result in
            if case .failure(let e) = result { NSLog("界面更新失败 %@", e.localizedDescription) }
        }
    }
    func toast(_ text:String) { send("notice",["text":text]) }

    func userContentController(_ userContentController: WKUserContentController, didReceive message:WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String:Any],
              let action = body["action"] as? String else { return }
        let id = body["id"] as? String ?? ""
        switch action {
        case "ready":
            ready = true
            send("init",["example":false])
            if !pending.isEmpty { openFiles(pending); pending = [] }
        case "pick": pick()
        case "remove": session.remove(id)
        case "clear": for r in session.rows { session.remove(r.id) }
        case "reset": if let row = session.row(id) { session.process(row) }
        case "grade": session.grade(id,body)
        case "copyAdvice":
            guard let text=body["text"] as? String,text.count<3000 else {return}
            NSPasteboard.general.clearContents()
            toast(NSPasteboard.general.setString(text,forType:.string) ? "已复制 Lightroom 参数建议":"复制失败")
        case "saveGrade":
            if let row=session.row(id),row.editFinal,row.editID==body["seq"] as? Int,let data=row.edited {
                save(id,0,edited:data)
            }
        case "meter": session.edit(id,body)
        case "export": export(id.isEmpty ? session.rows : [session.row(id)].compactMap { $0 })
        case "showExport": if let url = lastExport { NSWorkspace.shared.open(url) }
        case "save": if let index = body["index"] as? Int { save(id,index) }
        default: break
        }
    }

    func webView(_ webView:WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler:@escaping (WKNavigationActionPolicy) -> Void) {
        let permitted = Bundle.main.resourceURL?.appendingPathComponent("Web/index.html").standardizedFileURL
        decisionHandler(navigationAction.request.url?.standardizedFileURL == permitted ? .allow : .cancel)
    }
    func webView(_ webView:WKWebView, start task:WKURLSchemeTask) {
        guard let url = task.request.url, let id = url.host, let index = Int(url.lastPathComponent),
              let row = session.row(id),let photo = row.output?.photo else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let bytes:Data
        if index==8, let data=row.edited, url.pathComponents.dropLast().last==String(row.editID) {bytes=data}
        else if index==7, let mask=photo.reading.area.regions?.mask { bytes=mask }
        else if photo.jpegs.indices.contains(index) {bytes=photo.jpegs[index]}
        else {task.didFailWithError(URLError(.fileDoesNotExist));return}
        task.didReceive(URLResponse(url:url,mimeType:index==7 ? "image/png" : "image/jpeg",expectedContentLength:bytes.count,textEncodingName:nil))
        task.didReceive(bytes)
        task.didFinish()
    }
    func webView(_ webView:WKWebView, stop task:WKURLSchemeTask) {}

    @objc func exportAll() { export(session.rows) }
    private func export(_ rows:[StudioRow]) {
        guard !isExporting, window.attachedSheet == nil else { return }
        if rows.contains(where: { $0.operation != nil }) { toast("仍有照片在测算，完成后即可导出。");return }
        let photos = rows.compactMap { $0.output?.photo }.filter { $0.jpegs.count == 7 }
        guard !photos.isEmpty else { toast("请先导入照片并完成测算。");return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "导出至此"
        let skip = photos.count == rows.count ? "" : "另有 \(rows.count-photos.count) 张没有有效读数，将跳过。"
        panel.message = "导出 \(photos.count) 张照片的光比数据、六档参考图和对比总览。\(skip)"
        panel.beginSheetModal(for:window) { [weak self] response in
            guard let self = self, response == .OK, let dir = panel.url else { return }
            self.isExporting = true
            self.send("exporting",["busy":true])
            DispatchQueue.global(qos:.userInitiated).async {
                let outcome = Result { try exportPhotos(photos,to:dir) }
                DispatchQueue.main.async {
                    self.isExporting = false
                    self.send("exporting",["busy":false])
                    switch outcome {
                    case .success(let url):
                        self.lastExport = url
                        self.send("notice",["text":"已导出 \(photos.count) 组光比参考","reveal":true])
                    case .failure(let error):self.toast(error.localizedDescription)
                    }
                }
            }
        }
    }
    private func save(_ id:String,_ index:Int,edited:Data?=nil) {
        guard let p = session.row(id)?.output?.photo, p.jpegs.indices.contains(index),
              window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg]
        panel.canCreateDirectories = true
        let suffix = edited != nil ? "调色" : index == 0 ? "原片预览" : "\(targetRatios[index-1])比1"
        panel.nameFieldStringValue = (p.name as NSString).deletingPathExtension + "-" + suffix + ".jpg"
        panel.beginSheetModal(for:window) { [weak self] response in
            if response == .OK, let url = panel.url {
                do { try (edited ?? p.jpegs[index]).write(to:url,options:.atomic); self?.toast("已保存 \(url.lastPathComponent)") }
                catch { self?.toast(error.localizedDescription) }
            }
        }
    }
}
