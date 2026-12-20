import XCTest
@testable import Rhythm

final class DiaryTests: XCTestCase {
    @MainActor func testReadOnlyOnDemandAndSaveDraft() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let root = home.appendingPathComponent("Downloads/PhD/01 Daily")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let diary = Diary(home: home)
        XCTAssertNil(diary.snapshot)
        diary.read(Date())
        let url = try XCTUnwrap(diary.snapshot?.url)
        XCTAssertFalse(fm.fileExists(atPath: url.path))
        diary.entry.focus = "隔离测试"
        diary.navigate(diary.week.day(7))
        XCTAssertTrue(diary.confirm)
        XCTAssertTrue(diary.dirty)
        XCTAssertFalse(fm.fileExists(atPath: url.path))
        diary.save()
        XCTAssertTrue(diary.saved, diary.error)
        XCTAssertFalse(diary.dirty)
        let reopened = Diary(home: home)
        reopened.read(diary.date)
        XCTAssertEqual(reopened.entry.focus, "隔离测试")
    }
}
