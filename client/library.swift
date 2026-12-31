import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Model {
    var items:[Item] {custom+Item.allCases.filter{!hidden.contains($0.bundle)}}
    var visibleItems:[Item] {
        let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches=items.filter { i in
            if busy==i || scope == .all {return true}
            guard let state=states[i] else { return false }
            return scope == .active ? state.active : state.installed && !state.active
        }.filter{q.isEmpty ||  $0.title.localizedCaseInsensitiveContains(q) || $0.bundle.localizedCaseInsensitiveContains(q) || $0.desc.localizedCaseInsensitiveContains(q) || ($0.path as NSString).lastPathComponent.localizedCaseInsensitiveContains(q) }
        if alphabetic {return matches.sorted{$0.title.localizedStandardCompare($1.title) == .orderedAscending}}
        return matches
    }
    func icon(_ i:Item) {
        let img=NSWorkspace.shared.icon(forFile:i.path)
        img.size=NSSize(width:52,height:52);icons[i]=img
    }
    func pick() {
        guard busy==nil,!cleaning else{return}
        let picker=NSOpenPanel()
        picker.title="添加应用";picker.prompt="添加";picker.message="选择一个或多个已安装的应用，按住 ⌘ 键可多选。"
        picker.directoryURL=URL(fileURLWithPath:"/Applications",isDirectory:true)
        picker.allowedContentTypes=[.applicationBundle]
        picker.canChooseDirectories=false;picker.canChooseFiles=true;picker.treatsFilePackagesAsDirectories=false
        picker.allowsMultipleSelection=true;picker.resolvesAliases=true
        if picker.runModal() == .OK {add(picker.urls)}
    }
    func add(_ files:[URL],quiet:Bool=false) {
        guard !files.isEmpty,busy==nil,!cleaning else{return}
        var fresh=[Item](),skipped=[String]()
        for url in files {
            do {
                let a=try Item.selected(url)
                if (items+fresh).contains(where:{$0.path==a.path || $0.bundle.lowercased()==a.bundle.lowercased()}) {
                    skipped.append(a.title+" 已在列表中。");continue
                }
                fresh.append(a)
            } catch {skipped.append(url.lastPathComponent+"  "+error.localizedDescription)}
        }
        if !fresh.isEmpty {
            let updated=fresh.filter{$0.added != nil}+custom
            let excluded=hidden.subtracting(fresh.map(\.bundle))
            do {
                try persist(updated,excluded)
                undoList=nil;hidden=excluded
                fresh.forEach{ icon($0) }
                sequence+=1;inFlight=false;custom=updated;query="";scope = .all;scrollTarget=fresh[0].id;scrollID=UUID()
                fitNewItems?()
                failed=false;message=fresh.count==1 ? "已添加 "+fresh[0].title : "已添加 \(fresh.count) 款应用"
                refresh()
            } catch {report("保存列表失败。"+error.localizedDescription);return}
        }
        if !skipped.isEmpty && !quiet {alert("部分应用未添加",skipped.prefix(8).joined(separator:"\n"))}
    }
    func remove(_ i:Item,quiet:Bool=false) {
        guard items.contains(i),busy==nil,!cleaning else{return}
        if !quiet {
            let panel=NSAlert();panel.icon=icons[i];panel.messageText="从列表移除「\(i.title)」？"
            panel.informativeText="仅移除列表记录，不卸载、不关闭应用，也不更改自启设置。以后可以用「添加应用」重新加入。"
            panel.addButton(withTitle:"取消");panel.addButton(withTitle:"移除")
            guard panel.runModal() == .alertSecondButtonReturn else{return}
        }
        removeItems([i],automatic:false)
    }
    func persist(_ updated:[Item],_ excluded:Set<String>) throws {
        guard storeReadable else { throw Failure("应用列表无法读取，已保留原文件。") }
        try store.save(updated,hidden:excluded)
    }
    func removeItems(_ removed:[Item],automatic:Bool) {
        guard !removed.isEmpty,busy==nil else{return}
        let gone=Set(removed)
        let updated=custom.filter{!gone.contains($0)}
        let excluded=hidden.union(removed.filter{$0.added==nil}.map(\.bundle))
        do {
            try persist(updated,excluded)
            undoList=(custom,hidden)
            sequence+=1;inFlight=false;custom=updated;hidden=excluded
            for i in removed {states[i]=nil;icons[i]=nil}
            let label=removed.count==1 ? removed[0].title : "\(removed.count) 款应用"
            failed=false;message=automatic ? "刷新已移除 "+label : "已从列表移除 "+label
            if visibleItems.isEmpty {query=""}
            if !automatic {refresh()}
        } catch {report("无法移除记录。"+error.localizedDescription)}
    }
    func undoRemoval() {
        guard let old=undoList,busy==nil,!cleaning else{return}
        do {
            try persist(old.list,old.hidden)
            let previous=Set(items)
            sequence+=1;inFlight=false;custom=old.list;hidden=old.hidden;undoList=nil
            let back=items.filter{!previous.contains($0)}
            back.forEach{icon($0)}
            failed=false;query="";scope = .all;message="已恢复列表记录"
            scrollTarget=back.first?.id ?? "first";scrollID=UUID()
            refresh()
        } catch { report("无法恢复列表。"+error.localizedDescription) }
    }
    func reveal(_ i:Item){NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:i.path)])}
    func help(){
        alert("管理应用","应用启动时默认使用单列、标准行距，按原列表顺序显示全部应用。拖动窗口边缘可调整列数和高度。点右上角「…」可让窗口适应列表高度。用 ⌘F 搜索，点「名称」按名称排序，点「紧凑」缩小行距。「有活动」包含仅在后台工作的应用和已加载的服务。\n\n点「添加应用」可多选，也可以把 .app 拖进列表。点状态查看进程详情。CPU 以一个核心为 100%，内存为进程常驻内存估算，可能包含共享部分。所有应用均可通过行尾「…」从列表移除。重新添加预设应用时会恢复其专用功能。\n\n点「刷新」或按 ⌘R，会清理原安装路径已不存在的本地应用记录。可以点「撤销」恢复。日常状态更新不会自动移除记录。\n\n应用有活动时显示「关闭」，无活动时显示「启用」。有活动时也可以从「…」打开应用。在行尾「…」选择「查看占用端口」，可以查看该应用的 TCP 监听和 UDP 绑定端口。点右上角「…」选择「查询端口」，输入端口号按回车，可查询所有可见本地进程，包括 TCP 连接。结束进程将影响该进程使用的所有端口。\n\n「启用」打开应用及其自带的辅助程序。「关闭」先请求退出，再检查剩余进程。请先保存工作。独立的系统服务和不确定归属的进程不会被强制关闭。\n\n点击每款应用末尾的「…」再选「扫描并卸载」。列表外的软件可从窗口右上角「…」选择卸载。先核对进程、服务、文件路径和勾选范围，再确认移至废纸篓。涉及驱动或系统扩展时请优先使用厂商卸载工具。\n\n按需授权仅供五款预设应用使用。自定义应用使用当前账户权限。网络认证请在各自客户端内完成。")
    }
}

struct LibraryList:View {
    @ObservedObject var model:Model
    var empty:some View {
        VStack(spacing:10) {
            Image(systemName:model.items.isEmpty ? "square.stack.3d.up" : "magnifyingglass").font(.system(size:25)).foregroundStyle(.secondary)
            Text(model.items.isEmpty ? "将应用拖到这里" : "没有符合条件的应用").font(.headline)
            if model.items.isEmpty { Button("添加应用…"){model.pick()} }
            else { Button("查看全部"){model.query="";model.scope = .all} }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    var body:some View {
        let visible=model.visibleItems
        GeometryReader { proxy in
            let count=Layout.columns(proxy.size.width-16)
            let cols=Array(repeating:GridItem(.flexible(minimum:0),spacing:10),count:count)
            if visible.isEmpty {empty}
            else {
                ScrollViewReader { reader in
                    ScrollView(.vertical){
                        LazyVGrid(columns:cols,spacing:4){
                            ForEach(visible) {item in
                                Row(model:model,item:item,single:count==1).id(item.id)
                            }
                        }.padding(.vertical,2).padding(.horizontal,1)
                    }
                    .onChange(of:model.scrollID){_,_ in reader.scrollTo(model.scrollTarget,anchor:.top)}
                    .onChange(of:visible.first?.id){_,id in if let id {reader.scrollTo(id,anchor:.top)}}
                    .onChange(of:model.query){_,_ in if let first=visible.first {reader.scrollTo(first.id,anchor:.top)}}
                    .onChange(of:model.scope){_,_ in if let first=visible.first {reader.scrollTo(first.id,anchor:.top)}}
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius:11).stroke(Color.accentColor,lineWidth:model.over ? 2:0).allowsHitTesting(false))
        .dropDestination(for:URL.self){urls,_ in
            guard model.busy==nil,urls.contains(where:{$0.isFileURL}) else{return false}
            model.add(urls);return true
        } isTargeted:{model.over=$0}
    }
}
struct ToolsBar:View {
    @ObservedObject var model:Model
    @FocusState private var search:Bool
    var body:some View {
        let all=model.items
        let count=all.filter{model.states[$0]?.active==true}.count
        let idle=all.filter{model.states[$0]?.installed==true && model.states[$0]?.active==false}.count
        HStack(spacing:10) {
            HStack(spacing:6) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索应用",text:$model.query).textFieldStyle(.plain).focused($search)
                    .onChange(of:model.focusID){_,_ in search=true}
                    .onExitCommand{model.query="";search=false}
                if !model.query.isEmpty {
                    Text("\(model.visibleItems.count) 款").foregroundStyle(.secondary).font(.caption)
                    Button{model.query=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}.buttonStyle(.plain)
                } else if !search {Text("⌘F").font(.caption).foregroundStyle(.secondary)}
            }.padding(.horizontal,10).frame(height:29)
                .background(RoundedRectangle(cornerRadius:8).fill(Color.primary.opacity(0.055)))
                .overlay(RoundedRectangle(cornerRadius:8).stroke(search ? Color.accentColor : Color.primary.opacity(0.08),lineWidth:search ? 1.5:0.75))
            Picker("筛选应用",selection:$model.scope){
                Text("全部 \(all.count)").tag(ListScope.all)
                Text("有活动 \(count)").tag(ListScope.active)
                Text("已关闭 \(idle)").tag(ListScope.idle)
            }.labelsHidden().pickerStyle(.segmented).frame(width:254)
             .help("有活动包括主程序、后台进程和已加载的服务")
            Button{model.alphabetic.toggle()} label:{
                Label("名称",systemImage:"arrow.up.arrow.down").font(.system(size:12,weight:.medium)).frame(width:64,height:28)
            }.buttonStyle(.plain).foregroundStyle(model.alphabetic ? Color.accentColor : Color.secondary)
                .background(RoundedRectangle(cornerRadius:7).fill(model.alphabetic ? Color.accentColor.opacity(0.12):Color.primary.opacity(0.06)))
                .help(model.alphabetic ? "恢复添加顺序":"按应用名称排序").accessibilityLabel("按名称排序")
            Button{model.compact.toggle()} label:{
                Label(model.compact ? "标准":"紧凑",systemImage:model.compact ? "rectangle.expand.vertical":"rectangle.compress.vertical")
                    .font(.system(size:12,weight:.medium)).frame(width:64,height:28)
            }.buttonStyle(.plain).foregroundStyle(.secondary)
                .background(RoundedRectangle(cornerRadius:7).fill(Color.primary.opacity(0.06)))
                .help(model.compact ? "显示标准行距和进程数":"缩小行距，显示更多应用")
        }.frame(height:32)
    }
}
struct Panel:View {
    @ObservedObject var model:Model
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            HStack(spacing:10){
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:37,height:37)
                Text("软件管理").font(.system(size:19,weight:.bold))
                if let usage=Usage(model.items.flatMap{model.states[$0]?.processes ?? []}) {
                    ViewThatFits(in:.horizontal){
                        Text("列表合计   CPU "+usage.cpu+"   ·   内存 "+usage.memory).fixedSize()
                        Text(usage.summary).fixedSize()
                        Color.clear.frame(width:0,height:0)
                    }.font(.system(size:12)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).help(Usage.note)
                }
                Spacer(minLength:3)
                Group{
                    Button{model.pick()}label:{Label("添加应用",systemImage:"plus")}.buttonStyle(.borderedProminent).keyboardShortcut("o",modifiers:.command)
                    Button{model.refresh(prune:true)}label:{Label(model.cleaning ? "刷新中":"刷新",systemImage:"arrow.clockwise")}
                        .keyboardShortcut("r",modifiers:.command).help("更新状态并移除已卸载的本地应用（⌘R）")
                }.controlSize(.regular).disabled(model.busy != nil || model.cleaning)
                Menu {
                    Button{model.openPortSearch()} label:{Label("查询端口…",systemImage:"network")}
                        .disabled(model.busy != nil || model.cleaning)
                    Divider()
                    Button{model.fitHeight?()} label:{Label("适应列表高度",systemImage:"arrow.up.and.down")}
                    Button{model.help()} label:{Label("使用说明",systemImage:"questionmark.circle")}
                    Divider()
                    Button{model.pickRemoval()} label:{Label("选择应用并卸载…",systemImage:"trash")}
                        .disabled(model.busy != nil || model.cleaning)
                } label:{Image(systemName:"ellipsis.circle").font(.system(size:17)).frame(width:25,height:26)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多操作").accessibilityLabel("更多操作")
            }.frame(height:38).padding(.bottom,8)
            ToolsBar(model:model).padding(.bottom,9)
            LibraryList(model:model)
            HStack(spacing:6){
                if model.failed {
                    Button{model.alert("操作详情",model.problem)}label:{Label(model.message,systemImage:"exclamationmark.triangle.fill")}.buttonStyle(.plain).foregroundStyle(.orange)
                }else{
                    Image(systemName:model.message.isEmpty ? "info.circle" : (model.busy == nil ? "checkmark.circle" : "clock"))
                    Text(model.message.isEmpty ? "点状态查看进程，点行尾「…」查看占用端口" : model.message).lineLimit(1).help(model.message)
                }
                if model.undoList != nil {
                    Button("撤销"){model.undoRemoval()}.buttonStyle(.link).disabled(model.cleaning || model.busy != nil).keyboardShortcut("z",modifiers:.command)
                }
                Spacer()
                if model.message.isEmpty {
                    Label(managed ? "按需授权" : "逐次授权",systemImage:managed ? "checkmark.shield" : "lock").help("管理五款预设应用的系统服务")
                    Divider().frame(height:11)
                }
                if !model.last.isEmpty {Text("更新于 "+model.last).monospacedDigit()}
            }.font(.system(size:11)).foregroundStyle(.secondary).frame(height:16).padding(.top,8).padding(.horizontal,3)
        }.padding(.horizontal,18).padding(.top,7).padding(.bottom,10)
         .frame(minWidth:Layout.minWidth,maxWidth:.infinity,minHeight:Layout.minHeight,maxHeight:.infinity)
         .background(Color(nsColor:.windowBackgroundColor))
         .sheet(item:$model.portReview){review in PortSheet(model:model,review:review)}
         .sheet(item:$model.review){review in RemovalSheet(model:model,review:review)}
    }
}
