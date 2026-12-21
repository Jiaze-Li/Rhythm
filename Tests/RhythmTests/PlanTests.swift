import XCTest
import WebKit
@testable import Rhythm

@MainActor final class PlanTests: XCTestCase {
    func fixture() throws -> Diary {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at:home.appendingPathComponent("Downloads/PhD/01 Daily"),withIntermediateDirectories:true)
        let diary = Diary(home:home)
        diary.read(Date())
        return diary
    }

    func testHiddenDesktopWindowAndLayerSwitch() async throws {
        _ = NSApplication.shared
        let diary = try fixture()
        diary.onDesktop = true
        let desktop = Desktop()
        let card = desktop.makeCard(diary)
        XCTAssertFalse(card.isVisible)
        XCTAssertFalse(card.isKeyWindow)
        XCTAssertTrue(card.canBecomeKey)
        XCTAssertEqual(card.frame.width,356)
        XCTAssertEqual(card.level.rawValue,Int(CGWindowLevelForKey(.desktopIconWindow))+1)
        XCTAssertLessThan(card.level.rawValue,NSWindow.Level.normal.rawValue)
        XCTAssertTrue(card.collectionBehavior.contains(.canJoinAllSpaces))
        desktop.prepareReveal()
        XCTAssertEqual(card.level,.floating)
        XCTAssertFalse(card.isKeyWindow)
        for _ in 0..<100 { desktop.prepareReveal() }
        desktop.finishReveal()
        XCTAssertEqual(card.level,Desktop.desktopLevel)
        XCTAssertFalse(card.isVisible)
        desktop.prepareReveal()
        desktop.windowDidBecomeKey(Notification(name:NSWindow.didBecomeKeyNotification))
        desktop.windowDidResignKey(Notification(name:NSWindow.didResignKeyNotification))
        XCTAssertEqual(card.level,Desktop.desktopLevel)
        diary.onDesktop = false
        desktop.applicationInactive()
        desktop.prepareReveal()
        XCTAssertEqual(card.level,.normal)
        XCTAssertFalse(card.isVisible)
        diary.onDesktop = true
        desktop.applicationInactive()
        XCTAssertEqual(card.level,Desktop.desktopLevel)
        XCTAssertFalse(card.isVisible)
    }

    func testSubsequentAutosavesPreserveOtherDaysAndUndo() async throws {
        let diary = try fixture()
        let selected = diary.index, other = (selected+2)%7
        diary.entry.actual = "原本的笔记"
        diary.entry.type = "Core"
        diary.entry.tasks = [PlanItem(name:"初稿",type:"Core")]
        diary.setType("Rest",day:other)
        let first = await diary.flush()
        XCTAssertTrue(first,diary.error)
        XCTAssertEqual(diary.index,selected)
        diary.entry.actual += "\n补充"
        let second = await diary.flush()
        XCTAssertTrue(second,diary.error)
        XCTAssertEqual(diary.snapshot?.note.entries[other].type,"Rest")
        diary.setType("",day:other)
        let third = await diary.flush()
        XCTAssertTrue(third,diary.error)
        diary.read(diary.date)
        XCTAssertEqual(diary.weekTypes[other],"")
        XCTAssertEqual(diary.entry.actual,"原本的笔记\n补充")
        XCTAssertEqual(diary.entry.tasks.first?.name,"初稿")
    }

    func testWindowFitsScreenAndPreservesTopEdge() async {
        let screen = NSRect(x:-1400,y:80,width:1400,height:840)
        let frame = NSRect(x:-820,y:380,width:456,height:500)
        let grown = Desktop.fittedFrame(frame,height:680.2,screen:screen)
        XCTAssertEqual(grown.maxY,frame.maxY)
        XCTAssertEqual(grown.height,681)
        XCTAssertEqual(grown.minX,frame.minX)
        XCTAssertEqual(grown.width,frame.width)
        let full = Desktop.fittedFrame(grown,height:4000,screen:screen)
        XCTAssertEqual(full.height,screen.height)
        XCTAssertEqual(full.minY,screen.minY)
        XCTAssertEqual(Desktop.fittedFrame(full,height:4000,screen:screen),full)
        let shrunk = Desktop.fittedFrame(full,height:500,screen:screen)
        XCTAssertEqual(shrunk.maxY,full.maxY)
        XCTAssertEqual(shrunk.height,500)
    }

    func testMoveDeleteRestoreAndNotes() async throws {
        let diary = try fixture()
        let file = try XCTUnwrap(diary.snapshot?.url)
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        let text = try diary.week.blank().replacingOccurrences(of:"### Supportive",with:"### Supportive ")
            .replacingOccurrences(of:"- [ ] core1：",with:"- [X] 旧任务\n  - 子笔记")
            .replacingOccurrences(of:"- [ ] core2：",with:"- [ ] 第二件")
            .replacingOccurrences(of:"- [ ] s1：",with:"- [ ] 第三件")
            .replacingOccurrences(of:"\n",with:"\r\n")
        try text.write(to:file,atomically:true,encoding:.utf8)
        diary.read(diary.date)
        XCTAssertEqual(diary.entry.tasks.count,3)
        var moved = diary.entry.tasks.removeFirst()
        XCTAssertTrue(moved.done)
        moved.type = "Sup"
        moved.time = "09:37"
        diary.entry.tasks.append(moved)
        diary.entry.actual = "进展\n\n## 不能改动其他分区\n🙂"
        let ok = await diary.flush()
        XCTAssertTrue(ok,diary.error)
        let after = try String(contentsOf:file,encoding:.utf8)
        XCTAssertTrue(after.contains("- [x] 旧任务 ⏱ 09:37\r\n  - 子笔记"))
        let prior = diary.entry
        let deleted = diary.entry.tasks.remove(at:1)
        let removed = await diary.flush()
        XCTAssertTrue(removed,diary.error)
        diary.entry.tasks.insert(deleted,at:1)
        let restored = await diary.flush()
        XCTAssertTrue(restored,diary.error)
        diary.read(diary.date)
        XCTAssertEqual(diary.entry,prior)
        XCTAssertEqual(try String(contentsOf:file,encoding:.utf8),after)
        XCTAssertFalse(diary.dirty)
    }

    func testCalendarRows() throws {
        let start = Week.calendar.startOfDay(for: Date())
        let end = Week.calendar.date(byAdding:.day,value:1,to:start)!
        let timed = Booking(title:"PPMS-2 abc",start:Week.calendar.date(bySettingHour:8,minute:30,second:0,of:start)!,end:end)
        XCTAssertEqual(timed.suggestion(try XCTUnwrap(Booking.label(timed.title)))?["name"],"08:30–24:00 PPMS2")
        XCTAssertEqual(Booking.label("ppms2-zqh"),"PPMS2")
        XCTAssertEqual(Booking.label("EBL Jeol Booking"),"EBL")
        XCTAssertNil(Booking.label("已取消 EBL"))
        XCTAssertNil(Booking.label("PPMS20"))
        XCTAssertNil(Booking.label("生日"))
        let allDay = Booking(title:"EBL",start:start,end:end,allDay:true)
        XCTAssertEqual(allDay.suggestion("EBL")?["name"],"EBL")
    }

    func testOnDeviceChoice() async throws {
        guard ProcessInfo.processInfo.environment["RHYTHM_TEST_MODEL"] == "1", FocusPicker.available else {
            throw XCTSkip("Optional on-device inference")
        }
        let options = [PlanItem(name:"整理资料",type:"Sup"),
                       PlanItem(name:"14:30–16:15 EBL",type:"Core"),
                       PlanItem(name:"提交报告",type:"Core",done:true)]
        let id = await FocusPicker.pick(options)
        XCTAssertTrue(options.prefix(2).contains { $0.id == id })
        print("Model selected example", options.firstIndex { $0.id == id } ?? -1)
    }

    func testCalendarClassificationOnDevice() async throws {
        guard ProcessInfo.processInfo.environment["RHYTHM_TEST_MODEL"] == "1", FocusPicker.available else {
            throw XCTSkip("Optional on-device inference")
        }
        let names = await FocusPicker.calendarLabels(["项目组会","生日"])
        XCTAssertEqual(names.count,2)
        XCTAssertFalse(names.first?.isEmpty ?? true)
        XCTAssertEqual(names.last,"")
    }

    func testStarSwitchAndUndo() async throws {
        let diary = try fixture()
        diary.entry.tasks = [PlanItem(name:"报告",type:"Core"),PlanItem(name:"组会",type:"Sup")]
        let board = TaskBoard(diary:diary,html:try XCTUnwrap(TaskBoard.html))
        let bridge = board.makeCoordinator()
        let web = board.makeView(bridge)
        defer { TaskBoard.dismantleNSView(web,coordinator:bridge) }
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("!!document.querySelector('.task .star')")) as? Bool == true { break }
            try await Task.sleep(for:.milliseconds(40))
        }
        let result = try await web.evaluateJavaScript("""
        document.querySelector('.task .star').click()
        document.querySelectorAll('.task .star')[1].click()
        document.querySelector('.task .remove').click()
        undo()
        document.querySelector('.task .edit').textContent
        """)
        XCTAssertEqual(result as? String,"组会")
        try await Task.sleep(for:.milliseconds(120))
        let ok = await diary.flush()
        XCTAssertTrue(ok,diary.error)
        diary.read(diary.date)
        XCTAssertEqual(diary.entry.focus,"组会")
        XCTAssertEqual(diary.entry.tasks.filter { $0.starred == true }.map(\.name),["组会"])
    }

    func testAutomaticCalendarImportAndDeletion() async throws {
        let diary = try fixture()
        let today = diary.date
        let next = Week.calendar.date(byAdding:.day,value:1,to:today)!
        let tomorrow = Week(next).iso((diary.index+1)%7)
        let row = ["date":diary.week.iso(diary.index),"name":"14:30–16:15 EBL","label":"EBL","event":"fixture"]
        let rows = [row,row,["date":tomorrow,"name":"08:30–24:00 PPMS2","label":"PPMS2"]]
        diary.calendarRows = rows
        await diary.applyCalendar()
        XCTAssertNil(diary.snapshot?.original)
        diary.calendarEnabled = true
        await diary.applyCalendar()
        await diary.checkWeek()
        XCTAssertEqual(diary.entry.tasks.map(\.name),["14:30–16:15 EBL"])
        XCTAssertEqual(diary.entry.focus,"EBL")
        XCTAssertEqual(diary.entry.tasks.first?.starred,true)
        XCTAssertEqual(diary.entry.type,"Core")
        diary.entry.tasks = []
        diary.entry.focus = ""
        let ok = await diary.flush()
        XCTAssertTrue(ok)
        diary.calendarRows = rows
        await diary.applyCalendar()
        diary.read(today)
        XCTAssertTrue(diary.entry.tasks.isEmpty)
        diary.read(next)
        XCTAssertEqual(diary.entry.tasks.map(\.name),["08:30–24:00 PPMS2"])
    }

    func testAllDayKeepsManualChoices() async throws {
        let diary = try fixture()
        diary.entry.focus = "整理报告"
        diary.entry.type = "Supportive"
        diary.entry.tasks = [PlanItem(name:"记录",type:"Sup")]
        diary.calendarEnabled = true
        diary.calendarRows = [["date":diary.week.iso(diary.index),"name":"EBL","label":"EBL"]]
        await diary.applyCalendar()
        XCTAssertFalse(diary.calendarRows.isEmpty)
        let ok = await diary.flush()
        XCTAssertTrue(ok)
        await diary.applyCalendar()
        await diary.checkWeek()
        XCTAssertEqual(diary.entry.tasks.map(\.name),["EBL","记录"])
        XCTAssertEqual(diary.entry.focus,"整理报告")
        XCTAssertEqual(diary.entry.type,"Supportive")
    }

    func testCompactDayPickerAndMenus() async throws {
        let diary = try fixture()
        let board = TaskBoard(diary:diary,html:try XCTUnwrap(TaskBoard.html))
        let bridge = board.makeCoordinator()
        let web = board.makeView(bridge)
        defer { TaskBoard.dismantleNSView(web,coordinator:bridge) }
        web.frame = NSRect(x:0,y:0,width:356,height:210)
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("!!document.querySelector('.day')")) as? Bool == true { break }
            try await Task.sleep(for:.milliseconds(40))
        }
        XCTAssertNil(web.window)
        let index = diary.index
        let result = try await web.evaluateJavaScript("""
        (()=>{
          const open=i=>document.querySelectorAll('.day')[i].dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true}))
          for(let i=0;i<7;i++){
            open(i)
            const r=popup.getBoundingClientRect()
            const cells=Array.from(popup.children,b=>b.getBoundingClientRect())
            if(r.left<0||r.right>356||r.top<42||r.bottom>210||popup.scrollHeight>popup.clientHeight)return 'bounds'
            if(cells.length!==4||cells[0].top!==cells[1].top||cells[2].top<=cells[0].top||cells[0].left!==cells[2].left)return 'grid'
          }
          open(0)
          popup.querySelector('.Rest').click()
          open(0)
          if(!popup.querySelector('.Rest[aria-checked=true]'))return 'selection'
          popup.querySelector('.clear').click()
          open(0)
          if(!popup.querySelector('.clear[aria-checked=true]'))return 'clear'
          closeMenu()
          if(document.getElementById('more')||document.querySelectorAll('#tools button').length!==3)return 'toolbar'
          for(const id of ['sound','cal','obsidian']){
            const b=document.getElementById(id)
            if(!b.querySelector('svg')||b.clientWidth<26||!b.title)return id
          }
          document.getElementById('date').textContent='12月28日'
          const nav=document.querySelector('nav').getBoundingClientRect()
          if(nav.left<132||nav.right>356||nav.left<document.getElementById('weekday').getBoundingClientRect().right)return 'header'
          return 'ok'
        })()
        """)
        XCTAssertEqual(result as? String,"ok")
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertEqual(index,diary.index)
        XCTAssertFalse(diary.dirty)
    }

    func testWebKitBridgeWithoutWindow() async throws {
        let diary = try fixture()
        let board = TaskBoard(diary:diary,html:try XCTUnwrap(TaskBoard.html))
        let bridge = board.makeCoordinator()
        let web = board.makeView(bridge)
        defer { TaskBoard.dismantleNSView(web,coordinator:bridge) }
        web.frame = NSRect(x:0,y:0,width:425,height:325)
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("!!document.querySelector('.embedded .composer')")) as? Bool == true { break }
            try await Task.sleep(for:.milliseconds(40))
        }
        XCTAssertNil(web.window)
        let count = try await web.evaluateJavaScript("document.querySelectorAll('.task').length")
        XCTAssertEqual(count as? Int,0)
        let displaysBlank = try await web.evaluateJavaScript("document.querySelector('#note').value==='' && document.querySelectorAll('.day small').length===7")
        XCTAssertEqual(displaysBlank as? Bool,true)
        let other = (diary.index+1)%7
        _ = try await web.evaluateJavaScript("""
        document.querySelectorAll('.day')[\(other)].dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true}))
        document.querySelector('#popup .Sup').click()
        document.querySelector('#note').value='第一行\\n第二行'
        document.querySelector('#note').dispatchEvent(new Event('input'))
        true
        """)

        _ = try await web.evaluateJavaScript("""
        document.querySelector('.composer input').dispatchEvent(new KeyboardEvent('keydown',{key:'Tab',cancelable:true}))
        document.querySelector('.composer input').value='验证 <b>中文</b> 🍊'
        document.querySelector('.composer').requestSubmit()
        document.querySelector('.task .name').click()
        true
        """)
        try await Task.sleep(for:.milliseconds(100))
        let task = try XCTUnwrap(diary.entry.tasks.first)
        XCTAssertEqual(task.name,"验证 <b>中文</b> 🍊")
        XCTAssertEqual(task.type,"Sup")
        XCTAssertTrue(task.done)
        XCTAssertEqual(task.time.count,5)
        let ok = await diary.flush()
        XCTAssertTrue(ok,diary.error)
        diary.read(diary.date)
        XCTAssertEqual(diary.entry.tasks,[task])
        XCTAssertEqual(diary.entry.actual,"第一行\n第二行")
        XCTAssertEqual(diary.entry.type,"")
        XCTAssertEqual(diary.snapshot?.note.entries[other].type,"Supportive")
        _ = try await web.evaluateJavaScript("document.querySelector('.remove').click(); true")
        try await Task.sleep(for:.milliseconds(80))
        XCTAssertEqual(diary.entry.tasks,[task],"stale view must not write into another day")
    }
}
