import AppKit
import SwiftUI
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window:NSWindow!
    var model:Model!
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu=NSMenu(), first=NSMenuItem(), appMenu=NSMenu()
        menu.addItem(first);first.submenu=appMenu
        appMenu.addItem(withTitle:"检查按需服务…",action:#selector(App.probe),keyEquivalent:"").target=self
        appMenu.addItem(withTitle:"移除按需服务…",action:#selector(App.uninstall),keyEquivalent:"").target=self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"隐藏软件管理", action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:"关闭窗口", action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"退出软件管理",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=NSMenuItem(title:"编辑",action:nil,keyEquivalent:""), edits=NSMenu(title:"编辑")
        menu.addItem(edit);edit.submenu=edits
        for (title,action,key) in [("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {edits.addItem(withTitle:title,action:NSSelectorFromString(action),keyEquivalent:key)}
        edits.addItem(.separator())
        edits.addItem(withTitle:"搜索应用",action:#selector(App.focusSearch),keyEquivalent:"f").target=self
        NSApp.mainMenu=menu
        model=Model()
        let panel=NSHostingView(rootView:Panel(model:model))
        let screen=NSScreen.main?.visibleFrame.size ?? NSSize(width:1152,height:768)
        let initial=Layout.size(screen,model.items.count,model.compact)
        panel.sizingOptions=[]
        panel.frame=NSRect(origin:.zero,size:initial)
        window=NSWindow(contentRect:panel.frame,styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title="软件管理"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent=true
        window.isMovableByWindowBackground=true
        window.delegate=self
        window.contentView=panel;window.isReleasedWhenClosed=false
        window.contentMinSize=NSSize(width:Layout.minWidth,height:Layout.minHeight)
        window.center()
        window.isRestorable=false
        model.fitNewItems={ [weak self] in self?.fitNewItems() }
        model.fitHeight={ [weak self] in self?.fitNewItems(exact:true) }
        window.initialFirstResponder=nil
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        model.tick()
    }
    func windowWillStartLiveResize(_ notification:Notification){model.fitNewItems=nil}
    func fitNewItems(exact:Bool=false) {
        guard !window.styleMask.contains(.fullScreen),let screen=(window.screen ?? NSScreen.main)?.visibleFrame else{return}
        let content=window.contentRect(forFrameRect:window.frame).size
        let n=Layout.columns(content.width-52)
        let rows=(model.items.count+n-1)/n
        let h=max(Layout.minHeight,min(screen.height-72,132+CGFloat(rows)*Layout.step(model.compact)))
        guard exact || h>content.height else{return}
        var frame=window.frame
        frame.origin.y=max(screen.minY,frame.minY-(h-content.height))
        frame.size.height+=h-content.height
        window.setFrame(frame,display:true,animate:false)
    }
    @objc func focusSearch(){if model?.review==nil && model?.portReview==nil {model?.focusID=UUID()}}
    func applicationDidBecomeActive(_ note:Notification){model?.refresh()}
    func windowShouldClose(_ sender:NSWindow)->Bool {model.busy==nil && model.portReview==nil}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if model?.busy != nil || model?.portReview?.working==true {NSSound.beep();return .terminateCancel}
        return .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool { true }
}
if CommandLine.arguments == [CommandLine.arguments[0],"--check-helper"] {
    do { try viaHelper(0);print("APP_SWITCH_HELPER_OK");exit(0) }
    catch { print(error.localizedDescription);exit(2) }
}
let app=NSApplication.shared
let delegate=App()
app.delegate=delegate
app.setActivationPolicy(.regular)
app.run()

