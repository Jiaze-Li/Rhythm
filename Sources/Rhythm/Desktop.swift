import AppKit
import SwiftUI
import WebKit

@MainActor final class Desktop: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var rollover: Timer?
    private var today = Date()

    private var requestedHeight: CGFloat = 0
    private var resize: Task<Void,Never>?

    static func fittedFrame(_ frame: NSRect, height: CGFloat, screen: NSRect) -> NSRect {
        var result = frame
        result.size.height = min(ceil(height),screen.height)
        result.origin.y = max(screen.minY,min(screen.maxY,frame.maxY) - result.height)
        return result
    }

    private func fit(_ height: CGFloat) {
        requestedHeight = height
        resize?.cancel()
        resize = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(60)) } catch { return }
            guard let w = self?.window, !w.inLiveResize, !w.isMiniaturized,
                  !w.styleMask.contains(.fullScreen), let screen = w.screen else { return }
            let chrome = w.frame.height - w.contentRect(forFrameRect:w.frame).height
            let next = Self.fittedFrame(w.frame,height:max(w.contentMinSize.height,height)+chrome,
                                        screen:screen.visibleFrame.insetBy(dx:0,dy:6))
            guard abs(w.frame.height-next.height) >= 1 else { return }
            w.setFrame(next,display:true)
        }
    }
    func windowDidChangeScreen(_ notification: Notification) { if requestedHeight>0 { fit(requestedHeight) } }
    func windowDidEndLiveResize(_ notification: Notification) { if requestedHeight>0 { fit(requestedHeight) } }
    func windowDidDeminiaturize(_ notification: Notification) { if requestedHeight>0 { fit(requestedHeight) } }
    func windowDidExitFullScreen(_ notification: Notification) { if requestedHeight>0 { fit(requestedHeight) } }

    func addAppMenu(to menu: NSMenu) {
        let app = NSMenu(title:"Rhythm")
        menu.addItem(withTitle:"Rhythm",action:nil,keyEquivalent:"").submenu = app
        app.addItem(withTitle:"关于 Rhythm",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        app.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        app.addItem(withTitle:"隐藏 Rhythm",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(.separator())
        app.addItem(withTitle:"退出 Rhythm",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
    }

    func restoreIfNeeded() {
        guard let w = window else { return }
        if w.isMiniaturized { w.deminiaturize(nil) }
        else if !w.isVisible { w.orderFront(nil) }
    }

    func start(_ diary: Diary) {
        diary.read(Date())
        let height = min(545, (NSScreen.main?.visibleFrame.height ?? 800) - 52)
        let frame = NSRect(x:0,y:0,width:456,height:height)
        let w = NSWindow(contentRect:frame,styleMask:[.titled,.closable,.resizable,.miniaturizable],
                         backing:.buffered,defer:false)
        window = w
        w.isReleasedWhenClosed = false
        w.title = "Rhythm"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.backgroundColor = NSColor(white:0.98,alpha:1)
        w.appearance = NSAppearance(named:.aqua)
        w.contentMinSize = NSSize(width:390,height:430)
        w.delegate = self
        diary.fitDesktop = { [weak self] in self?.fit($0) }
        let host = NSHostingView(rootView:Panel(diary:diary,desktop:true))
        host.sizingOptions = []
        w.contentView = host
        w.setContentSize(frame.size)
        w.center()
        w.setFrameAutosaveName("RhythmDesktop")
        w.orderFront(nil)
        diary.showDesktop = { [weak self] in
            self?.window?.deminiaturize(nil)
            self?.window?.orderFront(nil)
        }
        rollover = Timer.scheduledTimer(withTimeInterval:60,repeats:true) { [weak self,weak diary] _ in
            Task { @MainActor in
                guard let self, let diary, !Week.calendar.isDateInToday(self.today) else { return }
                if Week.calendar.isDate(diary.date,inSameDayAs:self.today) && !diary.needsSave && !diary.navigating && self.window?.isKeyWindow != true {
                    diary.read(Date())
                }
                self.today = Date()
            }
        }
    }
    func windowWillClose(_ notification: Notification) {
        (NSApp.delegate as? Delegate)?.diary.save()
    }
}

// Only the bundled document is loaded. No WK file access or remote navigation.
struct TaskBoard: NSViewRepresentable {
    @ObservedObject var diary: Diary
    let html: String
    @MainActor final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var diary: Diary?
        let revision: UUID
        init(_ diary: Diary) {
            self.diary = diary
            revision = diary.revision
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
            decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard let diary, revision == diary.revision else { return }
            diary.revision = UUID()
        }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let diary, revision == diary.revision,
                  let body = message.body as? [String:Any] else { return }
            if let height = body["height"] as? NSNumber {
                let value = max(128,min(16000,CGFloat(height.doubleValue)))
                if diary.planHeight != value { diary.planHeight = value }
            } else if let sound = body["sound"] as? Bool {
                UserDefaults.standard.set(!sound,forKey:"mute")
            } else if let rows = body["tasks"] as? [Any] {
                do { try diary.receiveTasks(rows) }
                catch { diary.error = error.localizedDescription }
            }
        }
    }
    func makeCoordinator() -> Bridge { Bridge(diary) }
    func makeNSView(context: Context) -> WKWebView {
        makeView(context.coordinator)
    }
    func makeView(_ bridge: Bridge) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(bridge,name:"rhythm")
        let data = (try! JSONEncoder().encode(diary.entry.tasks)).base64EncodedString()
        let sound = !UserDefaults.standard.bool(forKey:"mute")
        let script = """
        window.rhythmInitial={tasks:JSON.parse(new TextDecoder().decode(Uint8Array.from(atob('\(data)'),c=>c.charCodeAt(0)))),sound:\(sound)}
        """
        config.userContentController.addUserScript(WKUserScript(source:script,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        let view = WKWebView(frame:.zero,configuration:config)
        view.navigationDelegate = bridge
        view.loadHTMLString(html,baseURL:nil)
        return view
    }
    func updateNSView(_ view: WKWebView,context: Context) {}
    static func dismantleNSView(_ view: WKWebView,coordinator: Bridge) {
        view.configuration.userContentController.removeScriptMessageHandler(forName:"rhythm")
    }
    static let html: String? = {
        let url = Bundle.main.url(forResource:"Plan",withExtension:"html") ??
            URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Previews/Rhythm-Compare.html")
        return try? String(contentsOf:url,encoding:.utf8)
    }()
}
