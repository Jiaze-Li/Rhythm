import XCTest
@testable import Rhythm

final class WeekTests: XCTestCase {
    let week = Week(Week.calendar.date(from:DateComponents(year:2026,month:12,day:31))!)
    let entry = Entry(type:"Core",focus:"写作 \"A\"",actual:"完成初稿",status:"不错 🍊")

    func testBoundary() {
        XCTAssertEqual(week.filename,"2026-W53 12.28-01.03.md")
        XCTAssertEqual(Week(week.day(6)).id,week.id)
        XCTAssertEqual(Week(week.day(7)).id,"2027-W01")
    }

    func testRoundTrip() throws {
        let text = try week.blank().replacingOccurrences(of:"### Notes",with:"### Notes\n- 自由记录")
            .replacingOccurrences(of:"\n",with:"\r\n")
        let first = try Note(text,week:week)
        let second = try first.updating(4,with:entry)
        XCTAssertTrue(second.contains("### Notes\r\n- 实际进展：完成初稿\r\n- 自由记录"))
        let next = try Note(second,week:week)
        XCTAssertEqual(next.entries[4],entry)
        XCTAssertEqual(next.entries[5],Entry())
        XCTAssertEqual(try next.updating(4,with:Entry()),text)
    }

    func testFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let store = Store(root:dir,backups:dir.appendingPathComponent(".backup"))
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let base = try store.load(week)
        XCTAssertFalse(FileManager.default.fileExists(atPath:base.url.path))
        let saved = try store.save(base,day:1,entry:entry)
        XCTAssertThrowsError(try store.save(base,day:2,entry:entry))
        _ = try store.save(saved,day:3,entry:entry)
        XCTAssertThrowsError(try store.save(saved,day:0,entry:entry))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:store.backups.path).count,1)
        XCTAssertEqual(try store.load(week).note.entries[3],entry)
        try FileManager.default.copyItem(at:saved.url,to:dir.appendingPathComponent(week.filename))
        XCTAssertThrowsError(try store.load(week))
    }

    func testLocalReadOnly() throws {
        guard let path = ProcessInfo.processInfo.environment["RHYTHM_SAMPLE"] else { throw XCTSkip() }
        let sample = try String(contentsOfFile:path,encoding:.utf8)
        let w = Week(Week.calendar.date(from:DateComponents(year:2026,month:12,day:7))!)
        let note = try Note(sample,week:w)
        for i in 0..<7 {
            // Simulate editing the legacy fields, keeping the loaded task list.
            var edit = entry
            edit.tasks = note.entries[i].tasks
            let changed = try Note(note.updating(i,with:edit),week:w)
            XCTAssertEqual(changed.entries[i],edit)
            XCTAssertEqual(try changed.updating(i,with:note.entries[i]).components(separatedBy:"\n```\n").last,
                           sample.components(separatedBy:"\n```\n").last)
        }
    }
}
