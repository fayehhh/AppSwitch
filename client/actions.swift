import Foundation
import AppKit

enum Action { case start,stop }
func scriptFor(_ job:Job,_ start:Bool) -> String {
    if !start {
        return """
        if /bin/launchctl print \(job.target) >/dev/null 2>&1; then
          /bin/launchctl bootout \(job.target) || exit 1
        fi

        """
    }
    return """
    if ! /bin/launchctl print \(job.target) >/dev/null 2>&1; then
      (
        set -e
        test -f \(job.file) || { echo '服务文件不存在 · \(job.label)' >&2; exit 1; }
        test "$(/usr/bin/plutil -extract Label raw \(job.file))" = '\(job.label)' || exit 1
        flags=$(/bin/launchctl print-disabled \(job.domain))
        if printf '%s\\n' "$flags" | /usr/bin/grep -Fq '"\(job.label)" => disabled'; then
          trap '/bin/launchctl disable \(job.target) || exit 1' EXIT
          /bin/launchctl enable \(job.target)
        fi
        /bin/launchctl bootstrap \(job.domain) \(job.file)
      ) || exit 1
    fi

    """
}
func helperStop(_ item:Item) ->String {
    if item == .docker || item == .inode {return ""}
    let paths=item.manualHelpers.map{"'"+$0+"'"}.joined(separator:" ")
    return """
    /bin/sleep 1
    for path in \(paths); do
      for pid in $(/bin/ps -A -o pid=,uid=,comm= | /usr/bin/awk -v want="$path" '$3 == want && ($2 == 0 || $2 == \(getuid())) {print $1}'); do
        actual=$(/bin/ps -p "$pid" -o comm= 2>/dev/null || :)
        if [ "$actual" = "$path" ]; then /bin/kill -TERM "$pid" 2>/dev/null || :; fi
      done
    done

    """
}
func makeAdmin(_ command:String, _ name:String) ->Command {
    let escaped=command.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"").replacingOccurrences(of:"\n",with:"\\n")
    return Command("/usr/bin/osascript",["-e","do shell script \"\(escaped)\" with administrator privileges with prompt \"软件管理需要管理 \(name) 的后台服务。\""])
}
func serviceScripts(_ item:Item,_ action:Action,_ state:LiveState) -> (root:String,user:String) {
    let start=action == .start
    if item == .inode {
        if start && item.manualHelpers.allSatisfy({path in state.processes.contains{$0.path == path}}) {return ("","")}
        return (start ? inodeStart : inodeStop,"")
    }
    var root="",user=""
    let jobs=start ? item.jobs : (item.additionalStop+item.jobs).reversed().map{$0}
    for j in jobs {
        if start == state.loaded.contains(j.label) {continue}
        if start && item == .docker && !FileManager.default.fileExists(atPath:j.file) {continue}
        if j.gui {user+=scriptFor(j,start)} else {root+=scriptFor(j,start)}
    }
    if !start && state.processes.contains(where:{item.manualHelpers.contains($0.path)}) {root+=helperStop(item)}
    return (root,user)
}
func applyServices(_ item:Item,_ action:Action,_ state:LiveState) throws {
    guard item.added==nil else {throw Failure("自定义应用不使用管理员服务。")}
    let scripts=serviceScripts(item,action,state)
    func admin() throws {
        if !scripts.root.isEmpty && managed { try viaHelper(opCode(item,action)); return }
        if !scripts.root.isEmpty { _=try makeAdmin("set -e\n"+scripts.root,item.title).run() }
    }
    func user() throws {
        if !scripts.user.isEmpty { _=try Command("/bin/sh",["-ec",scripts.user]).run() }
    }
    if action == .start { try admin(); try user() }
    else { try user(); try admin() }
}
func quitClient(_ item:Item,_ state:LiveState) throws {
    if item == .docker {
        if state.processes.contains(where:{$0.path.hasPrefix(item.path+"/")}) {
            _=try Command(item.path+"/Contents/Resources/bin/docker",["desktop","stop","--timeout","45"]).run()
        }
        return
    }
    guard state.front else {return}
    let appIDs=state.processes.filter{$0.path == item.exe && $0.uid==getuid()}.map(\.pid)
    DispatchQueue.main.sync {
        for pid in appIDs {
            if let app=NSRunningApplication(processIdentifier:pid),app.bundleIdentifier==item.bundle,app.executableURL?.path==item.exe {
                _=app.terminate()
            }
        }
    }
    for _ in 0..<24 {
        Thread.sleep(forTimeInterval:0.5)
        if try inspect([item])[item]?.front == false {return}
    }
    throw Failure("\(item.title) 仍未退出。请处理客户端的退出提示，或从菜单栏退出后再点「关闭」。未强制结束进程。")
}
func perform(_ item:Item,_ action:Action) throws ->String {
    if let a=item.added {return try runCustom(item,a,action)}
    guard let now=try inspect()[item] else {throw Failure("读取状态失败。")}
    if action == .start {
        guard now.installed,Bundle(path:item.path)?.bundleIdentifier==item.bundle else {throw Failure("找不到匹配的应用，请检查安装位置。")}
        try applyServices(item,.start,now)
        _=try Command("/usr/bin/open",[item.path]).run()
    } else {
        if !now.active { return "\(item.title) 已关闭" }
        try quitClient(item,now)
        guard let next=try inspect()[item] else {throw Failure("无法核对后续状态。")}
        if next.active { try applyServices(item,.stop,next) }
    }
    var settled=0
    for _ in 0..<(item == .docker ? 42 : 22) {
        Thread.sleep(forTimeInterval:0.55)
        guard let current=try inspect()[item] else {continue}
        let ok:Bool
        if action == .start {
            let ready:Bool
            switch item {
            case .inode: ready=item.manualHelpers.allSatisfy { path in current.processes.contains{$0.path == path} }
            case .easy: ready=current.processes.contains{$0.name == "EasyMonitor"} && current.processes.contains{$0.name=="ECAgent"}
            case .sun: ready=current.processes.contains{$0.name == "SunloginClient_Helper"}
            case .aone: ready=current.processes.contains{$0.name == "ctEAO"}
            case .docker: ready=true
            case .custom: throw Failure("请选择普通应用入口。")
            }
            ok=current.front && ready
        } else { ok = !current.active }
        settled = ok ? settled+1 : 0
        if settled>=3 {
            if action == .stop {return "\(item.title) 已关闭，未检测到相关进程或服务"}
            return item == .docker ? "Docker Desktop 已打开，容器引擎可能仍在初始化" : "\(item.title) 已打开，网络连接请在客户端内确认"
        }
    }
    throw Failure(action == .start ? "尚未确认 \(item.title) 的主程序和后台服务均已启动。请检查客户端提示，点击状态查看进程。" : "\(item.title) 仍有进程或服务，未强制结束。点击状态可查看详情。")
}

