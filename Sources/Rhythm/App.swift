import AppKit
import OSLog
import SwiftUI

@MainActor final class Diary: ObservableObject {
    private let store: Store
    let calendarPlan = CalendarPlan()
    @Published var calendarRows = [[String:String]]()
    @Published var calendarEnabled = false
    @Published var calendarMessage = ""
    var calendarInfo: [String:Any] {
        ["enabled":calendarEnabled,"message":calendarMessage,
         "rows":calendarRows.filter { $0["date"] == week.iso(index) }]
    }
    @Published var planHeight: CGFloat = 222
    @Published var onDesktop = UserDefaults.standard.object(forKey:"onDesktop") as? Bool ?? true
    var toggleLayer: () -> Void = {}
    var drafts: [String:(text:String,kind:String)] = [:]
    @Published private(set) var otherTypes = [Int:String]()
    var weekTypes: [String] {
        (0..<7).map { i in
            if i == index { return entry.type }
            return otherTypes[i] ?? snapshot?.note.entries[i].type ?? ""
        }
    }
    func setType(_ type: String, day: Int) {
        guard (0..<7).contains(day), ["","Core","Supportive","Rest"].contains(type) else { return }
        if day == index { entry.type = type }
        else { otherTypes[day] = type; scheduleSave() }
    }
    var fitDesktop: (CGFloat) -> Void = { _ in }
    var showDesktop: () -> Void = {}
    @Published var revision = UUID()
    func receiveTasks(_ rows: [Any]) throws {
        let items = try JSONDecoder().decode([PlanItem].self,from:JSONSerialization.data(withJSONObject:rows))
        guard items.allSatisfy(\.valid), Set(items.map(\.id)).count == items.count else {
            throw Problem("任务内容或时间无效，请检查。")
        }
        entry.tasks = items.filter { $0.type == "Core" } + items.filter { $0.type == "Sup" }
    }
    @Published var snapshot: Snapshot?
    @Published var date = Date()
    private var delay: Task<Void, Never>?
    private var writer: Task<Bool, Never>?
    @Published private(set) var saving = false
    @Published private(set) var navigating = false
    @Published var entry = Entry() {
        didSet {
            guard oldValue != entry else { return }
            scheduleSave()
        }
    }
    private func scheduleSave() {
        delay?.cancel()
        saved = false
        guard dirty else {
            if snapshot != nil { error = "" }
            return
        }
        delay = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(700)) }
            catch { return }
            self?.save()
        }
    }
    @Published var error = ""
    @Published var saved = false
    @Published var confirm = false
    @Published var pending: Date?
    var needsSave: Bool { dirty || saving }
    var index: Int { (Week.calendar.component(.weekday,from:date)+5)%7 }
    var week: Week { Week(date) }
    var dirty: Bool {
        guard let snapshot else { return false }
        return snapshot.note.entries[index] != entry ||
            otherTypes.contains { snapshot.note.entries[$0.key].type != $0.value }
    }
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        store = Store(root:home.appendingPathComponent("Downloads/PhD/01 Daily"),
                      backups:home.appendingPathComponent("Library/Application Support/Rhythm/Backups"))
    }
    func read(_ target: Date) {
        delay?.cancel()
        revision = UUID()
        otherTypes = [:]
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
        guard !navigating else { return }
        guard needsSave else { proceed(target); return }
        navigating = true
        Task {
            let ok = await flush()
            navigating = false
            if ok && !dirty { proceed(target) }
            else { pending = target; showDesktop(); confirm = true }
        }
    }
    func proceed(_ target: Date?) {
        if let target { read(target) } else { NSApp.terminate(nil) }
    }
    func discardAndProceed() {
        delay?.cancel()
        otherTypes = [:]
        if let snapshot { entry = snapshot.note.entries[index] }
        proceed(pending)
    }
    func save() {
        delay?.cancel()
        guard writer == nil, dirty else { return }
        saving = true
        writer = Task {
            defer { writer = nil; saving = false }
            // Only one write at a time. Edits during I/O stay in the editor.
            while dirty, let base = snapshot {
                let day = index, value = entry, destination = store, types = weekTypes
                do {
                    snapshot = try await Task.detached(priority: .userInitiated) {
                        try destination.save(base, day: day, entry: value, types: types)
                    }.value
                    error = ""
                } catch {
                    self.error = error.localizedDescription
                    delay?.cancel()
                    return false
                }
            }
            saved = true
            return true
        }
    }
    func flush() async -> Bool {
        save()
        if let writer { return await writer.value }
        return !dirty
    }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let log = Logger(subsystem: "local.rhythm.daily", category: "panel")
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    let popover = NSPopover()
    let diary = Diary()
    let desktop = Desktop()
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        desktop.addAppMenu(to:menu)
        let edit = NSMenu(title:"编辑")
        menu.addItem(withTitle:"编辑",action:nil,keyEquivalent:"").submenu = edit
        edit.addItem(withTitle:"撤销",action:Selector(("undo:")),keyEquivalent:"z")
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"复制",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        NSApp.mainMenu = menu
        desktop.start(diary)
        guard let button = item.button else { return }
        button.image = NSImage(systemSymbolName:"waveform.path.ecg",accessibilityDescription:"Rhythm")
        button.toolTip = "Rhythm · 每周节奏"
        button.target = self
        button.action = #selector(toggle)
        popover.delegate = self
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
        if diary.snapshot == nil && !diary.needsSave && !diary.navigating { diary.read(Date()) }
        popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
    }
    func popoverWillClose(_ notification: Notification) {
        diary.save()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard diary.needsSave else { return .terminateNow }
        Task {
            let ok = await diary.flush()
            sender.reply(toApplicationShouldTerminate: ok && !diary.dirty)
        }
        return .terminateLater
    }
    func applicationDidResignActive(_ notification: Notification) {
        desktop.applicationInactive()
        guard popover.isShown, !diary.confirm else { return }
        log.notice("Closing on deactivation")
        popover.performClose(nil)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication,hasVisibleWindows flag: Bool) -> Bool {
        // Keep the transient panel closed and preserve the selected date and draft.
        desktop.reveal()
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
