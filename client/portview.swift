import AppKit
import SwiftUI

struct PortSheet:View {
    @ObservedObject var model:Model
    @ObservedObject var review:PortReview
    @FocusState private var editing:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:13){
            HStack(spacing:10) {
                Image(systemName:"network").font(.system(size:24)).foregroundStyle(Color.accentColor)
                if let item=review.selected {
                    Text(item.title).font(.system(size:18,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    if !review.working && !review.error {
                        Text("\(review.portCount) 个端口 · \(review.owners.count) 个进程").foregroundStyle(.secondary).fixedSize()
                    }
                    Spacer()
                    Button{review.reload()}label:{Label("重新查询",systemImage:"arrow.clockwise")}.disabled(review.working)
                } else {
                    Text("查询端口").font(.system(size:18,weight:.semibold)).fixedSize()
                    HStack(spacing:6){
                        Image(systemName:"number").font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                        TextField("端口号，例如 8080",text:Binding(get:{review.input},set:{review.edit($0)}))
                            .textFieldStyle(.plain).focused($editing).monospacedDigit()
                            .onSubmit{review.search()}
                        if !review.input.isEmpty {
                            Button{review.edit("");editing=true}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}
                                .buttonStyle(.plain).accessibilityLabel("清空端口号")
                        }
                    }.padding(.horizontal,10).frame(height:31)
                     .background(RoundedRectangle(cornerRadius:8).fill(Color.primary.opacity(0.055)))
                     .overlay(RoundedRectangle(cornerRadius:8).stroke(editing ? Color.accentColor:Color.primary.opacity(0.1),lineWidth:editing ? 1.5:0.8))
                     .disabled(review.working)
                    Button(review.number==0 ? "查询":"重新查询"){review.search()}
                        .buttonStyle(.borderedProminent).disabled(review.working || review.input.isEmpty)
                }
            }
            if !review.note.isEmpty {
                Text(review.note).font(.callout).foregroundStyle(review.error ? Color.orange : Color.secondary)
            }
            Group {
                if review.working {
                    VStack(spacing:12){
                        ProgressView().controlSize(.regular)
                        Text("正在核对本机端口…").foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                } else if review.selected==nil && review.number==0 {
                    VStack(spacing:10) {
                        Image(systemName:"magnifyingglass").font(.system(size:25)).foregroundStyle(.secondary)
                        Text("输入端口号，按回车查看占用的应用和进程").foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                } else if review.owners.isEmpty {
                    VStack(spacing:10){
                        Image(systemName:review.error ? "exclamationmark.triangle":"magnifyingglass").font(.system(size:26)).foregroundStyle(.secondary)
                        Text(review.error ? "未能确认占用情况":review.selected==nil ? "未发现可见的占用进程":"未发现此应用的监听或绑定端口").font(.headline)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    ScrollView {
                        VStack(spacing:0){
                            ForEach(review.owners){ owner in
                                ownerRow(owner)
                                if owner.id != review.owners.last?.id {Divider().padding(.horizontal,14)}
                            }
                        }
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:12))
            Text(review.selected != nil ? "仅查看该应用可见的 TCP 监听和 UDP 绑定端口。全局查询请点主窗口右上角「…」。":"仅列出当前账户可见的 TCP 和 UDP 本地端口。系统及其他账户的进程可能不可见。").font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("结束进程会断开它的所有连接。").foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("完成"){model.portReview=nil;model.refresh()}.keyboardShortcut(.cancelAction).disabled(review.working)
            }
        }.padding(20).frame(width:562,height:384).background(Color(nsColor:.windowBackgroundColor))
        .onAppear {if review.selected==nil {editing=true}}
        .interactiveDismissDisabled()
        .alert(item:$review.pending){ a in
            let identity=a.target.appName.isEmpty || a.target.appName==a.target.processName ? a.target.processName : a.target.name+" · "+a.target.processName
            let who=identity+"（PID "+String(a.target.id.pid)+"）"
            let warning=a.force ? "强制结束不会等待保存，未保存的数据会丢失。":"将请求进程退出。请先保存工作。"
            return Alert(title:Text(a.force ? "强制结束进程？":"结束占用端口的进程？"),
                message:Text(who+"\n"+a.target.summary+"\n\n"+warning+"该进程的其他端口和连接也会受影响。"),
                primaryButton:.destructive(Text(a.title)){review.reload(a)},secondaryButton:.cancel(Text("取消")))
        }
    }
    func ownerRow(_ owner:PortOwner)->some View {
        let force=review.retry.contains(owner.id)
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:4){
                    HStack(spacing:8) {
                        Text(review.selected == nil ? owner.name:owner.processName).font(.system(size:14,weight:.semibold)).lineLimit(1)
                        if review.selected == nil && owner.processName != owner.name {Text(owner.processName).font(.callout).lineLimit(1)}
                        Text("PID "+String(owner.id.pid)).font(.callout).monospacedDigit().textSelection(.enabled).foregroundStyle(.secondary).fixedSize()
                    }
                    Text(owner.id.path).font(.caption).lineLimit(1).truncationMode(.middle).textSelection(.enabled).foregroundStyle(.secondary).help(owner.id.path)
                }.frame(maxWidth:.infinity,alignment:.leading)
                if owner.canStop {
                    Button(force ? "强制结束…":"结束进程…",role:.destructive){
                        review.pending=PortAction(target:owner,force:force)
                    }.foregroundStyle(.red)
                } else {Text("仅查看").font(.callout).foregroundStyle(.secondary)}
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:138),spacing:8)],alignment:.leading,spacing:7) {
                ForEach(owner.entries,id:\.self) { entry in
                    HStack(spacing:8) {
                        Text(String(entry.port)).font(.system(size:14,weight:.semibold,design:.monospaced)).textSelection(.enabled)
                        Spacer(minLength:0)
                        Text(entry.label).font(.system(size:11,weight:.medium)).foregroundStyle(entry.kind==2 ? Color.teal:Color.accentColor)
                    }.padding(.horizontal,10).frame(height:32)
                    .background(RoundedRectangle(cornerRadius:7).fill((entry.kind==2 ? Color.teal:Color.accentColor).opacity(0.08)))
                }
            }
        }.padding(14)
    }
}
