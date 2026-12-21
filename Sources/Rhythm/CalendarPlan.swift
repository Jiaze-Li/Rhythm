import EventKit
import Foundation

struct Booking {
    let title: String
    let start: Date
    let end: Date
    var allDay = false
    var eventID: String?

    static func label(_ title: String) -> String? {
        let s = title.uppercased()
        if s.range(of:#"^(?:CANCELLED|CANCELED|取消|已取消)"#,options:.regularExpression) != nil { return nil }
        for (pattern,label) in [(#"(?<![A-Z0-9])EBL(?![A-Z0-9])"#,"EBL"),
                                (#"(?<![A-Z0-9])PPMS[ _#-]*(?:2|II)(?![A-Z0-9])"#,"PPMS2")] {
            if s.range(of:pattern, options:.regularExpression) != nil { return label }
        }
        return nil
    }

    func suggestion(_ label: String) -> [String:String]? {
        let c = Week.calendar
        let day = c.startOfDay(for:start)
        guard end > start, let tomorrow = c.date(byAdding:.day,value:1,to:day), allDay || end <= tomorrow else { return nil }
        func clock(_ date: Date) -> String {
            String(format:"%02d:%02d",c.component(.hour,from:date),c.component(.minute,from:date))
        }
        let date = Week(day).iso((c.component(.weekday,from:day)+5)%7)
        var row = ["date":date,"label":label,"name":allDay ? label : clock(start)+"–"+(end == tomorrow ? "24:00" : clock(end))+" "+label]
        row["event"] = eventID
        return row
    }
}

// Keep the EventKit store and synchronous queries off the main thread.
private actor CalendarReader {
    private let store = EKEventStore()
    func authorize() async throws -> Bool { try await store.requestFullAccessToEvents() }

    func read() -> [Booking] {
        let c = Week.calendar, start = Week.calendar.startOfDay(for:Date())
        let end = c.date(byAdding:.day,value:7,to:start)!
        let p = store.predicateForEvents(withStart:start,end:end,calendars:nil)
        return store.events(matching:p).compactMap { event -> Booking? in
            guard event.status != .canceled, event.startDate >= start, event.startDate < end,
                  let title = event.title?.trimmingCharacters(in:.whitespacesAndNewlines), !title.isEmpty,
                  title.count <= 120, !title.contains(where:\.isNewline),
                  event.attendees?.contains(where:{ $0.isCurrentUser && $0.participantStatus == .declined }) != true,
                  title.range(of:#"(?i)^(cancelled|canceled|取消|已取消)"#,options:.regularExpression) == nil else { return nil }
            let repeatKey = event.hasRecurrenceRules || event.isDetached
                ? String((event.occurrenceDate ?? event.startDate).timeIntervalSince1970) : ""
            return Booking(title:title,start:event.startDate,end:event.endDate,allDay:event.isAllDay,
                           eventID:event.calendarItemIdentifier+"|"+repeatKey)
        }.sorted { $0.start < $1.start }
    }
}

@MainActor final class CalendarPlan {
    private let reader = CalendarReader()
    private weak var diary: Diary?
    private var pending: Task<Void,Never>?
    private var observer: NSObjectProtocol?
    private var last = Date.distantPast
    private var cache = [String:String]()
    private var busy = false
    private let preferences: UserDefaults
    private let authorization: () -> EKAuthorizationStatus

    init(preferences: UserDefaults = .standard,
         authorization: @escaping () -> EKAuthorizationStatus = { EKEventStore.authorizationStatus(for:.event) }) {
        self.preferences = preferences
        self.authorization = authorization
    }

    func start(_ diary: Diary) {
        self.diary = diary
        restoreIfRequested()
    }

    private func restoreIfRequested() {
        guard preferences.bool(forKey:"calendarSuggestions"), !busy else { return }
        let status = authorization()
        if status == .fullAccess {
            if diary?.calendarEnabled == false { enable(true) }
        } else {
            pauseForPermission(status)
        }
    }

    // A changed app signature can invalidate access without a user opting out.
    private func pauseForPermission(_ status: EKAuthorizationStatus) {
        enable(false)
        diary?.calendarMessage = status == .notDetermined
            ? "日历同步已暂停，请点右上角的日历图标重新授权。"
            : "日历同步已暂停，请在系统设置的「隐私与安全性 → 日历」允许 Rhythm 完全访问。"
    }

    func toggle() {
        guard let diary, !busy else { return }
        if diary.calendarEnabled {
            preferences.set(false,forKey:"calendarSuggestions")
            enable(false)
            return
        }
        busy = true
        Task {
            defer { busy = false }
            let ok = (try? await reader.authorize()) == true
            guard ok else { pauseForPermission(authorization()); return }
            preferences.set(true,forKey:"calendarSuggestions")
            enable(true)
        }
    }

    private func enable(_ value: Bool) {
        pending?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        cache.removeAll()
        diary?.calendarRows = []
        diary?.calendarMessage = ""
        diary?.calendarEnabled = value
        guard value else { return }
        observer = NotificationCenter.default.addObserver(forName:.EKEventStoreChanged,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    func tick() {
        restoreIfRequested()
        if Date().timeIntervalSince(last) >= 900 && pending == nil { refresh() }
    }

    private func refresh() {
        guard diary?.calendarEnabled == true else { return }
        diary?.calendarRows = []
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(2)) } catch { return }
            guard let self else { return }
            defer { if !Task.isCancelled { pending = nil } }
            let status = authorization()
            guard status == .fullAccess else { pauseForPermission(status); return }
            let events = await reader.read()
            guard !Task.isCancelled else { return }
            last = Date()
            let agent = UserDefaults.standard.string(forKey:"calendarLocalModel") ?? ""
            var results = [[String:String]]()
            var unknown = [String]()
            for e in events {
                if let label = Booking.label(e.title), let row = e.suggestion(label), !results.contains(row) {
                    results.append(row)
                } else if (!agent.isEmpty || FocusPicker.available), Booking.label(e.title) == nil, cache[e.title] == nil,
                          !unknown.contains(e.title), unknown.count < 12 { unknown.append(e.title) }
            }
            if !unknown.isEmpty {
                let labels = agent.isEmpty ? await FocusPicker.calendarLabels(unknown)
                    : await LocalLabels.shared.classify(unknown,model:agent)
                guard !Task.isCancelled else { return }
                for (title,label) in zip(unknown,labels) { cache[title] = label }
            }
            cache = cache.filter { key,_ in events.contains { $0.title == key } }
            for e in events {
                if let label = cache[e.title], !label.isEmpty, let row = e.suggestion(label),
                   !results.contains(row) { results.append(row) }
            }
            diary?.calendarRows = results
        }
    }
}

private actor LocalLabels {
    static let shared = LocalLabels()
    func classify(_ titles: [String],model: String) -> [String] {
        guard !Task.isCancelled, let script = Bundle.main.url(forResource:"calendar-labels",withExtension:"py"),
              let data = try? JSONEncoder().encode(titles) else { return [] }
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
        p.arguments = ["-I",script.path,model]
        p.standardInput = input
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            try input.fileHandleForWriting.write(contentsOf:data)
            try input.fileHandleForWriting.close()
            let bytes = output.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0, let labels = try? JSONDecoder().decode([String].self,from:bytes),
                  labels.count == titles.count else { return [] }
            return labels
        } catch { try? input.fileHandleForWriting.close(); return [] }
    }
}
