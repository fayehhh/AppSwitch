import SwiftUI
import AppKit
final class Model: ObservableObject {
    @Published var states=Snapshot()
    @Published var busy:Item?
    @Published var review:Review?
    @Published var portReview:PortReview?
    @Published var starting=false
    @Published var message=""
    @Published var failed=false
    @Published var last=""
    var inFlight=false
    var icons=[Item:NSImage]()
    @Published var custom=[Item]()
    @Published var hidden=Set<String>()
    @Published var undoList:(list:[Item],hidden:Set<String>)?
    @Published var cleaning=false
    var storeReadable=true
    @Published var query=""
    @Published var scope=ListScope.all
    @Published var compact=false
    @Published var alphabetic=false
    @Published var focusID=UUID()
    @Published var over=false
    var fitNewItems:(()->Void)?
    var fitHeight:(()->Void)?
    var scrollTarget="first"
    @Published var scrollID=UUID()
    let store:Store
    var problem=""
    var sequence=0
    var timer:Timer?
    init(store:Store=Store()){
        self.store=store
        do {let saved=try store.read();custom=saved.list;hidden=saved.hidden} catch {storeReadable=false;report("读取应用列表失败。"+error.localizedDescription)}
        for i in items { icon(i) }
    }
    func tick(){
        refresh()
        timer=Timer.scheduledTimer(withTimeInterval:5,repeats:true){ [weak self] _ in
            if NSApp.isActive {self?.refresh()}
        }
    }
    func refresh(prune:Bool=false){
        guard busy==nil,!cleaning,portReview==nil else{return}
        if prune {
            sequence+=1;cleaning=true
        } else if inFlight {return}
        inFlight=true
        let seq=sequence, selected=items
        DispatchQueue.global(qos:.utility).async {
            let candidates=prune ? selected.filter{ $0.absent } : []
            if !candidates.isEmpty { Thread.sleep(forTimeInterval:0.65) }
            let result=Result{try inspect(selected)}
            let gone=Set(candidates.filter{ $0.absent })
            DispatchQueue.main.async {
                guard seq==self.sequence else{return}
                self.inFlight=false;self.cleaning=false
                switch result {
                case .success(let list):
                    self.apply(list)
                    if prune {
                        let missing=selected.filter{gone.contains($0) && list[$0]?.installed==false && $0.absent}
                        if missing.isEmpty {
                            if self.storeReadable {self.message="刷新完成，没有需要移除的应用";self.failed=false}
                        } else {
                            self.removeItems(missing,automatic:true)
                        }
                    }
                case .failure(let e):self.states=[:];self.report(e.localizedDescription)
                }
            }
        }
    }
    func apply(_ list:Snapshot) {
        states=list
        let f=DateFormatter();f.dateFormat="HH:mm:ss";last=f.string(from:Date())
    }
    func report(_ error:String){
        failed=true;problem=error;message="操作未完成，点此查看原因"
    }
    func alert(_ name:String,_ text:String) {
        let a=NSAlert();a.messageText=name;a.informativeText=text;a.addButton(withTitle:"知道了")
        a.runModal()
    }
    func details(_ item:Item) {
        guard let s=states[item] else {return}
        let panel=NSAlert()
        panel.messageText=item.title+"  ·  "+s.status
        panel.icon=icons[item];panel.addButton(withTitle:"好")
        panel.informativeText=item.added==nil ? "预设应用，支持专用服务管理" : "自定义应用，仅管理可识别的当前用户进程。系统级服务仅供查看。"
        let scroll=NSScrollView(frame:NSRect(x:0,y:0,width:394,height:205))
        let t=NSTextView(frame:NSRect(x:0,y:0,width:386,height:205))
        t.isEditable=false;t.isSelectable=true;t.isVerticallyResizable=true;t.isHorizontallyResizable=false
        t.maxSize=NSSize(width:386,height:CGFloat.greatestFiniteMagnitude)
        t.textContainer?.widthTracksTextView=true;t.textContainerInset=NSSize(width:6,height:8)
        t.string=s.details+"\n\n"+item.path+"\n"+item.bundle;t.font = .systemFont(ofSize:12)
        t.textColor = .labelColor;scroll.hasVerticalScroller=true;scroll.documentView=t
        panel.accessoryView=scroll;panel.runModal()
    }
    func request(_ i:Item,_ action:Action){
        guard busy==nil,!cleaning,items.contains(i) else{return}
        if action == .stop {
            let a=NSAlert();a.messageText="关闭「\(i.title)」？";a.informativeText=i.caution
            a.icon=icons[i];a.addButton(withTitle:"取消");a.addButton(withTitle:"确认关闭")
            a.buttons[1].hasDestructiveAction=true
            guard a.runModal() == .alertSecondButtonReturn else{return}
        }
        undoList=nil;busy=i;sequence+=1;inFlight=false;starting=action == .start;failed=false
        message=starting ? "正在启用 \(i.title)…" : "正在关闭 \(i.title)…"
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result{try perform(i,action)}
            DispatchQueue.main.async {
                self.busy=nil
                switch result {
                case .success(let text):self.message=text;self.failed=false
                case .failure(let e):self.report(e.localizedDescription)
                }
                self.refresh()
            }
        }
    }
}

enum ListScope:String,CaseIterable {
    case all="全部",active="有活动",idle="已关闭"
}
enum Layout {
    static let minWidth:CGFloat=680
    static let minHeight:CGFloat=374
    static let baseWidth:CGFloat=778
    static func columns(_ width:CGFloat)->Int {max(1,min(4,Int((width+10)/386)))}
    static func step(_ compact:Bool)->CGFloat {compact ? 42:56}
    static func size(_ available:NSSize,_ count:Int,_ compact:Bool)->NSSize {
        let width=min(baseWidth,max(minWidth,available.width-52))
        let n=columns(width-52)
        let rows=max(5,(count+n-1)/n)
        let height=132+CGFloat(rows)*step(compact)
        return NSSize(width:width,height:max(minHeight,min(max(height,424),available.height-72)))
    }
}
struct ControlStyle:ButtonStyle {
    var primary:Bool
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration c:Configuration)->some View {
        c.label.font(.system(size:12,weight:.medium))
            .foregroundStyle(enabled ? (primary ? Color.accentColor : Color.primary) : Color.secondary.opacity(0.58))
            .frame(width:47,height:26)
            .background(RoundedRectangle(cornerRadius:7).fill(enabled && primary ? Color.accentColor.opacity(0.12) : Color.primary.opacity(enabled ? 0.072 : 0.035)))
            .opacity(c.isPressed ? 0.55 : 1).contentShape(Rectangle())
    }
}
struct Row:View {
    @ObservedObject var model:Model
    let item:Item
    let single:Bool
    var live:LiveState? {model.states[item]}
    var working:Bool {model.busy==item}
    var locked:Bool {model.busy != nil || model.cleaning}
    var status:String {
        if working {return model.review != nil ? "扫描中" : model.starting ? "启用中" : "关闭中"}
        return live?.status ?? "检测中"
    }
    var color:Color {live?.front==true ? Color.green : (live?.active==true ? Color.orange : Color.secondary.opacity(0.58))}
    var activityHelp:String {
        guard let live,let usage=live.usage else{return "查看进程和服务"}
        return "\(usage.summary) · \(live.processes.count) 个进程\n\(Usage.note)\n点按查看详情"
    }
    @ViewBuilder var activitySupplement:some View {
        if !single && !model.compact,let usage=live?.usage {
            Text("· "+usage.summary).monospacedDigit().allowsTightening(true).minimumScaleFactor(0.9)
        } else if single,let state=live,!state.processes.isEmpty {
            Text("· \(state.processes.count) 个进程").monospacedDigit()
        }
    }
    var activity:some View {
        let fontSize:CGFloat=(model.compact || single) ? 12:11
        return Button{model.details(item)} label:{
            HStack(spacing:5){
                if working {ProgressView().controlSize(.mini)}
                else {Circle().fill(color).frame(width:7,height:7)}
                Text(status)
                activitySupplement
                Image(systemName:"chevron.right").font(.system(size:8,weight:.medium)).foregroundStyle(.tertiary)
            }.font(.system(size:fontSize)).lineLimit(1).foregroundStyle(.secondary).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(live==nil || working).help(activityHelp)
    }
    var body:some View {
        let size:CGFloat=model.compact ? 29:37
        let inline=single || model.compact
        let active=live?.active==true
        let protected=item.added != nil && live?.onlyProtected==true
        HStack(spacing:0) {
            Image(nsImage:model.icons[item] ?? NSImage()).resizable().interpolation(.high).scaledToFit().frame(width:size,height:size)
            VStack(alignment:.leading,spacing:2) {
                Text(item.title).font(.system(size:model.compact ? 13:14,weight:.semibold)).lineLimit(1).truncationMode(.middle).help(item.title+"\n"+item.desc+"\n"+item.path)
                if !inline {activity.padding(.trailing,5)}
                else if single && !model.compact {Text(item.desc).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)}
            }.padding(.leading,9).frame(maxWidth:.infinity,alignment:.leading)
            if single {
                HStack(spacing:9) {
                    Text("CPU "+(live?.usage?.cpu ?? "—")).frame(width:85,alignment:.leading)
                    Text("内存 "+(live?.usage?.memory ?? "—")).frame(width:109,alignment:.leading)
                }.font(.system(size:11)).monospacedDigit().lineLimit(1).foregroundStyle(.secondary).help(Usage.note)
            }
            if inline {activity.frame(width:single ? 153:78,alignment:.leading)}
            Button(active ? "关闭":"启用"){model.request(item,active ? .stop:.start)}
                .buttonStyle(ControlStyle(primary:!active))
                .disabled(locked || live==nil || (active ? protected : live?.installed != true))
                .help(active ? (protected ? "仅有受保护服务，可在更多操作中打开应用":"退出"+item.title+"并停止相关服务"):"启动服务并打开"+item.title)
                .accessibilityLabel((active ? "关闭":"启用")+item.title)
            Menu{
                if active && live?.installed==true {
                    Button("打开应用"){model.request(item,.start)}
                }
                Button("查看进程和服务"){model.details(item)}
                Button("查看占用端口…"){model.showAppPorts(item)}
                Button("在访达中显示"){model.reveal(item)}
                Divider()
                Button("从列表移除…"){model.remove(item)}
                Divider()
                Button(role:.destructive){model.preview(item)} label:{Label("扫描并卸载…",systemImage:"trash")}
                    .disabled(live?.installed != true || item.added?.isApple==true)
            }label:{Image(systemName:"ellipsis").font(.system(size:14,weight:.medium)).frame(width:24,height:28).contentShape(Rectangle())}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.leading,5)
                .disabled(locked).help("更多操作").accessibilityLabel(item.title+"的更多操作")
        }.padding(.leading,10).padding(.trailing,6).frame(height:Layout.step(model.compact)-4)
         .background(RoundedRectangle(cornerRadius:10).fill(Color(nsColor:.controlBackgroundColor)))
         .overlay(RoundedRectangle(cornerRadius:10).stroke(Color.primary.opacity(0.08),lineWidth:0.7))
    }
}
