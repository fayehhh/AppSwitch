import AppKit
import Foundation
import UniformTypeIdentifiers

struct Added:Hashable,Codable {
    let path:String, bundle:String, exe:String, title:String
    var isApple:Bool { path.hasPrefix("/System/") || bundle.hasPrefix("com.apple.") }
    var url:URL { URL(fileURLWithPath:path) }
    var valid:Bool {
        let root=url.standardizedFileURL
        return root.path==path && path.hasPrefix("/") && root.pathExtension.lowercased()=="app" &&
        !root.deletingLastPathComponent().path.lowercased().contains(".app/") &&
        !root.deletingLastPathComponent().path.lowercased().hasSuffix(".app") &&
        !path.hasPrefix("/System/Library/") && !path.hasPrefix("/Library/Apple/") &&
        !path.contains("/.Trash/") && !bundle.isEmpty && bundle != "local.community.AppSwitch" &&
        !["com.apple.finder","com.apple.dock","com.apple.loginwindow","com.apple.systemuiserver"].contains(bundle.lowercased()) &&
        !Item.allCases.contains(where:{$0.bundle.lowercased()==bundle.lowercased() || $0.path==path}) &&
        exe.hasPrefix(path+"/Contents/MacOS/") && URL(fileURLWithPath:exe).standardizedFileURL.path==exe
    }
    static func resolve(_ file:URL) throws ->Added {
        let root=file.standardizedFileURL.resolvingSymlinksInPath()
        let fm=FileManager.default
        guard file.isFileURL,root.pathExtension.lowercased()=="app",
              let b=Bundle(url:root),let bid=b.bundleIdentifier,
              let main=b.executableURL, fm.isExecutableFile(atPath:main.path),
              main.resolvingSymlinksInPath().path.hasPrefix(root.path+"/Contents/") else {
            throw Failure("请选择已安装且含有可执行程序的 .app。")
        }
        if bid=="local.community.AppSwitch" {throw Failure("不能将「软件管理」本身添加到列表。")}
        if Item.allCases.contains(where:{$0.bundle.lowercased()==bid.lowercased() || $0.path==root.path}) {
            throw Failure("已经在预设列表中。")
        }
        let raw=fm.displayName(atPath:root.path)
        let name=raw.lowercased().hasSuffix(".app") ? String(raw.dropLast(4)) : raw
        let a=Added(path:root.path,bundle:bid,exe:main.path,title:name)
        guard a.valid else {throw Failure("请选择独立的应用程序，不能添加系统组件或嵌套的辅助程序。")}
        return a
    }
    func verify() throws {
        guard valid,let n=try? Added.resolve(url),n.bundle==bundle,n.exe==exe else {
            throw Failure("应用已移动或程序信息发生变化。请从列表移除旧记录并重新添加。")
        }
    }
}
struct Store {
    let file:URL
    init(file:URL?=nil) {
        self.file=file ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("local.community.AppSwitch/Applications.json")
    }
    struct Saved:Codable {
        var apps:[Added]
        var hidden:[String]
    }
    func read() throws ->(list:[Item],hidden:Set<String>) {
        guard FileManager.default.fileExists(atPath:file.path) else {return ([],[])}
        let raw=try Data(contentsOf:file)
        let decoder=JSONDecoder()
        let saved:Saved
        if let old=try? decoder.decode([Added].self,from:raw) {
            saved=Saved(apps:old,hidden:[])
        } else {
            saved=try decoder.decode(Saved.self,from:raw)
        }
        var paths=Set<String>(),bundles=Set<String>()
        let list=saved.apps.filter{$0.valid && paths.insert($0.path).inserted && bundles.insert($0.bundle.lowercased()).inserted}.map(Item.custom)
        return (list,Set(saved.hidden).intersection(Set(Item.allCases.map(\.bundle))))
    }
    func load() throws ->[Item] { try read().list }
    func save(_ list:[Item],hidden:Set<String>) throws {
        let fm=FileManager.default
        try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let bytes=try JSONEncoder().encode(Saved(apps:list.compactMap(\.added),hidden:hidden.sorted()))
        try bytes.write(to:file,options:.atomic)
    }
}

extension Item {
    static func selected(_ url:URL) throws ->Item {
        let resolved=url.standardizedFileURL.resolvingSymlinksInPath()
        if let preset=allCases.first(where:{$0.path==resolved.path}) {
            guard let b=Bundle(url:resolved),b.bundleIdentifier==preset.bundle,
                  b.executableURL?.path==preset.exe,
                  FileManager.default.isExecutableFile(atPath:preset.exe) else {
                throw Failure("此位置的应用与原预设不匹配，无法恢复。")
            }
            return preset
        }
        return .custom(try Added.resolve(url))
    }
    // Absence is different from a permission failure, an offline disk or a broken symlink.
    static func missing(_ path:String)->Bool {
        guard !path.hasPrefix("/Volumes/"), !path.hasPrefix("/Network/"),
              !path.contains("/Library/CloudStorage/"),!path.contains("/Mobile Documents/"),
              path.hasPrefix("/"),path.lowercased().hasSuffix(".app") else {return false}
        var st=stat()
        guard lstat(path,&st) != 0, errno==ENOENT else{return false}
        var parent=URL(fileURLWithPath:path).deletingLastPathComponent()
        while parent.path != "/" {
            if lstat(parent.path,&st)==0 {
                return (st.st_mode & S_IFMT)==S_IFDIR && access(parent.path,R_OK|X_OK)==0
            }
            if errno != ENOENT {return false}
            parent.deleteLastPathComponent()
        }
        return false
    }
    var absent:Bool { Item.missing(path) }
}
struct DetectedJob {
    let label:String, file:String, executable:String, user:Bool
    var target:String { (user ? "gui/\(getuid())/" : "system/")+label }
}
// Only app-owned executable paths or explicit bundle associations count.
// Never use a substring of a display name or an argument as process ownership.
func discovered(_ apps:[Added])->[Added:[DetectedJob]] {
    guard !apps.isEmpty else{return [:]}
    let fm=FileManager.default
    var out=[Added:[DetectedJob]]()
    let dirs=[NSHomeDirectory()+"/Library/LaunchAgents","/Library/LaunchAgents","/Library/LaunchDaemons"]
    for dir in dirs {
        let user = !dir.hasSuffix("LaunchDaemons")
        for file in (try? fm.contentsOfDirectory(atPath:dir)) ?? [] where file.hasSuffix(".plist") {
            let path=dir+"/"+file
            guard let p=NSDictionary(contentsOfFile:path) as? [String:Any],
                  let label=p["Label"] as? String, !label.isEmpty,!label.contains("/"),
                  let raw=(p["Program"] as? String) ?? (p["ProgramArguments"] as? [String])?.first,
                  raw.hasPrefix("/") else {continue}
            let program=URL(fileURLWithPath:raw).standardizedFileURL.resolvingSymlinksInPath().path
            let associated=p["AssociatedBundleIdentifiers"] as? [String] ?? []
            for a in apps {
                let local=program.hasPrefix(a.path+"/Contents/")
                guard local || (associated==[a.bundle] && program.hasPrefix("/Library/PrivilegedHelperTools/")) else {continue}
                out[a,default:[]].append(DetectedJob(label:label,file:path,executable:program,user:user))
            }
        }
    }
    return out
}
func customAgents(_ a:Added,_ state:LiveState,_ start:Bool) throws {
    guard !a.isApple else {return}
    let key="PausedAgents."+a.bundle
    var paused=Set(UserDefaults.standard.stringArray(forKey:key) ?? [])
    for job in state.detected where job.user && job.executable.hasPrefix(a.path+"/Contents/") && !job.label.lowercased().hasPrefix("com.apple.") {
        if start {
            if paused.contains(job.label) {
                if !state.loaded.contains(job.label) {
                    _=try Command("/bin/launchctl",["bootstrap","gui/\(getuid())",job.file]).run()
                }
                paused.remove(job.label)
            }
        } else if state.loaded.contains(job.label) {
            guard let report=try? Command("/bin/launchctl",["print",job.target]).run(),
                  report.components(separatedBy:"\n").contains(where:{$0.trimmingCharacters(in:.whitespaces)=="program = "+job.executable}) else {continue}
            _=try Command("/bin/launchctl",["bootout",job.target]).run()
            paused.insert(job.label)
        }
        UserDefaults.standard.set(paused.sorted(),forKey:key)
    }
}
func runCustom(_ item:Item,_ a:Added,_ action:Action) throws ->String {
    try a.verify()
    func status()throws ->LiveState {
        guard let s=try inspect([item])[item] else {throw Failure("未能读取应用状态。")}
        return s
    }
    let s=try status()
    if action == .start {
        try customAgents(a,s,true)
        _=try Command("/usr/bin/open",[a.path]).run()
        for _ in 0..<25 {
            Thread.sleep(forTimeInterval:0.42)
            let current=try status()
            if current.front {return "\(a.title) 已打开"}
            if !current.processes.isEmpty && !s.active {return "\(a.title) 已在后台启动"}
        }
        throw Failure("已请求打开 \(a.title)，暂未检测到主进程。请查看客户端提示。")
    }
    if !s.active {return "\(a.title) 已关闭"}
    try quitClient(item,s)
    let after=try status()
    if after.front {throw Failure("主程序仍在运行，请先处理保存或退出提示。")}
    try customAgents(a,after,false)
    Thread.sleep(forTimeInterval:1)
    let rest=try status()
    if !a.isApple && !rest.front {
        for proc in rest.processes where proc.uid==getuid() && proc.pid>1 && proc.path != a.exe && proc.path.hasPrefix(a.path+"/Contents/") {
            // Only signal same-user helper executables whose full path still matches.
            if let app=NSRunningApplication(processIdentifier:proc.pid),app.activationPolicy == .regular {continue}
            _=proc.path.withCString { stopUserHelper(proc.pid,$0) }
        }
    }
    for _ in 0..<9 {
        Thread.sleep(forTimeInterval:0.45)
        let c=try status()
        if !c.active {return "\(a.title) 已关闭"}
        if c.onlyProtected {return "\(a.title) 已退出，独立系统服务仍保留"}
    }
    throw Failure("仍检测到 \(a.title) 的进程或服务。可能有未保存的工作或单独的后台启动项，点击状态查看详情。")
}

