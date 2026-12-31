import AppKit
import Foundation

// Candidates are exact paths. Never traverse a link or expand a filename as a pattern.
struct DiskID:Equatable {
    let dev:dev_t, ino:ino_t, birth:time_t, nanos:Int
    init?(_ path:String) {
        var s=stat()
        guard path.hasPrefix("/"),!path.contains("\0"),lstat(path,&s)==0,
              [S_IFDIR,S_IFREG].contains(s.st_mode & S_IFMT),
              URL(fileURLWithPath:path).resolvingSymlinksInPath().path==path else{return nil}
        dev=s.st_dev;ino=s.st_ino;birth=s.st_birthtimespec.tv_sec;nanos=s.st_birthtimespec.tv_nsec
    }
}
struct Candidate:Identifiable {
    enum Kind:Int { case app,cache,service,data,possible }
    let path:String, stamp:DiskID, type:Kind, name:String
    var id:String {path}
    var short:String {(path as NSString).abbreviatingWithTildeInPath}
    var size:Int64?
    var chosen:Bool { type == .app || type == .cache || type == .service }
    var sensitive:Bool { type == .data || type == .possible }
    var url:URL {URL(fileURLWithPath:path)}
}
struct CleanupScan {
    let item:Item
    let library:String
    var files=[Candidate]()
    var notes=[String]()
    var live=LiveState()
    var otherCopies=false
    var defaults:Set<String>{Set(files.filter(\.chosen).map(\.path))}
    init(_ item:Item,library:String=NSHomeDirectory()+"/Library"){
        self.item=item;self.library=library
    }
    var normal:Bool {library == NSHomeDirectory()+"/Library"}
    func verifyApp() throws {
        guard item.added?.isApple != true, !item.path.hasPrefix("/System/"),
              item.bundle.lowercased() != "local.community.appswitch",
              !item.bundle.lowercased().hasPrefix("com.apple."),
              !item.path.hasPrefix("/Library/Apple/"),
              DiskID(item.path) != nil,
              let info=NSDictionary(contentsOfFile:item.path+"/Contents/Info.plist"),
              info["CFBundleIdentifier"] as? String == item.bundle,
              info["CFBundleExecutable"] as? String == (item.exe as NSString).lastPathComponent,
              try Item.selected(URL(fileURLWithPath:item.path))==item else {
            throw Failure("仅能卸载位置和标识均匹配的独立第三方应用。系统应用和软件管理自身受保护。")
        }
    }
    mutating func append(_ path:String,_ type:Candidate.Kind,_ name:String) {
        guard !files.contains(where:{$0.path==path}), !item.path.hasPrefix(path+"/"),
              !Bundle.main.bundlePath.hasPrefix(path+"/"), path != Bundle.main.bundlePath else{return}
        var s=stat()
        if lstat(path,&s) != 0 {
            if errno != ENOENT {notes.append("无法检查 · "+path)}
            return
        }
        guard let stamp=DiskID(path) else{notes.append("已跳过链接或特殊文件 · "+path);return}
        let shared=otherCopies && type == .cache
        files.append(Candidate(path:path,stamp:stamp,type:shared ? .data:type,name:shared ? name+" · 有其他副本":name))
    }
    mutating func collect() {
        files=[];notes=[]
        append(item.path,.app,"应用程序")
        let key=item.bundle
        guard key.range(of:"^[A-Za-z0-9_-]+([.][A-Za-z0-9_-]+)+$",options:.regularExpression) != nil,
              key.utf8.count<180,!key.lowercased().hasPrefix("com.apple."),
              !key.lowercased().hasPrefix("local.community.appswitch") else {
            notes.append("应用标识不适合匹配文件，仅处理应用本体。");return
        }
        if otherCopies {notes.append("另有同标识副本，缓存和共享数据默认保留。请确认其他副本不再使用这些文件。")}
        let rules:[(String,String,Candidate.Kind,String)]=[
            ("Caches","",.cache,"缓存"),("Logs","",.cache,"日志"),("Logs",".log",.cache,"日志"),
            ("Saved Application State",".savedState",.cache,"窗口状态"),
            ("Preferences",".plist",.data,"偏好设置"),("Application Support","",.data,"应用数据"),
            ("HTTPStorages","",.data,"网络存储"),("HTTPStorages",".binarycookies",.data,"登录信息"),
            ("WebKit","",.data,"网页数据"),("Cookies",".binarycookies",.data,"登录信息"),
            ("Containers","",.data,item == .docker ? "容器数据（含镜像和数据卷）":"沙盒数据"),
            ("Application Scripts","",.data,"应用脚本"),("WebKit"," WebsiteData",.data,"网站数据")]
        for (dir,suffix,type,desc) in rules {
            append(library+"/"+dir+"/"+key+suffix,type,desc)
        }
        let byhost=library+"/Preferences/ByHost/"
        for f in (try? FileManager.default.contentsOfDirectory(atPath:byhost)) ?? [] where f.hasPrefix(key+".") && f.hasSuffix(".plist") {
            if UUID(uuidString:String(f.dropFirst(key.count+1).dropLast(6))) != nil {append(byhost+f,.data,"本机偏好设置")}
        }
        let stem=URL(fileURLWithPath:item.path).deletingPathExtension().lastPathComponent
        if stem.count>=4 && stem.count<100 && !stem.hasPrefix(".") && !stem.contains("/") &&
           !["apple","google","microsoft","adobe","system","shared","common","cloud","local.community.appswitch"].contains(stem.lowercased()) {
            for dir in ["Caches","Logs","Application Support"] {
                append(library+"/"+dir+"/"+stem,.possible,"同名目录 · 请核对归属")
            }
        }
        guard normal else{return}
        for dir in ["Caches","Logs","Preferences","Application Support"] {
            append("/Library/"+dir+"/"+key+(dir=="Preferences" ? ".plist":""),.data,"本机所有用户 · "+dir)
        }
        let cache=FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        if cache.path.hasPrefix("/private/var/folders/") && cache.lastPathComponent=="T" {
            append(cache.path+"/"+key,.cache,"临时文件")
            append(cache.deletingLastPathComponent().path+"/C/"+key,.cache,"系统分配的应用缓存")
        }
        for job in item.jobs+item.additionalStop where FileManager.default.fileExists(atPath:job.file) {
            guard let p=NSDictionary(contentsOfFile:job.file),p["Label"] as? String==job.label,
                  let path=(p["Program"] as? String) ?? (p["ProgramArguments"] as? [String])?.first,
                  item.belongs(path),URL(fileURLWithPath:path).standardizedFileURL.path==path else {
                notes.append("服务归属未确认，保留 · "+job.file);continue
            }
            append(job.file,.service,"后台服务 · "+job.label)
            if item == .docker && item.manualHelpers.contains(path) { append(path,.service,"专用辅助程序") }
        }
        for job in live.detected {
            if job.executable.hasPrefix(item.path+"/Contents/") && !job.label.hasPrefix("com.apple.") {
                append(job.file,.service,"启动项 · "+job.label)
            } else {notes.append("独立服务需使用厂商卸载工具 · "+job.file)}
        }
        if item == .inode || item == .aone {
            let base=URL(fileURLWithPath:item.path).deletingLastPathComponent().path+"/"
            let names=item == .inode ? ["iNodeMon","AuthenMngService","iNodeAuthService.sh","StopService.sh","clientfiles","conf","custom","libs","log","resource","uninstall.sh","CollectInfo","setdns.sh","unsetdns.sh","h3c_eia_cert_ca.cer","generate_patch_package.sh","inode_update_patch.sh","openssl","renew.ps"] : ["components","installInfo.txt","uninstall"]
            for name in names {append(base+name,.data,"配套组件或配置")}
            if item == .inode,let script=try? String(contentsOfFile:"/Library/StartupItems/iNodeAuthService/iNodeAuthService",encoding:.utf8),script.contains("/Applications/iNodeClient") {
                append("/Library/StartupItems/iNodeAuthService",.service,"旧版认证启动项")
            }
        }
        if item == .sun {
            for folder in ["New","Old"] {
                let update="/Library/Application Support/Sunlogin/"+folder+"/SunloginClient.app"
                if Bundle(path:update)?.bundleIdentifier==item.bundle {append(update,.data,"向日葵更新副本")}
            }
        }
        if item == .docker {notes.append("保留 Docker 共享目录和 ~/.docker。勾选沙盒数据会移走虚拟机、镜像和数据卷。")}
        if FileManager.default.fileExists(atPath:item.path+"/Contents/Library/SystemExtensions") {
            notes.append("含系统扩展，建议先使用厂商卸载工具移除扩展。")
        }
    }
    func copies() -> Bool {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier:item.bundle).contains{
            $0.resolvingSymlinksInPath().path != item.path && !$0.path.contains("/.Trash/") && FileManager.default.fileExists(atPath:$0.path)
        }
    }
    mutating func read() throws {
        try verifyApp()
        live=try status()
        otherCopies=copies()
        collect()
        guard files.first?.type == .app else {throw Failure("应用已移动，请刷新后重试。")}
        let end=ProcessInfo.processInfo.systemUptime+1.3
        for i in files.indices {
            files[i].size=measure(files[i],until:min(end,ProcessInfo.processInfo.systemUptime+0.24))
        }
    }
    func status() throws ->LiveState {
        guard let s=try inspect([item])[item] else{throw Failure("无法检查进程。")}
        return s
    }
}
private func measure(_ f:Candidate,until limit:TimeInterval)->Int64? {
    var s=stat()
    guard lstat(f.path,&s)==0 else{return nil}
    if s.st_mode & S_IFMT == S_IFREG {return s.st_blocks*512}
    // Do not open protected containers just to estimate their sizes.
    if f.path.contains("/Library/Containers/") || f.path.contains("/Application Scripts/") {return nil}
    var partial=false
    guard let list=FileManager.default.enumerator(at:f.url,includingPropertiesForKeys:nil,options:[],errorHandler:{_,_ in partial=true;return false}) else{return nil}
    var bytes:Int64=0
    for case let url as URL in list {
        if ProcessInfo.processInfo.systemUptime>limit || lstat(url.path,&s) != 0 || s.st_dev != f.stamp.dev {return nil}
        if s.st_mode & S_IFMT == S_IFREG {bytes += s.st_blocks*512}
    }
    return partial ? nil : bytes
}


struct Receipt {
    var moved=[String]()
    var warnings=[String]()
    var kept=[String]()
    var summary:String {
        warnings.isEmpty ? "已移至废纸篓 · \(moved.count) 项" : "已移走 \(moved.count) 项，仍有项目需核对"
    }
    var text:String {
        var rows=[String]()
        if !warnings.isEmpty {rows+=["需核对"]+warnings+[""]}
        if !kept.isEmpty {rows+=["按选择保留"]+kept+[""]}
        rows+=["已移至废纸篓"]+moved
        return rows.joined(separator:"\n")
    }
}
extension CleanupScan {
    // All work runs off the main queue. Finder may ask for authorization for protected files.
    private func recycle(_ batch:[Candidate]) -> [String:String] {
        var issues=[String:String]()
        let urls=batch.compactMap { f -> URL? in
            guard DiskID(f.path)==f.stamp else {issues[f.path]="项目已变更，已跳过";return nil}
            return f.url
        }
        guard !urls.isEmpty else{return issues}
        let wait=DispatchSemaphore(value:0)
        final class Reply: @unchecked Sendable { var error:String? }
        let reply=Reply()
        DispatchQueue.main.async {
            NSWorkspace.shared.recycle(urls,completionHandler:{_,error in
                reply.error=error?.localizedDescription;wait.signal()
            })
        }
        wait.wait()
        for url in urls {
            var s=stat()
            if lstat(url.path,&s)==0 || errno != ENOENT {issues[url.path]=reply.error ?? "系统未移走此项目"}
        }
        return issues
    }
    private func quiet(_ selected:Set<String>) throws {
        let s=try status()
        guard !s.active else {throw Failure("还有以下进程或服务，未移走文件。请先退出应用或使用厂商卸载工具。\n\n"+s.details)}
        let running=try Command("/bin/ps",["-A","-o","comm="]).run()
        if running.split(separator:"\n").contains(where:{ line in
            line.hasPrefix(item.path+"/Contents/") || item.belongs(String(line)) ||
                files.contains(where:{selected.contains($0.path) && (line == $0.path || line.hasPrefix($0.path+"/"))})
        }) {
            throw Failure("仍有进程在使用此应用，可能来自其他登录账户。请退出后重试。")
        }
    }
    func execute(_ selected:Set<String>) throws -> Receipt {
        precondition(!Thread.isMainThread)
        guard let app=files.first,app.type == .app,app.path==item.path,selected.contains(app.path),
              DiskID(app.path)==app.stamp else {throw Failure("应用已移动或替换。请重新扫描。")}
        try verifyApp()
        let now=try status()
        if now.active { _=try perform(item,.stop) }
        try quiet(selected)
        try verifyApp()
        var check=self
        check.live=try status()
        check.otherCopies=copies()
        check.collect()
        guard !check.live.active,DiskID(app.path)==app.stamp else {throw Failure("应用状态有变化，请重新扫描。")}
        if check.files.contains(where:{ f in selected.contains(f.path) && !files.contains(where:{$0.path==f.path && $0.stamp==f.stamp && $0.type==f.type}) }) {
            throw Failure("退出时有文件被替换。为避免误删，已保留应用和文件，请重新扫描并核对清单。")
        }
        let errors=recycle([app])
        if let reason=errors[app.path] {throw Failure("应用仍在原位置，保留全部关联文件。\n"+reason)}
        var result=Receipt(moved:[app.path])
        var cleanup=[Candidate]()
        for f in files.dropFirst() {
            if !selected.contains(f.path) {result.kept.append(f.short);continue}
            guard check.files.contains(where:{$0.path==f.path && $0.stamp==f.stamp && $0.type==f.type}) else {
                result.warnings.append("已变化或无法确认归属 · "+f.short);continue
            }
            cleanup.append(f)
        }
        let issues=recycle(cleanup)
        for f in cleanup {
            if let error=issues[f.path] {result.warnings.append(f.short+"\n"+error)}
            else {result.moved.append(f.short)}
        }
        if let a=item.added { UserDefaults.standard.removeObject(forKey:"PausedAgents."+a.bundle) }
        Thread.sleep(forTimeInterval:0.45)
        do {
            let after=try status()
            check.live=after
            if after.active {result.warnings.append("仍检测到活动进程或服务\n"+after.details)}
        } catch {result.warnings.append("未能复查后台状态 · "+error.localizedDescription)}
        check.collect()
        for f in check.files where !files.contains(where:{$0.path==f.path}) || (result.moved.contains(f.short) || f.path==item.path) {
            result.warnings.append("仍在原位置 · "+f.short)
        }
        result.warnings+=check.notes.filter{!$0.hasPrefix("保留 Docker") && !$0.hasPrefix("另有同标识")}
        if notes.contains(where:{$0.hasPrefix("含系统扩展")}) {result.warnings.append("系统扩展需用厂商工具单独检查。")}
        for f in files where f.type == .service && !selected.contains(f.path) {
            result.warnings.append("已保留启动项或辅助程序 · "+f.short)
        }
        return result
    }
}

