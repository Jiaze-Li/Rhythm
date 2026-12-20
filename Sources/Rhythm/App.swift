import AppKit
import OSLog
import SwiftUI

@MainActor final class Diary: ObservableObject {
    private let store: Store
    @Published var snapshot: Snapshot?
    @Published var date = Date()
    @Published var entry = Entry()
    @Published var error = ""
    @Published var saved = false
    @Published var confirm = false
    @Published var pending: Date?
    var index: Int { (Week.calendar.component(.weekday,from:date)+5)%7 }
    var week: Week { Week(date) }
    var dirty: Bool { snapshot.map { $0.note.entries[index] != entry } ?? false }
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        store = Store(root:home.appendingPathComponent("Downloads/PhD/01 Daily"),
                      backups:home.appendingPathComponent("Library/Application Support/Rhythm/Backups"))
    }
    func read(_ target: Date) {
        date = target
        error = ""
        saved = false
        do {
            let value = try store.load(week)
            snapshot = value
            entry = value.note.entries[index]
        } catch {
            snapshot = nil
            entry = Entry()
            self.error = error.localizedDescription
        }
    }
    func navigate(_ target: Date?) {
        if dirty { pending = target; confirm = true }
        else { proceed(target) }
    }
    func proceed(_ target: Date?) {
        if let target { read(target) } else { NSApp.terminate(nil) }
    }
    func save() {
        guard dirty, let base = snapshot else { return }
        do {
            snapshot = try store.save(base,day:index,entry:entry)
            saved = true
            error = ""
        } catch { self.error = error.localizedDescription }
    }
}

struct Panel: View {
    @ObservedObject var diary: Diary
    let accent = Color(red:0.86,green:0.32,blue:0.15)
    let names = Array("一二三四五六日")
    var title: String {
        let c = Week.calendar.dateComponents([.month,.day],from:diary.date)
        return "\(c.month!) 月 \(c.day!) 日 · 周\(names[diary.index])"
    }
    var strip: some View {
        HStack(spacing:5) {
            ForEach(0..<7,id: \.self) { i in
                let day = diary.week.day(i)
                let selected = i == diary.index
                let logged = diary.snapshot?.note.entries[i].recorded == true
                Button { diary.navigate(day) } label: {
                    VStack(spacing:5) {
                        Text(String(names[i])).font(.caption).opacity(0.8)
                        Text(String(Week.calendar.component(.day,from:day))).font(.system(size:16,weight:.semibold))
                        Circle().fill(logged ? (selected ? Color.white : accent) : Color.secondary.opacity(0.26)).frame(width:5,height:5)
                    }
                    .frame(maxWidth:.infinity).padding(.vertical,7)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .background(selected ? accent : Color.clear,in:RoundedRectangle(cornerRadius:12))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(diary.week.iso(i))
            }
        }
    }
    func field(_ label: String,_ icon: String,_ hint: String,_ text: Binding<String>) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Label(label,systemImage:icon).font(.system(size:13,weight:.semibold))
            TextField(hint,text:text).textFieldStyle(.plain).font(.system(size:15))
                .padding(11).background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(Color.secondary.opacity(0.15)))
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Image(systemName:"waveform.path.ecg").foregroundStyle(accent)
                Text("Rhythm").font(.system(size:18,weight:.bold,design:.rounded))
                Spacer()
                Button("今天") { diary.navigate(Date()) }.controlSize(.small)
                Menu {
                    Button("重新读取周记") { diary.navigate(diary.date) }
                    Button("在访达中显示周记") {
                        if let url = diary.snapshot?.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }.disabled(diary.snapshot?.original == nil)
                    Divider()
                    Button("退出 Rhythm") { diary.navigate(nil) }
                } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
            }
            Divider()
            HStack {
                Text(title).font(.title3.bold())
                Spacer()
                Button { diary.navigate(diary.week.day(diary.index-7)) } label: { Image(systemName:"chevron.left") }
                Text(String(diary.week.id.suffix(3))).monospacedDigit().foregroundStyle(.secondary)
                Button { diary.navigate(diary.week.day(diary.index+7)) } label: { Image(systemName:"chevron.right") }
            }.buttonStyle(.plain)
            strip
            if diary.snapshot != nil {
                HStack(spacing:5) {
                    ForEach(["Core","Supportive","Rest"],id:\.self) { type in
                        let on = diary.entry.type == type
                        Button { diary.entry.type = on ? "" : type } label: {
                            HStack(spacing:6) {
                                Circle().fill(type == "Core" ? accent : type == "Rest" ? Color.indigo : Color.teal).frame(width:7,height:7)
                                Text(type).fontWeight(on ? .semibold : .regular)
                            }.frame(maxWidth:.infinity).padding(.vertical,7)
                            .background(on ? Color(nsColor:.textBackgroundColor) : .clear,in:RoundedRectangle(cornerRadius:8))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(3).background(Color.secondary.opacity(0.11),in:RoundedRectangle(cornerRadius:10))
                field("计划","scope",diary.entry.type == "Rest" ? "今天想怎么休息？" : "今天做到哪一步就够了？",$diary.entry.focus)
                field("实际记录","pencil.line","实际做了什么？有变化也可以记下来",$diary.entry.actual)
                field("随手记","leaf","状态、感受，选填",$diary.entry.status)
            }
            if !diary.error.isEmpty {
                Text(diary.error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
                Button("重新读取") { diary.navigate(diary.date) }
            }
            if let base = diary.snapshot {
                Divider()
                HStack {
                    Text(base.original == nil ? "保存时新建本周周记" : diary.dirty ? "草稿尚未保存" : diary.saved ? "✓ 已写入周记" : base.url.deletingPathExtension().lastPathComponent)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button("保存到周记  ⌘S") { diary.save() }
                        .buttonStyle(.borderedProminent).tint(accent).controlSize(.large)
                        .keyboardShortcut("s",modifiers:.command).disabled(!diary.dirty)
                }
            }
        }.padding(20).frame(width:384)
        .alert("有未保存的记录",isPresented:$diary.confirm) {
            Button("保存并继续") { diary.save(); if !diary.dirty { diary.proceed(diary.pending) } }
            Button("放弃草稿",role:.destructive) { diary.proceed(diary.pending) }
            Button("取消",role:.cancel) {}
        }
    }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "local.rhythm.daily", category: "panel")
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    let popover = NSPopover()
    let diary = Diary()
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let edit = NSMenu(title:"编辑")
        menu.addItem(withTitle:"编辑",action:nil,keyEquivalent:"").submenu = edit
        edit.addItem(withTitle:"撤销",action:Selector(("undo:")),keyEquivalent:"z")
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"复制",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        NSApp.mainMenu = menu
        guard let button = item.button else { return }
        button.image = NSImage(systemSymbolName:"waveform.path.ecg",accessibilityDescription:"Rhythm")
        button.toolTip = "Rhythm · 每周节奏"
        button.target = self
        button.action = #selector(toggle)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView:Panel(diary:diary))
    }
    @objc func toggle() {
        if popover.isShown {
            log.notice("Menu bar close")
            popover.performClose(nil)
            return
        }
        guard let button = item.button else { return }
        log.notice("Menu bar open")
        if !diary.dirty { diary.read(Date()) }
        popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
    }
    func applicationDidResignActive(_ notification: Notification) {
        guard popover.isShown, !diary.confirm else { return }
        log.notice("Closing on deactivation")
        popover.performClose(nil)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication,hasVisibleWindows flag: Bool) -> Bool {
        log.notice("Ignored reopen")
        // A reopen Apple event is not a click on the menu bar item.
        return false
    }
}

@main struct RhythmApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Delegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
