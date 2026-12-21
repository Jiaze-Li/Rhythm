import EventKit
import Foundation

struct Booking {
    let title: String
    let start: Date
    let end: Date
    var allDay = false
    var eventID: String?

    // EventKit's all-day flag determines placement. A title alias only
    // merges different spellings within that day's labels.
    static func dayLabel(_ raw: String) -> String {
        let name = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator:" ")
        switch name.lowercased() {
        case "christmas day", "christmas", "圣诞节", "聖誕節": return "圣诞节"
        case "christmas eve", "平安夜": return "平安夜"
        default: return name
        }
    }

    func rows(from startOfToday: Date) -> [[String:String]] {
        guard allDay else { return [row()] }
        let template = row()
        return (0..<7).compactMap { offset in
            let c = Week.calendar
            guard let day = c.date(byAdding:.day,value:offset,to:startOfToday),
                  day >= c.startOfDay(for:start), day < end || day == c.startOfDay(for:start) else { return nil }
            var item = template
            item["date"] = Week(day).iso((c.component(.weekday,from:day)+5)%7)
            return item
        }
    }

    static func label(_ raw: String) -> String {
        let title = raw.split(whereSeparator: { $0.isNewline }).joined(separator:" ").trimmingCharacters(in:.whitespaces)
        if title.isEmpty { return "未命名日程" }
        // Shorten familiar booking formats only. Other titles pass through intact.
        if title.range(of:#"(?i)^EBL(?: +Jeol)?(?: +Booking)?$"#,options:.regularExpression) != nil { return "EBL" }
        if title.range(of:#"(?i)^PPMS[ _#-]*(?:2|II)(?:[-_]\w+| +[a-z]{2,8})?$"#,options:.regularExpression) != nil { return "PPMS2" }
        if title.range(of:#"(?i)^SQUID(?: +booking)?$"#,options:.regularExpression) != nil { return "SQUID" }
        if title.lowercased().hasPrefix("squid的") { return "SQUID"+title.dropFirst(5) }
        return title
    }

    func row() -> [String:String] {
        let c = Week.calendar
        let day = c.startOfDay(for:start)
        let label = Self.label(title)
        let tomorrow = c.date(byAdding:.day,value:1,to:day)!
        func clock(_ date: Date) -> String {
            String(format:"%02d:%02d",c.component(.hour,from:date),c.component(.minute,from:date))
        }
        let date = Week(day).iso((c.component(.weekday,from:day)+5)%7)
        let finish: String
        if end == tomorrow { finish = "24:00" }
        else if end > tomorrow {
            let days = c.dateComponents([.day],from:day,to:c.startOfDay(for:end)).day ?? 1
            finish = (days == 1 ? "次日" : "+\(days)天 ") + clock(end)
        } else { finish = clock(end) }
        let time = end > start ? clock(start)+"–"+finish : clock(start)
        var row = ["date":date,"label":label,"name":allDay ? label : time+" "+label]
        row["event"] = eventID
        if allDay { row["allDay"] = "true" }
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
            guard event.status != .canceled, event.isAllDay || event.startDate >= start, event.startDate < end,
                  event.attendees?.contains(where:{ $0.isCurrentUser && $0.participantStatus == .declined }) != true else { return nil }
            let title = event.title ?? ""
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
    private var lastRows: [[String:String]]?
    private var busy = false
    private let preferences: UserDefaults
    private let authorization: () -> EKAuthorizationStatus
    private let notifications: NotificationCenter
    private let readEvents: () async -> [Booking]

    init(preferences: UserDefaults = .standard,
         authorization: @escaping () -> EKAuthorizationStatus = { EKEventStore.authorizationStatus(for:.event) },
         notifications: NotificationCenter = .default, readEvents: (() async -> [Booking])? = nil) {
        self.preferences = preferences
        self.authorization = authorization
        self.notifications = notifications
        self.readEvents = readEvents ?? { [reader] in await reader.read() }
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
        pending = nil
        lastRows = nil
        if let observer { notifications.removeObserver(observer) }
        observer = nil
        diary?.calendarRows = []
        diary?.dayLabels = [:]
        diary?.calendarMessage = ""
        diary?.calendarEnabled = value
        guard value else { return }
        observer = notifications.addObserver(forName:.EKEventStoreChanged,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    func tick() {
        restoreIfRequested()
        // Desktop calls tick once a minute, including when EventKit missed a change.
        if pending == nil { refresh() }
    }

    private func refresh() {
        guard diary?.calendarEnabled == true else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(500)) } catch { return }
            guard let self else { return }
            defer { if !Task.isCancelled { pending = nil } }
            let status = authorization()
            guard status == .fullAccess else { pauseForPermission(status); return }
            let events = await readEvents()
            guard !Task.isCancelled else { return }
            let today = Week.calendar.startOfDay(for:Date())
            let rows = events.flatMap { $0.rows(from:today) }
            guard rows != lastRows || diary?.calendarMessage.isEmpty == false else { return }
            lastRows = rows
            diary?.receiveCalendar(rows)
        }
    }
}
