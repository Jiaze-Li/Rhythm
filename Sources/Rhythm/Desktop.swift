import AppKit
import SwiftUI
import WebKit

@MainActor final class Desktop: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var rollover: Timer?
    private var today = Date()

    func start(_ diary: Diary) {
        diary.read(Date())
        let height = min(760, (NSScreen.main?.visibleFrame.height ?? 800) - 52)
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
        w.contentMinSize = NSSize(width:390,height:580)
        w.delegate = self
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
            if let sound = body["sound"] as? Bool {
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
