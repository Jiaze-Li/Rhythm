import XCTest
import EventKit
@testable import Rhythm

@MainActor final class DiaryTests: XCTestCase {
    private func fixture() throws -> (URL, Diary) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Downloads/PhD/01 Daily"),
                                                withIntermediateDirectories: true)
        let diary = Diary(home: home)
        XCTAssertNil(diary.snapshot)
        diary.read(Date())
        return (home, diary)
    }

    func testAutosaveAfterTyping() async throws {
        let (home, diary) = try fixture()
        let url = try XCTUnwrap(diary.snapshot?.url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        diary.entry.focus = "草"
        diary.entry.focus = "整理资料"
        diary.entry.type = "Supportive"
        diary.entry.actual = "已完成"
        diary.entry.status = "顺利"
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertTrue(diary.saved, diary.error)
        XCTAssertFalse(diary.dirty)
        let reopened = Diary(home: home)
        reopened.read(diary.date)
        XCTAssertEqual(reopened.entry, diary.entry)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("Library/Application Support/Rhythm/Backups").path))
    }

    func testPreferenceBookOnlyLearnsSavedCorrections() async throws {
        let (home,diary) = try fixture()
        let a = PlanItem(name:"08:30–24:00 实验",type:"Core",starred:true)
        let b = PlanItem(name:"14:00–15:00 项目组会",type:"Core")
        diary.entry.tasks = [a,b]
        diary.entry.focus = "实验"
        let initial = await diary.flush()
        XCTAssertTrue(initial)
        XCTAssertFalse(FileManager.default.fileExists(atPath:diary.bookURL.path))
        diary.manualStar = b.id
        diary.entry.tasks[0].starred = nil
        diary.entry.tasks[1].starred = true
        diary.manualFocus = "组会"
        diary.entry.focus = "组会"
        let ok = await diary.flush()
        XCTAssertTrue(ok)
        let book = Diary(home:home).book
        XCTAssertEqual(book.aliases,["项目组会":"组会"])
        XCTAssertEqual(book.relevant([a,b]),[["insteadOf":"实验","preferred":"项目组会"]])
        XCTAssertTrue(book.relevant([a]).isEmpty)
        let store = Store(root:home.appendingPathComponent("Downloads/PhD/01 Daily"),
                          backups:home.appendingPathComponent("Library/Application Support/Rhythm/Backups"))
        let next = Week.calendar.date(byAdding:.day,value:1,to:diary.date)!
        let key = Week(next).iso((diary.index+1)%7)
        let original = try String(contentsOf:store.preferenceNote,encoding:.utf8)
        XCTAssertTrue(original.contains("项目组会"))
        try (original+"个人备注").write(to:store.preferenceNote,atomically:true,encoding:.utf8)
        var updated = book
        updated.aliases["实验讨论"] = "讨论"
        try store.updatePreferenceNote(from:book,to:updated)
        XCTAssertTrue(try String(contentsOf:store.preferenceNote,encoding:.utf8).hasSuffix("个人备注"))
        XCTAssertThrowsError(try store.updatePreferenceNote(from:book,to:PreferenceBook()))
        try await store.importBookings([["name":"12:00–13:00 项目组会","date":key,"label":"项目组会"]])
        diary.read(next)
        XCTAssertEqual(diary.entry.focus,"组会")
        XCTAssertEqual(diary.entry.tasks.first?.name,"12:00–13:00 项目组会")
        XCTAssertEqual(diary.book.choices.count,1)
    }

    func testCalendarPermissionLossPreservesIntent() throws {
        let (_, diary) = try fixture()
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        defaults.set(true,forKey:"calendarSuggestions")
        var status = EKAuthorizationStatus.notDetermined
        let calendar = CalendarPlan(preferences:defaults,authorization:{ status })
        calendar.start(diary)
        XCTAssertFalse(diary.calendarEnabled)
        XCTAssertTrue(diary.calendarMessage.contains("重新授权"))
        XCTAssertTrue(defaults.bool(forKey:"calendarSuggestions"))
        status = .fullAccess
        calendar.tick()
        XCTAssertTrue(diary.calendarEnabled)
        XCTAssertTrue(diary.calendarMessage.isEmpty)
        calendar.toggle()
        calendar.tick()
        XCTAssertFalse(diary.calendarEnabled)
        XCTAssertFalse(defaults.bool(forKey:"calendarSuggestions"))
    }

    func testExternalWeekAndObsidianLink() async throws {
        let (home, diary) = try fixture()
        XCTAssertEqual(diary.obsidianURL()?.absoluteString,"obsidian://open?vault=PhD")
        let other = Diary(home:home)
        other.read(diary.date)
        other.entry.actual = "外部创建"
        let first = await other.flush()
        XCTAssertTrue(first)
        diary.monitorWeek(whileEditing:{ false })
        for _ in 0..<50 {
            if diary.entry.actual == "外部创建" { break }
            try await Task.sleep(for:.milliseconds(100))
        }
        XCTAssertEqual(diary.entry.actual,"外部创建")
        let path = try XCTUnwrap(diary.snapshot?.url)
        let url = try XCTUnwrap(diary.obsidianURL())
        XCTAssertTrue(url.absoluteString.contains("%2F"))
        XCTAssertEqual(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value,path.path)
        let revision = diary.revision
        await diary.checkWeek()
        XCTAssertEqual(revision,diary.revision)
        other.entry.actual = "外部替换"
        let second = await other.flush()
        XCTAssertTrue(second)
        await diary.checkWeek(whileEditing:{ true })
        XCTAssertEqual(diary.entry.actual,"外部创建")
        await diary.checkWeek()
        XCTAssertEqual(diary.entry.actual,"外部替换")
        other.entry.actual = "外部冲突"
        let third = await other.flush()
        XCTAssertTrue(third)
        diary.entry.actual = "尚未保存"
        await diary.checkWeek()
        XCTAssertEqual(diary.entry.actual,"尚未保存")
        XCTAssertFalse(diary.syncNotice.isEmpty)
        let saved = await diary.flush()
        XCTAssertFalse(saved)
        XCTAssertTrue(try String(contentsOf:path,encoding:.utf8).contains("外部冲突"))
    }

    func testSwitchImmediatelyFlushesOriginalDay() async throws {
        let (home, diary) = try fixture()
        let first = diary.date
        let next = diary.week.day(7)
        diary.entry.actual = "记录给原日期"
        diary.navigate(next)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(diary.confirm)
        XCTAssertEqual(diary.date, next)
        XCTAssertEqual(diary.entry, Entry())
        let other = Diary(home: home)
        other.read(first)
        XCTAssertEqual(other.entry.actual, "记录给原日期")
    }

    func testExternalEditBlocksNavigationAndPreservesDraft() async throws {
        let (_, diary) = try fixture()
        let original = diary.date
        diary.entry.focus = "初稿"
        let ok = await diary.flush()
        XCTAssertTrue(ok)
        let url = try XCTUnwrap(diary.snapshot?.url)
        let changed = try String(contentsOf: url, encoding: .utf8) + "\nObsidian 外部修改"
        try changed.write(to: url, atomically: true, encoding: .utf8)
        diary.entry.focus = "未写入的修改"
        diary.navigate(diary.week.day(7))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(diary.confirm)
        XCTAssertFalse(diary.error.isEmpty)
        XCTAssertEqual(diary.date, original)
        XCTAssertEqual(diary.entry.focus, "未写入的修改")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), changed)
    }
}
