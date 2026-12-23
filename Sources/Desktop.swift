import AppKit
import SwiftUI
import Combine

@MainActor final class Desktop: NSObject, NSWindowDelegate {
    let model: Model
    let dash = Dashboard(monitorDevice:true)
    private var window: NSWindow?
    private var subscription: AnyCancellable?
    init(model: Model) {
        self.model = model
        super.init()
        if model.sources.isEmpty && model.profile == nil { dash.beginSetup() }
        subscription = model.$phase.sink { [weak self] phase in
            guard let self else { return }
            self.dash.bind(phase == .on ? self.model.controller : nil)
        }
    }
    func prepareWindow() -> NSWindow {
        if let window { return window }
        let panel = NSWindow(contentRect:NSRect(x:0,y:0,width:1120,height:728),
                             styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        panel.title = "SingBar"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.fullScreenPrimary,.moveToActiveSpace]
        panel.delegate = self
        panel.contentMinSize = NSSize(width:944,height:624)
        panel.contentView = NSHostingView(rootView:MainWindow(model:model,dash:dash))
        panel.setContentSize(NSSize(width:1120,height:728))
        panel.center()
        panel.setFrameAutosaveName("SingBar.Main")
        window = panel
        return panel
    }
    func show() {
        let window = prepareWindow()
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        dash.visible = true
        model.inspect()
    }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        dash.visible = window?.occlusionState.contains(.visible) == true && window?.isMiniaturized != true
    }
    func windowDidMiniaturize(_ notification: Notification) { dash.visible = false }
    func windowDidDeminiaturize(_ notification: Notification) { dash.visible = true }
    func windowWillClose(_ notification: Notification) {
        model.saveWithoutConnecting()
        window?.contentView = nil
        window = nil
        dash.closeWindow()
        if !model.joined { NSApp.setActivationPolicy(.accessory) }
    }
    @objc func showSettings() {
        dash.open(.settings)
        show()
    }
    @objc func showUpdates() {
        show()
        dash.showingUpdates = true
    }
    func installMenu() {
        let menu = NSMenu()
        let app = NSMenuItem()
        menu.addItem(app)
        let items = NSMenu()
        items.addItem(withTitle:"关于 SingBar",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        items.addItem(withTitle:"检查应用更新…",action:#selector(showUpdates),keyEquivalent:"").target = self
        items.addItem(withTitle:"订阅与设置…",action:#selector(showSettings),keyEquivalent:",").target = self
        items.addItem(.separator())
        items.addItem(withTitle:"隐藏 SingBar",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        items.addItem(withTitle:"退出 SingBar",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        app.submenu = items
        let edit = NSMenu(title:"编辑")
        for (name,selector,key) in [("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:name,action:NSSelectorFromString(selector),keyEquivalent:key)
        }
        menu.addItem(withTitle:"编辑",action:nil,keyEquivalent:"").submenu = edit
        let windows = NSMenu(title:"窗口")
        windows.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windows.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        menu.addItem(withTitle:"窗口",action:nil,keyEquivalent:"").submenu = windows
        NSApp.windowsMenu = windows
        NSApp.mainMenu = menu
    }
}
