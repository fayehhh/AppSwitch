import Foundation
import AppKit

struct LocalSocket:Hashable {
    let port:UInt16,kind:Int32,generation:UInt64
    var label:String {kind==1 ? "TCP 监听" : kind==2 ? "UDP 绑定":"TCP 连接"}
    static func read(_ pid:Int32,_ port:UInt16=0)->([LocalSocket],Bool) {
        var sockets=[LocalSocket]()
        let code=localPorts(pid,port){number,kind,stamp in
            if port != 0 || kind != 3 {sockets.append(LocalSocket(port:number,kind:kind,generation:stamp))}
        }
        return (sockets,code==0)
    }
}
struct PortEntry:Hashable {
    let port:UInt16,kind:Int32
    var label:String {kind==1 ? "TCP 监听":kind==2 ? "UDP 绑定":"TCP 连接"}
}
struct OwnerID:Hashable {
    let pid:Int32,start:UInt64,path:String
}
struct PortOwner:Identifiable {
    let id:OwnerID,canStop:Bool,appName:String,sockets:[LocalSocket]
    var processName:String {(id.path as NSString).lastPathComponent}
    var name:String {appName.isEmpty ? processName:appName}
    var entries:[PortEntry] {
        Set(sockets.map{PortEntry(port:$0.port,kind:$0.kind)}).sorted{($0.port,$0.kind)<($1.port,$1.kind)}
    }
    var summary:String {
        let all=entries
        let text=all.prefix(8).map{String($0.port)+" "+$0.label}.joined(separator:"、")
        return all.count>8 ? text+" 等共 "+String(all.count)+" 项":text
    }
    static func read(_ pid:Int32,port:UInt16,items:[Item])->PortOwner? {
        make(pid,sockets:LocalSocket.read(pid,port).0,items:items)
    }
    static func make(_ pid:Int32,sockets raw:[LocalSocket],items:[Item])->PortOwner? {
        let sockets=raw.sorted{($0.port,$0.kind)<($1.port,$1.kind)}
        guard !sockets.isEmpty else{return nil}
        var buffer=[CChar](repeating:0,count:4096),eligible:Int32=0
        let start=localOwner(pid,&buffer,4096,&eligible)
        let path=start==0 ? "PID \(pid)" : String(cString:buffer)
        var name=items.first{$0.belongs(path)}?.title ?? ""
        if name.isEmpty,let range=path.range(of:".app/Contents/",options:.caseInsensitive) {
            let file=String(path[..<range.lowerBound])+".app"
            let raw=FileManager.default.displayName(atPath:file)
            name=raw.lowercased().hasSuffix(".app") ? String(raw.dropLast(4)):raw
        }
        if name.isEmpty,let app=NSRunningApplication(processIdentifier:pid),app.bundleURL != nil {
            name=app.localizedName ?? ""
        }
        return PortOwner(id:OwnerID(pid:pid,start:start,path:path),canStop:start>0 && eligible==1,appName:name,sockets:sockets)
    }
    static func find(_ number:UInt16,items:[Item])throws ->[PortOwner] {
        guard number>0 else{throw Failure("端口请输入 1 到 65535 的整数。")}
        var capacity=2048
        while capacity<=131072 {
            var pids=[Int32](repeating:0,count:capacity)
            let count=Int(localPids(&pids,Int32(capacity)))
            guard count>0 else{throw Failure("暂时无法读取本机进程列表。")}
            if count>=capacity {capacity*=2;continue}
            var results=[PortOwner]()
            for pid in pids.prefix(count) where pid>0 {
                if let owner=read(pid,port:number,items:items) {results.append(owner)}
            }
            return results.sorted{($0.sockets.first!.kind,$0.id.pid)<($1.sockets.first!.kind,$1.id.pid)}
        }
        throw Failure("无法完整列出进程。")
    }
    func signal(_ number:UInt16,force:Bool) throws {
        guard canStop,let socket=sockets.first,number==socket.port else {throw Failure("无权结束此进程，或端口已变化。")}
        let code=id.path.withCString{ releaseLocalPort(id.pid,id.start,$0,number,socket.kind,socket.generation,force ? 1:0) }
        if code != 0 {throw Failure(code == -4 ? "系统未允许结束此进程。":"进程或端口已变化，已取消操作。")}
    }
}
struct PortAction:Identifiable {
    let id=UUID()
    let target:PortOwner,force:Bool
    var title:String {force ? "强制结束":"结束进程"}
}
final class PortReview:ObservableObject,Identifiable {
    let id=UUID()
    let items:[Item]
    let selected:Item?
    @Published private(set) var number:UInt16
    @Published private(set) var input:String
    func edit(_ raw:String) {
        guard !working,selected==nil,raw != input else{return}
        input=raw;number=0;owners=[];note="";error=false;retry=[];pending=nil
    }
    func search() {
        guard !working,selected==nil else{return}
        guard let port=Self.validate(input) else{
            error=true;note="请输入 1 到 65535 之间的整数。";return
        }
        number=port;input=String(port);reload()
    }
    var portCount:Int {Set(owners.flatMap{$0.entries.map(\.port)}).count}
    @Published var owners=[PortOwner]()
    @Published var pending:PortAction?
    @Published var working=false
    @Published var note=""
    @Published var error=false
    @Published var retry=Set<OwnerID>()
    init(_ options:[UInt16],items:[Item],selected:Item?=nil) {
        number=options.first ?? 0;input=options.first.map{String($0)} ?? "";self.items=items;self.selected=selected
    }
    static func validate(_ raw:String) -> UInt16? {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.utf8.allSatisfy({$0>=48 && $0<=57}),let n=UInt16(text),n>0 else {return nil}
        return n
    }
    func reload(_ action:PortAction?=nil){
        guard !working else{return}
        let port=number,list=items,app=selected
        working=true;note="";error=false
        DispatchQueue.global(qos:.userInitiated).async {
            var problem:String?
            if let a=action {
                do {
                    guard let endpoint=a.target.sockets.first else {throw Failure("端口已变化，请重新查询。")}
                    if app != nil {
                        let current=LocalSocket.read(a.target.id.pid)
                        guard current.1,Set(current.0)==Set(a.target.sockets) else {throw Failure("该进程的端口已变化，请核对更新后的列表。")}
                    }
                    try a.target.signal(endpoint.port,force:a.force)
                    for _ in 0..<15 {
                        Thread.sleep(forTimeInterval:0.12)
                        if PortOwner.read(a.target.id.pid,port:port,items:list)?.id != a.target.id {break}
                    }
                    Thread.sleep(forTimeInterval:0.3)
                }catch{problem=error.localizedDescription}
            }
            var partial=false
            let outcome=Result{ () throws -> [PortOwner] in
                guard let app else{return try PortOwner.find(port,items:list)}
                guard let state=try inspect([app])[app] else {throw Failure("无法读取应用状态。")}
                var results=[PortOwner]()
                for process in state.processes {
                    let (sockets,ok)=LocalSocket.read(process.pid)
                    if !ok {partial=true}
                    guard !sockets.isEmpty else{continue}
                    guard let owner=PortOwner.make(process.pid,sockets:sockets,items:list),
                          owner.id.path==process.path else{partial=true;continue}
                    results.append(owner)
                }
                return results.sorted{$0.id.pid<$1.id.pid}
            }
            let restricted=partial
            let failure=problem
            DispatchQueue.main.async{
                self.working=false
                switch outcome {
                case .failure(let e):
                    self.error=true;self.note=e.localizedDescription;self.owners=[]
                case .success(let found):
                    self.owners=found
                    if restricted {self.note="部分进程没有读取权限，结果可能不完整。"}
                    self.retry=self.retry.intersection(found.map(\.id))
                    if let failure {self.error=true;self.note=failure;return}
                    guard let a=action else{return}
                    if found.contains(where:{$0.id==a.target.id}) {
                        self.error=true
                        if !a.force {self.retry.insert(a.target.id)}
                        self.note=a.force ? "进程仍占用端口，请稍后刷新。":"进程仍占用端口，可等待退出或确认强制结束。"
                    } else if app != nil {
                        self.note=restricted ? "复查时部分进程不可见，请重新查询。":"所选进程已不再占用可见端口。"
                    } else {
                        self.note=found.isEmpty ? "复查未发现端口 \(port) 的可见占用。":"所选进程已释放端口，仍有其他进程占用。"
                    }
                }
            }
        }
    }
}
extension Model {
    func showAppPorts(_ item:Item) {
        guard busy==nil,!cleaning,portReview==nil,items.contains(item) else{return}
        let view=PortReview([],items:items,selected:item)
        portReview=view;view.reload()
    }
    func openPortSearch() {
        guard busy==nil,!cleaning,portReview==nil else{return}
        portReview=PortReview([],items:items)
    }
}
