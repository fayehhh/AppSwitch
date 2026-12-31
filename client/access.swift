import Foundation
import AppKit

let serviceID="local.community.AppSwitch.helper"
let serviceFile="/Library/LaunchDaemons/"+serviceID+".plist"
let helperFile="/Library/PrivilegedHelperTools/"+serviceID
var managed:Bool { FileManager.default.fileExists(atPath:serviceFile) || FileManager.default.fileExists(atPath:helperFile) }

func opCode(_ item:Item,_ action:Action)->Int64 {
    Int64(1+item.slot*2+(action == .start ? 0 : 1))
}
func viaHelper(_ op:Int64) throws {
    let code=requestSwitch(op)
    if code==0 {return}
    let msg:[Int32:String]=[
        -1:"未能连接按需服务。请检查「系统设置 › 通用 › 登录项与扩展」中的后台权限。",
        -2:"按需服务响应超时。请刷新状态，避免重复操作。",
        -3:"当前应用与已授权版本不匹配，请使用已安装的版本。",
        1:"当前账户或应用没有获得此操作的授权。",
        2:"指定服务的配置或程序已更改。请检查软件是否已更新或重新安装。",
        3:"系统未能加载服务。请检查该软件的后台运行权限。",
        4:"服务未能退出。请先在客户端内断开连接，然后刷新重试。",
        5:"未能恢复原自启设置，请在系统设置中核对。",
        6:"iNode 启动或退出未完成，请检查客户端和网络连接。"
    ]
    throw Failure((msg[code] ?? "服务操作失败")+"（\(code)）")
}
extension App {
    @objc func probe(){
        guard model.busy==nil,model.portReview==nil else{return}
        if !managed {model.alert("逐次授权","按需服务未安装。操作系统服务时，Mac 会请求管理员验证。");return}
        DispatchQueue.global(qos:.userInitiated).async {
            let r=Result{try viaHelper(0)}
            DispatchQueue.main.async {
                switch r {
                case .success: self.model.alert("按需服务可用","通信验证已通过。辅助进程会在最后一次操作结束约 12 秒后退出。此检查没有启停任何受管软件。")
                case .failure(let e):self.model.alert("无法连接按需服务",e.localizedDescription)
                }
            }
        }
    }
    @objc func uninstall(){
        guard model.busy==nil,model.portReview==nil else {return}
        guard managed else {model.alert("按需服务未安装","应用目前使用逐次授权。");return}
        let a=NSAlert();a.messageText="移除按需服务？";a.informativeText="仅移除软件管理的辅助程序和服务配置。应用列表和现有状态会保留，今后管理系统服务将恢复逐次授权。"
        a.addButton(withTitle:"取消");a.addButton(withTitle:"移除服务").hasDestructiveAction=true
        guard a.runModal() == .alertSecondButtonReturn else {return}
        let remove="""
        set -e
        if /bin/launchctl print system/local.community.AppSwitch.helper >/dev/null 2>&1; then
            /bin/launchctl bootout system/local.community.AppSwitch.helper
        fi
        /bin/rm -f /Library/LaunchDaemons/local.community.AppSwitch.helper.plist /Library/PrivilegedHelperTools/local.community.AppSwitch.helper
        """
        do {
            _=try makeAdmin(remove,"软件管理").run()
            model.alert("已移除按需服务","后续管理操作会恢复逐次授权。")
            model.refresh()
        } catch {model.alert("未能完成移除",error.localizedDescription)}
    }
}
