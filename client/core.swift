import Foundation
import AppKit

struct Failure: LocalizedError {
    var errorDescription:String?
    init(_ message:String) { errorDescription = message }
}
struct Job {
    let label:String, file:String, gui:Bool
    init(_ label:String,_ file:String? = nil,_ gui:Bool = false) {
        self.label=label; self.gui=gui
        self.file="/Library/Launch"+(gui ? "Agents/" : "Daemons/")+(file ?? label)+".plist"
    }
    var domain:String { gui ? "gui/\(getuid())" : "system" }
    var target:String { domain+"/"+label }
}
enum Item: Hashable, Identifiable {
    case inode, easy, aone, sun, docker
    case custom(Added)
    static let allCases:[Item]=[.inode,.easy,.aone,.sun,.docker]
    var added:Added? { if case .custom(let a)=self{return a};return nil }
    var slot:Int { Self.allCases.firstIndex(of:self) ?? -1 }
    var id:String { added?.path ?? "preset-\(slot)" }
    var title:String { added?.title ?? ["iNode","EasyConnect","AOne","向日葵","Docker Desktop"][slot] }
    var desc:String { if let a=added{return a.isApple ? "Apple 应用" : "自定义应用"};return ["H3C 网络认证","深信服 VPN","中国电信办公接入","远程控制","容器与虚拟机"][slot] }
    var path:String { if let a=added{return a.path};return "/Applications/"+["iNodeClient/iNodeClient","EasyConnect","AOne/AOne","SunloginClient","Docker"][slot]+".app" }
    var exe:String { if let a=added{return a.exe};return path+"/Contents/MacOS/"+["iNodeTray","EasyConnect","AOne","SunloginClient","com.docker.backend"][slot] }
    var bundle:String { added?.bundle ?? ["H3C.iNodeTray","com.sangfor.Easyconnect","com.chinatelecom.access-one","com.oray.sunlogin.macclient","com.docker.docker"][slot] }
    var caution:String {
        switch self {
        case .custom:return "将请求应用正常退出，并停止可确认属于它的当前用户辅助进程。请先保存工作。独立的系统级服务会保留。"
        case .docker:return "将正常停止 Docker Desktop、虚拟机和正在运行的容器。请先保存容器内的工作。不会删除镜像、容器或数据卷。"
        case .sun:return "将退出向日葵并停止远程服务。正在使用的远程控制会断开，远程设备可能无法再次连接。"
        case .inode:return "将退出 iNode 并停止认证和监控服务。依赖 iNode 认证的网络可能断开。"
        default:return "将退出客户端并停止它的后台服务。正在使用的办公网络连接可能断开，请先保存工作。"
        }
    }
    var jobs:[Job] {
        switch self {
        case .custom:return []
        case .inode:return [Job("com.h3c.inodeclient.backend","com.apple.iNodeClient")]
        case .easy:return [Job("com.sangfor.EasyMonitor"),Job("com.sangfor.ECAgentProxy",nil,true)]
        case .aone:return [Job("com.access-one.client","sec-client")]
        case .sun:return [Job("com.oray.sunlogin.helper"),Job("com.oray.sunlogin.desktopagent","com.oray.sunlogin.agent",true)]
        case .docker:return [Job("com.docker.vmnetd"),Job("com.docker.socket")]
        }
    }
    var additionalStop:[Job] {
        self == .sun ? [Job("com.oray.sunlogin.service","com.oray.sunlogin"),Job("com.oray.sunlogin.client.startup","com.oray.sunlogin.startup",true)] : []
    }
    var manualHelpers:[String] {
        switch self {
        case .custom:return []
        case .inode:return ["/Applications/iNodeClient/iNodeMon","/Applications/iNodeClient/AuthenMngService"]
        case .easy:return ["EasyMonitor","ECAgent","ECAgentProxy","svpnservice","CSClient.app/Contents/MacOS/CSClient","RSessionClient.app/Contents/MacOS/RSessionClient"].map { path+"/Contents/Resources/bin/"+$0 }
        case .aone:return [path+"/Contents/Resources/bin/ctEAO"]
        case .sun:return [path+"/Contents/Helpers/SunloginClient_Helper",path+"/Contents/Helpers/SunloginClient_Desktop.app/Contents/MacOS/SunloginClient_Desktop"]
        case .docker:return ["/Library/PrivilegedHelperTools/com.docker.vmnetd","/Library/PrivilegedHelperTools/com.docker.socket"]
        }
    }
    func belongs(_ s:String)->Bool {
        if let a=added {return s.hasPrefix(a.path+"/Contents/")}
        if manualHelpers.contains(s) { return true }
        if self == .docker { return s.hasPrefix(path+"/Contents/MacOS/") && !s.hasSuffix("/install") && !s.hasSuffix("/uninstall") }
        return s.hasPrefix(path+"/Contents/")
    }
}
struct Usage {
    let percent:Double
    let residentKB:Int64
    init(cpu:Double,kb:Int64){percent=cpu;residentKB=kb}
    init?(_ processes:[ProcInfo]) {
        guard !processes.isEmpty else{return nil}
        var seen=Set<Int32>(),cpu=0.0,mem:Int64=0
        for process in processes where seen.insert(process.pid).inserted {
            guard let sample=process.sample else{return nil}
            cpu+=sample.percent;mem+=sample.residentKB
        }
        percent=cpu;residentKB=mem
    }
    var cpu:String {String(format:percent>=100 ? "%.0f%%":"%.1f%%",percent)}
    var memory:String {
        let mb=Double(residentKB)*1024/1_000_000
        if mb>=1000 {return String(format:"%.2f GB",mb/1000)}
        return String(format:mb<10 ? "%.1f MB":"%.0f MB",mb)
    }
    var summary:String {"CPU "+cpu+"  ·  "+memory}
    static let note="按识别到的进程汇总。CPU 以单个核心为 100%，内存为常驻内存估算，可能包含共享部分。"
}
struct ProcInfo {
    var sample:Usage?=nil
    let pid:Int32, uid:UInt32, path:String
    var name:String { (path as NSString).lastPathComponent }
}
struct LiveState {
    var installed=false
    var processes=[ProcInfo]()
    var loaded=Set<String>()
    var front=false
    var detected=[DetectedJob]()
    var usage:Usage? {Usage(processes)}
    var onlyProtected:Bool {
        active && !front && processes.allSatisfy{$0.uid==0} && loaded.isSubset(of:Set(detected.filter{!$0.user}.map(\.label)))
    }
    var active:Bool { !processes.isEmpty || !loaded.isEmpty }
    var status:String { !installed && !active ? "未安装" : front ? "运行中" : !processes.isEmpty ? "仅后台" : active ? "已加载" : "已关闭" }
    var details:String {
        var rows=processes.map { "\($0.name)   ·   PID \($0.pid)"+($0.uid==0 ? "   ·   系统" : "") }
        if let usage {
            rows.insert("CPU "+usage.cpu+"   ·   常驻内存约 "+usage.memory+"\n",at:0)
        }
        if !loaded.isEmpty { rows.append("已加载的服务"); rows += loaded.sorted() }
        if !detected.isEmpty {rows.append("匹配到的服务配置");rows += detected.map{ $0.label + ($0.user ? "（用户）" : "（系统，仅查看）") }}
        return rows.isEmpty ? "未发现本应用的进程或已加载服务。" : rows.joined(separator:"\n")
    }
}
typealias Snapshot = [Item:LiveState]
struct Command {
    let bin:String, args:[String]
    init(_ bin:String,_ args:[String]) { self.bin=bin; self.args=args }
    func run() throws ->String {
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:bin);p.arguments=args
        p.standardOutput=pipe;p.standardError=pipe;p.standardInput=FileHandle.nullDevice
        try p.run()
        let out=String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
        p.waitUntilExit()
        guard p.terminationStatus==0 else {
            if out.contains("(-128)") {throw Failure("已取消授权。请核对当前状态。")}
            throw Failure(out.isEmpty ? "操作未完成，退出码 \(p.terminationStatus)。" : String(out.suffix(550)))
        }
        return out
    }
}
func parseState(ps:String,labels:Set<String>,installed:Set<Item>,items:[Item]=Item.allCases,found:[Added:[DetectedJob]]=[:],domains:[String:Set<String>]=[:])->Snapshot {
    var all=[ProcInfo]()
    for line in ps.split(separator:"\n") {
        let parts=line.drop(while:{$0.isWhitespace}).split(maxSplits:2,omittingEmptySubsequences:true,whereSeparator:{$0.isWhitespace})
        guard parts.count==3,let pid=Int32(parts[0]),let uid=UInt32(parts[1]) else {continue}
        var sample:Usage?
        var executable=parts[2]
        if !executable.hasPrefix("/") {
            let values=executable.split(maxSplits:2,omittingEmptySubsequences:true,whereSeparator:{$0.isWhitespace})
            guard values.count==3 else{continue}
            executable=values[2]
            if let percent=Double(values[0].replacingOccurrences(of:",",with:".")),let kb=Int64(values[1]),percent.isFinite,percent>=0,kb>=0 {
                sample=Usage(cpu:percent,kb:kb)
            }
        }
        let path=String(executable).trimmingCharacters(in:.whitespacesAndNewlines)
        if !path.hasPrefix("/"){continue}
        all.append(ProcInfo(sample:sample,pid:pid,uid:uid,path:path))
    }
    var result=Snapshot()
    for i in items {
        let agents=i.added.flatMap{found[$0]} ?? []
        let more=Set(agents.map(\.executable))
        let procs=all.filter{ (i.belongs($0.path) || more.contains($0.path)) && ($0.uid == getuid() || $0.uid==0) }
        var jobs=Set((i.jobs+i.additionalStop).map(\.label)).intersection(labels)
        for job in agents where domains[job.user ? "gui/\(getuid())":"system"]?.contains(job.label)==true {jobs.insert(job.label)}
        let ui=procs.contains{ $0.path==i.exe && $0.uid==getuid() }
        result[i]=LiveState(installed:installed.contains(i),processes:procs,loaded:jobs,front:ui,detected:agents)
    }
    return result
}
func inspect(_ items:[Item]=Item.allCases) throws ->Snapshot {
    let ps=try Command("/bin/ps",["-A","-ww","-o","pid=,uid=,pcpu=,rss=,comm="]).run()
    guard ps.contains("/sbin/launchd") || ps.contains("/usr/libexec/") else { throw Failure("无法读取进程列表。") }
    var labels=Set<String>(),domains=[String:Set<String>]()
    for domain in ["system","gui/\(getuid())"] {
        let output=try Command("/bin/launchctl",["print",domain]).run()
        guard let r=output.range(of:"\n\tservices = {\n") else { throw Failure("无法确认后台服务状态。") }
        let section=output[r.upperBound...].prefix(while:{$0 != "}"})
        for line in section.split(separator:"\n") {
            if let label=line.split(whereSeparator:{$0.isWhitespace}).last {labels.insert(String(label));domains[domain,default:[]].insert(String(label))}
        }
    }
    return parseState(ps:ps,labels:labels,installed:Set(items.filter{FileManager.default.isExecutableFile(atPath:$0.exe)}),items:items,found:discovered(items.compactMap(\.added)),domains:domains)
}
