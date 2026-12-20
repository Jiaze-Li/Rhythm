import XCTest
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
