import AppKit
import OSLog
import SwiftUI

@MainActor final class Diary: ObservableObject {
    private let store: Store
    var manualStar: UUID?
    var manualFocus: String?
    var book: PreferenceBook { (try? store.readBook()) ?? PreferenceBook() }
    var bookURL: URL { store.bookURL }
    func showBook() {
        do {
            let existing = try store.readBook()
            if !FileManager.default.fileExists(atPath:store.preferenceNote.path) {
                try store.updatePreferenceNote(from:existing,to:existing)
            }
            if let url = obsidianURL(file:store.preferenceNote), NSWorkspace.shared.open(url) { return }
            openNotice = "无法在 Obsidian 中打开偏好笔记。"
        } catch { openNotice = "无法读取偏好记录，请检查文件权限。" }
    }
    let calendarPlan = CalendarPlan()
    var calendarRows = [[String:String]]()
    @Published var dayLabels = [String:[String]]()
    func receiveCalendar(_ rows: [[String:String]]) {
        var labels = [String:[String]]()
        for row in rows where row["allDay"] == "true" {
            guard let date = row["date"],let raw = row["label"] else { continue }
            let title = Booking.dayLabel(raw)
            if !(labels[date] ?? []).contains(where:{ $0.localizedCaseInsensitiveCompare(title) == .orderedSame }) {
                labels[date,default:[]].append(title)
            }
        }
        if dayLabels != labels { dayLabels = labels }
        calendarRows = rows.filter { $0["allDay"] != "true" }
        if !calendarRows.isEmpty { calendarWake?.yield(()) }
    }
    var typing = false
    @Published var calendarEnabled = false
    @Published var calendarMessage = ""
    var calendarInfo: [String:Any] {
        ["enabled":calendarEnabled,"message":calendarMessage,"labels":dayLabels[week.iso(index)] ?? []]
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
    @Published var webIdentity = UUID()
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
    private var monitoring: Task<Void,Never>?
    @Published var syncNotice = ""
    @Published var openNotice = ""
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
        manualStar = nil
        manualFocus = nil
        typing = false
        revision = UUID()
        otherTypes = [:]
        date = target
        error = ""
        syncNotice = ""
        openNotice = ""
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
    private var calendarWake: AsyncStream<Void>.Continuation?
    func monitorWeek(whileEditing: @escaping @MainActor () -> Bool) {
        monitoring?.cancel()
        let (changes,wake) = AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
        calendarWake = wake
        // One consumer serializes EventKit notifications with periodic Obsidian checks.
        monitoring = Task { [weak self] in
            let timer = Task {
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.seconds(3)) } catch { return }
                    wake.yield(())
                }
            }
            defer { timer.cancel() }
            for await _ in changes {
                guard let self, !Task.isCancelled else { return }
                if !whileEditing() { await self.applyCalendar() }
                await self.checkWeek(whileEditing:whileEditing)
            }
        }
    }

    func applyCalendar() async {
        guard calendarEnabled, !calendarRows.isEmpty, !needsSave, !navigating, !confirm,
              snapshot != nil, syncNotice.isEmpty else { return }
        let rows = calendarRows, destination = store
        calendarRows = []
        do {
            try await Task.detached(priority:.utility) { try await destination.importBookings(rows) }.value
            if calendarEnabled { calendarMessage = "" }
        } catch {
            if calendarEnabled { calendarMessage = "日历写入未完成，已有计划已保留。下次同步将重试。" }
        }
    }

    func checkWeek(whileEditing: @MainActor () -> Bool = { false }) async {
        guard !navigating, !saving, !confirm, !whileEditing() else { return }
        let base = snapshot, current = week, destination = store, token = revision
        // Obsidian may atomically replace or move a note. Never keep a descriptor
        // pinned to the previous inode, and only parse after a content change.
        let result = await Task.detached(priority:.utility) { () -> Result<Snapshot?,Error> in
            Result {
                if let base, let bytes = base.original, (try? Data(contentsOf:base.url)) == bytes { return nil }
                return try destination.load(current)
            }
        }.value
        guard !Task.isCancelled, token == revision, !navigating, !saving, !confirm,
              snapshot?.original == base?.original, !whileEditing() else { return }
        do {
            guard let latest = try result.get() else {
                if !syncNotice.isEmpty { syncNotice = "" }
                return
            }
            if base?.original != nil && latest.original == nil {
                syncNotice = "未找到原周记，暂时保留卡片内容。"
                return
            }
            if !syncNotice.isEmpty { syncNotice = "" }
            guard base == nil || latest.url != base?.url || latest.original != base?.original else { return }
            guard !dirty else {
                syncNotice = "周记在别处已修改，已保留本地草稿。"
                return
            }
            revision = UUID()
            manualStar = nil
            manualFocus = nil
            otherTypes = [:]
            snapshot = latest
            entry = latest.note.entries[index]
            error = ""
            openNotice = ""
        } catch {
            syncNotice = "暂时无法读取周记，稍后自动重试。"
        }
    }

    func obsidianURL(file: URL? = nil) -> URL? {
        let vault = store.root.deletingLastPathComponent().lastPathComponent
        let pair: (String,String)
        if let target = file ?? snapshot?.url, FileManager.default.fileExists(atPath:target.path) {
            pair = ("path",target.path)
        } else { pair = ("vault",vault) }
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-_.~"))
        guard let encoded = pair.1.addingPercentEncoding(withAllowedCharacters:safe) else { return nil }
        return URL(string:"obsidian://open?\(pair.0)=\(encoded)")
    }

    func openObsidian() async {
        let token = revision
        openNotice = ""
        if needsSave { _ = await flush() }
        guard token == revision, let url = obsidianURL() else { return }
        if !NSWorkspace.shared.open(url) { openNotice = "无法打开 Obsidian，请检查应用是否已安装。" }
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
                let changeStar = manualStar != nil && value.tasks.first(where:{ $0.starred == true })?.id == manualStar
                let changeFocus = manualFocus == value.focus
                manualStar = nil
                manualFocus = nil
                do {
                    snapshot = try await Task.detached(priority: .userInitiated) {
                        try destination.save(base, day: day, entry: value, types: types)
                    }.value
                    error = ""
                    if changeStar || changeFocus {
                        do {
                            try destination.record(date:base.week.iso(day),old:base.note.entries[day],
                                                   new:value,manualStar:changeStar,manualFocus:changeFocus)
                        } catch { openNotice = "周记已保存，偏好记录未完全同步，原笔记已保留。" }
                    }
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
