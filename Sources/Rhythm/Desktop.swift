import AppKit
import SwiftUI
import WebKit

final class CardWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// The card reports the current bounds of its controls in CSS points. Only
// positive space outside those bounds participates in the native window drag.
final class CardDragSurface: NSView {
    private var controls: [NSRect] = []
    private var viewport = NSSize.zero
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        // Blank space intercepts the click before WebKit can end text editing.
        if let web = superview as? WKWebView {
            window?.makeFirstResponder(web)
            web.evaluateJavaScript("if (!document.querySelector('dialog[open]')) document.activeElement?.blur()")
        }
        window?.performDrag(with:event)
    }

    func update(_ rects: [[Double]], width: Double, height: Double) {
        viewport = NSSize(width:width,height:height)
        controls = rects.compactMap { r in
            guard r.count == 4 else { return nil }
            return NSRect(x:r[0],y:r[1],width:r[2],height:r[3])
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let parent = superview, !controls.isEmpty,
              abs(bounds.width-viewport.width)<1, abs(bounds.height-viewport.height)<1 else { return nil }
        let p = convert(point,from:parent)
        guard bounds.contains(p), !controls.contains(where:{ $0.contains(p) }) else { return nil }
        return self
    }
}

@MainActor final class Desktop: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var diary: Diary?
    static let desktopLevel = NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.desktopIconWindow))+1)
    private var returnToDesktop: Task<Void,Never>?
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
        app.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        app.addItem(withTitle:"退出 Rhythm",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
    }

    private func applyLayer() {
        returnToDesktop?.cancel()
        returnToDesktop = nil
        guard let w = window, let diary else { return }
        w.level = diary.onDesktop ? Self.desktopLevel : .normal
        w.collectionBehavior = diary.onDesktop ? [.canJoinAllSpaces,.stationary,.ignoresCycle] : [.moveToActiveSpace]
    }
    func windowDidBecomeKey(_ notification: Notification) {
        returnToDesktop?.cancel()
        returnToDesktop = nil
    }
    func windowDidResignKey(_ notification: Notification) { applyLayer() }
    func applicationInactive() {
        if returnToDesktop == nil { applyLayer() }
    }

    // isVisible also describes a completely covered window. A single temporary
    // level change reveals the card without activating the app or forcing key focus.
    func prepareReveal() {
        guard let w = window, diary?.onDesktop == true else { return }
        w.level = .floating
        guard !w.isKeyWindow, returnToDesktop == nil else { return }
        returnToDesktop = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(15)) } catch { return }
            self?.finishReveal()
        }
    }

    func finishReveal() {
        guard window?.isKeyWindow == false else { return }
        applyLayer()
    }

    func reveal() {
        guard let w = window else { return }
        prepareReveal()
        w.orderFront(nil)
    }

    // Constructing a card and showing it are separate so tests never need to order a window.
    func makeCard(_ diary: Diary) -> CardWindow {
        self.diary = diary
        let frame = NSRect(x:0,y:0,width:356,height:222)
        let w = CardWindow(contentRect:frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window = w
        w.isReleasedWhenClosed = false
        w.title = "Rhythm"
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.appearance = NSAppearance(named:.aqua)
        w.contentMinSize = NSSize(width:356,height:210)
        w.delegate = self
        applyLayer()
        diary.fitDesktop = { [weak self] in self?.fit($0) }
        let host = NSHostingView(rootView:DesktopCard(diary:diary))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.cornerRadius = 18
        host.layer?.masksToBounds = true
        w.contentView = host
        w.setContentSize(frame.size)
        return w
    }

    func start(_ diary: Diary) {
        diary.read(Date())
        diary.calendarPlan.start(diary)
        let w = makeCard(diary)
        diary.monitorWeek { [weak diary,weak w] in w?.isKeyWindow == true && diary?.typing == true }
        w.center()
        w.setFrameAutosaveName("RhythmCardPosition")
        w.setContentSize(NSSize(width:356,height:w.frame.height))
        reveal()
        diary.showDesktop = { [weak self] in
            (NSApp.delegate as? Delegate)?.popover.performClose(nil)
            self?.reveal()
        }
        diary.toggleLayer = { [weak self, weak diary] in
            guard let diary else { return }
            diary.onDesktop.toggle()
            UserDefaults.standard.set(diary.onDesktop,forKey:"onDesktop")
            self?.applyLayer()
            self?.window?.orderFront(nil)
        }
        rollover = Timer.scheduledTimer(withTimeInterval:60,repeats:true) { [weak self,weak diary] _ in
            Task { @MainActor in
                diary?.calendarPlan.tick()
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
        weak var dragSurface: CardDragSurface?
        var revision: UUID
        var ready = false
        init(_ diary: Diary) {
            self.diary = diary
            revision = diary.revision
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
            decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            if let diary { TaskBoard(diary:diary,html:"").updateView(webView,bridge:self) }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard let diary, revision == diary.revision else { return }
            diary.revision = UUID()
            diary.webIdentity = UUID()
        }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let diary, revision == diary.revision,
                  let body = message.body as? [String:Any], body["revision"] as? String == revision.uuidString else { return }
            if let action = body["action"] as? String {
                switch action {
                case "layout":
                    if let rects = body["controls"] as? [[Double]],
                       let width = body["width"] as? Double, let height = body["height"] as? Double {
                        dragSurface?.update(rects,width:width,height:height)
                    }
                case "day":
                    guard let date = body["date"] as? String else { return }
                    let format = DateFormatter()
                    format.locale = Locale(identifier:"en_US_POSIX")
                    format.dateFormat = "yyyy-MM-dd"
                    if let target = format.date(from:date) { diary.navigate(target) }
                case "type":
                    if let day = body["day"] as? Int, let type = body["type"] as? String {
                        diary.setType(type == "Sup" ? "Supportive" : type,day:day)
                    }
                case "note":
                    if let text = body["text"] as? String { diary.entry.actual = text }
                case "draft":
                    if let text = body["text"] as? String, let kind = body["kind"] as? String,
                       ["Core","Sup"].contains(kind) {
                        diary.drafts[diary.week.iso(diary.index)] = (text,kind)
                    }
                case "save": diary.save()
                case "obsidian": Task { await diary.openObsidian() }
                case "typing": diary.typing = body["active"] as? Bool ?? false
                case "calendar": diary.calendarPlan.toggle()
                case "manualStar":
                    diary.manualStar = (body["id"] as? String).flatMap(UUID.init(uuidString:))
                case "chooseFocus":
                    guard let web = message.webView else { return }
                    let tasks = diary.entry.tasks
                    Task { [weak web, weak diary, revision] in
                        let selected = await FocusPicker.pick(tasks,book:diary?.book ?? PreferenceBook())
                        guard diary?.revision == revision else { return }
                        web?.callAsyncJavaScript("window.receiveFocus(id)",
                            arguments:["id":selected?.uuidString ?? ""],in:nil,in:.page,completionHandler:nil)
                    }
                case "focus":
                    if let text = body["text"] as? String {
                        diary.manualFocus = body["manual"] as? Bool == true ? text : nil
                        diary.entry.focus = text
                    }
                default: break
                }
            } else if let height = body["height"] as? NSNumber {
                let value = max(210,min(16000,CGFloat(height.doubleValue)))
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
    private func pageInfo() -> [String:Any] {
        let date = diary.week.iso(diary.index)
        let draft = diary.drafts[date]
        return [
            "revision":diary.revision.uuidString,
            "date":date, "types":diary.weekTypes, "note":diary.entry.actual,
            "canPick":FocusPicker.available,
            "aliases":diary.book.aliases,
            "calendar":diary.calendarInfo,"focuses":diary.snapshot?.note.entries.map(\.focus) ?? [],
            "focus":diary.entry.focus, "status":diary.entry.status,
            "supported":diary.snapshot?.note.plans[diary.index].supported == true,
            "draft":draft?.text ?? "", "kind":draft?.kind ?? "Core",
            "sound":!UserDefaults.standard.bool(forKey:"mute"),
            "tasks":try! JSONSerialization.jsonObject(with:JSONEncoder().encode(diary.entry.tasks))
        ]
    }
    func makeView(_ bridge: Bridge) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(bridge,name:"rhythm")
        let data = try! JSONSerialization.data(withJSONObject:pageInfo()).base64EncodedString()
        let script = """
        window.rhythmInitial=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob('\(data)'),c=>c.charCodeAt(0))))
        """
        config.userContentController.addUserScript(WKUserScript(source:script,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        let view = WKWebView(frame:.zero,configuration:config)
        let surface = CardDragSurface(frame:view.bounds)
        surface.autoresizingMask = [.width,.height]
        view.addSubview(surface,positioned:.above,relativeTo:nil)
        bridge.dragSurface = surface
        view.navigationDelegate = bridge
        view.loadHTMLString(html,baseURL:nil)
        return view
    }
    func updateNSView(_ view: WKWebView,context: Context) {
        updateView(view,bridge:context.coordinator)
    }
    func updateView(_ view: WKWebView,bridge: Bridge) {
        guard bridge.ready else { return }
        if bridge.revision != diary.revision {
            let revision = diary.revision
            bridge.revision = revision
            view.callAsyncJavaScript("window.rhythmPage(info)",arguments:["info":pageInfo()],in:nil,in:.page) { [weak diary] result in
                if case .failure = result, diary?.revision == revision { diary?.webIdentity = UUID() }
            }
        }
        let status = diary.error.isEmpty ? (diary.needsSave ? "正在保存…" : "自动保存") : "未保存"
        view.callAsyncJavaScript("window.rhythmStatus?.(state,problem,calendarInfo)",
            arguments:["state":status,"problem":[diary.error,diary.syncNotice,diary.openNotice].first { !$0.isEmpty } ?? "","calendarInfo":diary.calendarInfo],
            in:nil,in:.page,completionHandler:nil)
    }
    static func dismantleNSView(_ view: WKWebView,coordinator: Bridge) {
        view.configuration.userContentController.removeScriptMessageHandler(forName:"rhythm")
    }
    static let html: String? = {
        let url = Bundle.main.url(forResource:"Plan",withExtension:"html") ??
            URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Previews/Rhythm-Interactive.html")
        return try? String(contentsOf:url,encoding:.utf8)
    }()
}
