import SwiftUI
import AppKit
import UniformTypeIdentifiers

final class Review:ObservableObject,Identifiable {
    let id=UUID()
    let item:Item
    @Published var scan:CleanupScan?
    @Published var selection=Set<String>()
    @Published var error:String?
    @Published var receipt:Receipt?
    @Published var running=false;@Published var confirm=false;@Published var expanded=false
    init(_ i:Item){item=i}
    func accept(_ plan:CleanupScan) {selection=plan.defaults;scan=plan}
}
extension Model {
    func pickRemoval() {
        guard busy==nil,!cleaning else{return}
        let picker=NSOpenPanel()
        picker.title="卸载应用";picker.prompt="扫描"
        picker.message="选择一款应用，先检查进程和相关文件。无需添加到列表。"
        picker.directoryURL=URL(fileURLWithPath:"/Applications",isDirectory:true)
        picker.allowedContentTypes=[.applicationBundle]
        picker.canChooseDirectories=false;picker.canChooseFiles=true;picker.allowsMultipleSelection=false
        guard picker.runModal() == .OK,let url=picker.url else{return}
        do {
            let target=try Item.selected(url)
            preview(items.first{$0.path==target.path && $0.bundle==target.bundle} ?? target)
        } catch {alert("无法扫描",error.localizedDescription)}
    }
    func preview(_ item:Item) {
        guard busy==nil,!cleaning else{return}
        if item.added?.isApple == true {alert("系统应用受保护","可以在「…」里从列表移除。");return}
        icon(item)
        let panel=Review(item)
        sequence+=1;inFlight=false;busy=item;starting=false;review=panel
        DispatchQueue.global(qos:.userInitiated).async{
            let result=Result{ () throws -> CleanupScan in
                var plan=CleanupScan(item)
                try plan.read()
                return plan
            }
            DispatchQueue.main.async {
                guard self.review===panel else{return}
                switch result {
                case .success(let plan):panel.accept(plan)
                case .failure(let problem):panel.error=problem.localizedDescription
                }
            }
        }
    }
    func cancelReview(_ panel:Review) {
        guard review===panel,!panel.running else{return}
        review=nil;busy=nil
        if !items.contains(panel.item){icons[panel.item]=nil}
        if let receipt=panel.receipt {
            failed=false
            if items.contains(panel.item) {removeItems([panel.item],automatic:false)}
            undoList=nil
            if !failed {message=receipt.summary}
        }
        refresh()
    }
    func uninstall(_ panel:Review) {
        guard review===panel,!panel.running,panel.receipt==nil,panel.error==nil,let scan=panel.scan else{return}
        let selected=panel.selection
        panel.running=true
        DispatchQueue.global(qos:.userInitiated).async{
            let result=Result{try scan.execute(selected)}
            DispatchQueue.main.async {
                panel.running=false
                switch result {
                case .success(let receipt):panel.receipt=receipt
                case .failure(let e):panel.error=e.localizedDescription
                }
            }
        }
    }
}
struct RemovalSheet:View {
    @ObservedObject var model:Model
    @ObservedObject var review:Review
    var item:Item {review.item}
    var finished:Bool {review.error != nil || review.receipt != nil}
    var title:String {
        if let report=review.receipt {return report.summary}
        if review.error != nil {return "未完成卸载"}
        return "卸载「"+item.title+"」"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack(spacing:12){
                Image(nsImage:model.icons[item] ?? NSImage()).resizable().frame(width:48,height:48)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.system(size:19,weight:.bold)).lineLimit(1)
                    Text(item.bundle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            if let receipt=review.receipt {
                Text("可在废纸篓中找回已移走的项目。确认数据无误后再清倒。").foregroundStyle(.secondary)
                report(receipt.text)
            } else if let error=review.error {
                report(error)
            } else if review.running {
                progress("正在停止进程、移至废纸篓并复查…","请留意应用的保存提示和系统授权窗口。")
            } else if let scan=review.scan {
                preview(scan)
            } else { progress("正在扫描进程、服务和相关文件…","扫描期间不会退出应用或移动文件。") }
            Divider()
            HStack(spacing:12){
                if let scan=review.scan,!finished && !review.running {
                    Text(summary(scan)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if !review.running {
                    Button(finished ? "完成":"取消"){model.cancelReview(review)}.keyboardShortcut(.cancelAction)
                    if review.scan != nil && !finished {
                        Button("卸载…",role:.destructive){review.confirm=true}.buttonStyle(.borderedProminent).tint(.red)
                    }
                }
            }.controlSize(.large).frame(height:36)
        }.padding(22).frame(width:604,height:524).background(Color(nsColor:.windowBackgroundColor))
        .interactiveDismissDisabled()
        .alert("确认卸载「\(item.title)」？",isPresented:$review.confirm) {
            Button("取消",role:.cancel){}
            Button("移至废纸篓",role:.destructive){model.uninstall(review)}
        } message:{Text(confirmMessage)}
    }
    var confirmMessage:String {
        let sensitive=review.scan?.files.contains{$0.sensitive && review.selection.contains($0.path)} ?? false
        let tip=sensitive ? "\n已勾选可能含个人或共享数据的项目，请确认已备份。":""
        let caution=item == .docker ? "将停止 Docker Desktop 和容器。勾选沙盒数据会一并移走镜像和数据卷。":item.caution
        return caution+"\n将把应用及勾选项目共 \(review.selection.count) 项移至废纸篓。"+tip
    }
    func summary(_ scan:CleanupScan)->String {
        let picked=scan.files.filter{review.selection.contains($0.path)}
        let bytes=picked.compactMap(\.size).reduce(0,+)
        let size=ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)
        return "已选 \(picked.count) / \(scan.files.count) 项"+(bytes>0 ? "   ·   "+(picked.contains{$0.size==nil} ? "已统计 ":"约 ")+size:"")
    }
    func progress(_ note:String,_ sub:String)->some View {
        VStack(spacing:12){
            ProgressView().controlSize(.regular)
            Text(note).font(.headline)
            Text(sub).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    func report(_ message:String)->some View {
        ScrollView {
            Text(message).lineSpacing(4).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding()
        }.background(.background,in:RoundedRectangle(cornerRadius:12))
    }
    func preview(_ scan:CleanupScan)->some View {
        VStack(alignment:.leading,spacing:10) {
            Text("确认后先退出应用，再移至废纸篓。个人数据和同名目录默认保留。").foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment:.leading,spacing:0){
                    DisclosureGroup(isExpanded:$review.expanded){
                        Text(scan.live.details).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.top,6).font(.callout)
                    } label: {
                        Label("\(scan.live.processes.count) 个进程  ·  \(scan.live.loaded.count) 项已加载服务",systemImage:"waveform.path.ecg").font(.headline)
                    }.padding(13)
                    Divider()
                    ForEach(scan.files.sorted{$0.type.rawValue<$1.type.rawValue}){ f in
                        fileRow(f)
                        Divider().padding(.leading,40)
                    }
                    if !scan.notes.isEmpty {
                        Text(scan.notes.joined(separator:"\n")).font(.callout).foregroundStyle(.orange).padding(12).textSelection(.enabled)
                    }
                }
            }.background(.background,in:RoundedRectangle(cornerRadius:12))
            Text("共享容器、钥匙串和系统扩展会保留。系统目录可能需要管理员授权。").font(.caption).foregroundStyle(.secondary)
        }
    }
    func fileRow(_ file:Candidate)->some View {
        HStack(spacing:10){
            Toggle("",isOn:Binding(get:{review.selection.contains(file.path)},set:{on in
                if on {review.selection.insert(file.path)} else {review.selection.remove(file.path)}
            })).toggleStyle(.checkbox).labelsHidden().disabled(file.type == .app).accessibilityLabel(file.name+" "+file.short)
            VStack(alignment:.leading,spacing:3){
                Text(file.name).font(.system(size:13,weight:.medium)).lineLimit(1)
                Text(file.short).lineLimit(1).truncationMode(.middle).font(.system(size:11)).foregroundStyle(.secondary)
            }.help(file.path)
            Spacer()
            if let size=file.size {Text(ByteCountFormatter.string(fromByteCount:size,countStyle:.file)).font(.caption).monospacedDigit().foregroundStyle(.secondary)}
            Button{NSWorkspace.shared.activateFileViewerSelecting([file.url])}label:{Image(systemName:"magnifyingglass")}.buttonStyle(.plain).foregroundStyle(.secondary).help("在访达中显示")
        }.padding(.horizontal,13).padding(.vertical,9)
    }
}
