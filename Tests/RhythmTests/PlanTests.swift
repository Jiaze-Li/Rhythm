import XCTest
import EventKit
import WebKit
@testable import Rhythm

@MainActor final class PlanTests: XCTestCase {
    func fixture() throws -> Diary { try calendarFixture().0 }

    func calendarFixture() throws -> (Diary,Store) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at:home.appendingPathComponent("Downloads/PhD/01 Daily"),withIntermediateDirectories:true)
        let diary = Diary(home:home)
        diary.read(Date())
        return (diary,Store(root:home.appendingPathComponent("Downloads/PhD/01 Daily"),
                            backups:home.appendingPathComponent("Library/Application Support/Rhythm/Backups")))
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
        XCTAssertEqual(timed.row()["name"],"08:30–24:00 PPMS2")
        XCTAssertEqual(Booking.label("ppms2-zqh"),"PPMS2")
        XCTAssertEqual(Booking.label("EBL Jeol Booking"),"EBL")
        XCTAssertEqual(Booking.label("已取消 EBL"),"已取消 EBL")
        XCTAssertEqual(Booking.label("PPMS20"),"PPMS20")
        XCTAssertEqual(Booking.label("生日"),"生日")
        XCTAssertEqual(Booking.label("Squid booking"),"SQUID")
        XCTAssertEqual(Booking.label("未分类\n活动"),"未分类 活动")
        XCTAssertEqual(Booking.label("squids"),"squids")
        let allDay = Booking(title:"EBL",start:start,end:end,allDay:true)
        XCTAssertEqual(allDay.row()["name"],"EBL")
    }

    func testCalendarNotificationAddsSQUID() async throws {
        let diary = try fixture()
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { prefs.removePersistentDomain(forName:suite) }
        prefs.set(true,forKey:"calendarSuggestions")
        let center = NotificationCenter()
        let c = Week.calendar
        let tomorrow = c.date(byAdding:.day,value:1,to:diary.date)!
        let event = Booking(title:"squid的头",
                            start:c.date(bySettingHour:10,minute:30,second:0,of:tomorrow)!,
                            end:c.date(bySettingHour:12,minute:30,second:0,of:tomorrow)!)
        var reads = 0
        let plan = CalendarPlan(preferences:prefs,authorization:{ .fullAccess },notifications:center) {
            reads += 1
            return reads == 1 ? [] : [event]
        }
        plan.start(diary)
        defer { plan.toggle() }
        for _ in 0..<40 where reads == 0 { try await Task.sleep(for:.milliseconds(100)) }
        XCTAssertEqual(reads,1)
        XCTAssertTrue(diary.calendarRows.isEmpty)
        for _ in 0..<3 { center.post(name:.EKEventStoreChanged,object:nil) }
        for _ in 0..<40 where diary.calendarRows.isEmpty { try await Task.sleep(for:.milliseconds(100)) }
        XCTAssertEqual(reads,2)
        await diary.applyCalendar()
        plan.tick()
        for _ in 0..<30 where reads < 3 { try await Task.sleep(for:.milliseconds(50)) }
        XCTAssertEqual(reads,3)
        XCTAssertTrue(diary.calendarRows.isEmpty,"Unchanged fallback read should not requeue an import")
        diary.read(tomorrow)
        XCTAssertEqual(diary.entry.tasks.map(\.name),["10:30–12:30 SQUID的头"])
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

    func testCalendarNeverLetsModelFilterEvents() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:home) }
        let store = Store(root:home.appendingPathComponent("notes"),backups:home.appendingPathComponent("copies"))
        try FileManager.default.createDirectory(at:store.root,withIntermediateDirectories:true)
        let c = Week.calendar
        let now = c.startOfDay(for:Date())
        let week = Week(now)
        let i = (c.component(.weekday,from:now)+5)%7
        var rows = (0..<15).map { n in
            Booking(title:"短标题 \(n)",start:now,end:now,eventID:"item-\(n)").row()
        }
        let overnight = Booking(title:"临时安排",start:c.date(bySettingHour:23,minute:0,second:0,of:now)!,
                                end:c.date(byAdding:.hour,value:26,to:now)!,eventID:"night")
        rows.append(overnight.row())
        rows.append(Booking(title:"生日",start:now,end:now,eventID:"birthday").row())
        try await store.importBookings(rows,now:now) { tasks in
            XCTAssertEqual(tasks.count,17)
            return nil
        }
        let e = try store.load(week).note.entries[i]
        XCTAssertEqual(e.tasks.count,17)
        XCTAssertTrue(e.tasks.contains { $0.name == "23:00–次日02:00 临时安排" })
        XCTAssertTrue(e.focus.isEmpty)
        rows.append(Booking(title:"新日程",start:now,end:now,eventID:"new").row())
        try await store.importBookings(rows,now:now) { $0.last?.id }
        let updated = try store.load(week).note.entries[i]
        XCTAssertEqual(updated.tasks.count,18)
        XCTAssertEqual(updated.focus,"新日程")
        XCTAssertEqual(updated.tasks.filter { $0.starred == true }.count,1)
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
        var duplicate = row
        duplicate["event"] = "second-source"
        let rows = [row,row,duplicate,["date":tomorrow,"name":"08:30–24:00 PPMS2","label":"PPMS2"]]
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

    func testEventDrivenScheduleChanges() async throws {
        let (diary,store) = try calendarFixture()
        diary.calendarEnabled = true
        let date = diary.week.iso(diary.index)
        var row = ["event":"meeting","date":date,"name":"14:00–15:55 例会","label":"例会"]
        try await store.importBookings([row]) { $0.first?.id }
        let file = store.backups.deletingLastPathComponent().appendingPathComponent("CalendarImports.json")
        let ids = try XCTUnwrap(try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any])
        try JSONEncoder().encode(ids.mapValues { _ in date }).write(to:file)
        diary.read(diary.date)
        diary.monitorWeek { false }
        row["name"] = "14:00–15:55 项目例会"
        row["label"] = "项目例会"
        diary.receiveCalendar([row])
        for _ in 0..<80 where diary.entry.focus != "项目例会" { try await Task.sleep(for:.milliseconds(20)) }
        XCTAssertEqual(diary.entry.focus,"项目例会")
        XCTAssertEqual(diary.entry.tasks.map(\.name),["14:00–15:55 项目例会"])
        row["name"] = "15:00–16:55 项目例会"
        try await store.importBookings([row])
        diary.read(diary.date)
        XCTAssertEqual(diary.entry.tasks.map(\.name),["15:00–16:55 项目例会"])
        XCTAssertEqual(diary.entry.tasks.first?.starred,true)
        diary.entry.tasks[0].name = "手动标题"
        let saved = await diary.flush()
        XCTAssertTrue(saved)
        row["name"] = "16:00–17:55 项目例会"
        try await store.importBookings([row])
        diary.read(diary.date)
        XCTAssertEqual(diary.entry.tasks.map(\.name),["手动标题"])
    }

    func testRescheduleAcrossDaysAndWeeks() async throws {
        let (_,store) = try calendarFixture()
        let week = Week(Week.calendar.date(from:DateComponents(year:2026,month:12,day:24))!)
        let next = Week(week.day(7))
        let now = week.day(3)
        var row = ["event":"move","date":week.iso(3),"name":"09:00–10:00 实验","label":"实验"]
        try await store.importBookings([row],now:now) { $0.first?.id }
        row["date"] = week.iso(5)
        try await store.importBookings([row],now:now)
        let moved = try store.load(week).note.entries
        XCTAssertTrue(moved[3].tasks.isEmpty)
        XCTAssertEqual(moved[3].focus,"")
        XCTAssertEqual(moved[5].focus,"实验")
        row["date"] = next.iso(0)
        row["name"] = "12:00–13:00 实验"
        try await store.importBookings([row],now:now)
        try await store.importBookings([row],now:now)
        XCTAssertTrue(try store.load(week).note.entries[5].tasks.isEmpty)
        let target = try store.load(next).note.entries[0]
        XCTAssertEqual(target.tasks.map(\.name),["12:00–13:00 实验"])
        XCTAssertEqual(target.tasks.first?.starred,true)
    }

    func testAllDayKeepsManualChoices() async throws {
        let diary = try fixture()
        diary.entry.focus = "整理报告"
        diary.entry.type = "Supportive"
        diary.entry.tasks = [PlanItem(name:"记录",type:"Sup")]
        diary.calendarEnabled = true
        let day = diary.week.iso(diary.index)
        diary.receiveCalendar([
            ["date":day,"name":"冬至","label":"冬至","allDay":"true","event":"a"],
            ["date":day,"name":"冬至","label":"冬至","allDay":"true","event":"b"],
            ["date":day,"name":"14:00–15:00 EBL","label":"EBL"]])
        XCTAssertEqual(diary.dayLabels[day],["冬至"])
        await diary.applyCalendar()
        XCTAssertFalse(diary.calendarRows.isEmpty)
        let ok = await diary.flush()
        XCTAssertTrue(ok)
        await diary.applyCalendar()
        await diary.checkWeek()
        XCTAssertEqual(diary.entry.tasks.map(\.name),["14:00–15:00 EBL","记录"])
        XCTAssertEqual(diary.entry.focus,"整理报告")
        XCTAssertEqual(diary.entry.type,"Supportive")
    }

    func testCompletingStarredTaskKeepsFixedColumns() async throws {
        let diary = try fixture()
        diary.entry.tasks = [
            PlanItem(name:"核对本周的实验安排并整理下一阶段的工作计划",type:"Core",starred:true),
            PlanItem(name:"归档",type:"Sup")
        ]
        let board = TaskBoard(diary:diary,html:try XCTUnwrap(TaskBoard.html))
        let bridge = board.makeCoordinator()
        let web = board.makeView(bridge)
        defer { TaskBoard.dismantleNSView(web,coordinator:bridge) }
        web.frame = NSRect(x:0,y:0,width:356,height:320)
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("!!document.querySelector('.task .star')")) as? Bool == true { break }
            try await Task.sleep(for:.milliseconds(40))
        }
        let result = try await web.evaluateJavaScript("""
        (()=>{
          const row=document.querySelector('.task')
          const short=document.querySelectorAll('.task')[1]
          const edit=short.querySelector('.edit')
          const range=document.createRange()
          range.selectNodeContents(edit)
          const end=range.getClientRects()[0]
          const hit=dx=>document.elementFromPoint(end.right+dx,end.top+end.height/2)
          if(hit(8)!==edit||hit(14)!==short.querySelector('.name'))return false
          hit(8).click()
          if(short.classList.contains('done'))return false
          hit(14).click()
          if(!short.classList.contains('done'))return false
          hit(14).click()
          const rect=sel=>row.querySelector(sel).getBoundingClientRect()
          const pos=()=>[rect('.star').left,rect('.star').top,rect('.name').width,rect('.name').height].join()
          if(!row.matches('.featured')||document.querySelectorAll('.featured').length!==1)return false
          const before=pos()
          row.querySelector('.check').click()
          const star=row.querySelector('.star'),time=row.querySelector('.time')
          if(time.hidden||!time.textContent||pos()!==before||getComputedStyle(star).opacity!=='1')return false
          if(rect('.star').right>rect('.time').left||rect('.time').right>rect('.type').left)return false
          row.querySelector('.check').click()
          return time.hidden&&pos()===before&&star.getAttribute('aria-pressed')==='true'
        })()
        """)
        XCTAssertEqual(result as? Bool,true)
    }

    func testDayBadgeWithoutExtraRow() async throws {
        let diary = try fixture()
        diary.dayLabels = [diary.week.iso(diary.index):["冬至","冬至","出差"]]
        diary.entry.focus = "组会"
        let board = TaskBoard(diary:diary,html:try XCTUnwrap(TaskBoard.html))
        let bridge = board.makeCoordinator()
        let web = board.makeView(bridge)
        defer { TaskBoard.dismantleNSView(web,coordinator:bridge) }
        web.frame = NSRect(x:0,y:0,width:356,height:210)
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("!!document.querySelector('.day')")) as? Bool == true { break }
            try await Task.sleep(for:.milliseconds(40))
        }
        let result = try await web.evaluateJavaScript("""
        (()=>{
          const b=$('allDay')
          if(b.hidden||b.textContent!=='冬至+1'||tasks.length||$('priority').value!=='组会')return false
          b.click()
          popup.querySelector('button').click()
          return tasks.length===1 && tasks[0].name==='冬至' && b.textContent==='出差' && $('priority').value==='组会'
        })()
        """)
        XCTAssertEqual(result as? Bool,true)
    }

    func testDayAndWeekNavigation() async throws {
        let diary = try fixture()
        let calendar = Week.calendar
        let start = try XCTUnwrap(calendar.date(from:DateComponents(year:2026,month:12,day:31,hour:12)))
        for (id,offset) in [("next",1),("prev",-1),("nextWeek",7),("prevWeek",-7),("today",0),("ArrowLeft",-1),("ArrowRight",1)] {
            let date = offset < 0 ? calendar.date(byAdding:.day,value:1,to:start)! : start
            diary.read(date)
            let target = id == "today" ? Date() : calendar.date(byAdding:.day,value:offset,to:date)!
            let board = TaskBoard(diary:diary,html:try XCTUnwrap(TaskBoard.html))
            let bridge = board.makeCoordinator()
            let web = board.makeView(bridge)
            defer { TaskBoard.dismantleNSView(web,coordinator:bridge) }
            web.frame = NSRect(x:0,y:0,width:356,height:210)
            for _ in 0..<100 {
                if (try? await web.evaluateJavaScript("!!document.querySelector('.day')")) as? Bool == true { break }
                try await Task.sleep(for:.milliseconds(40))
            }
            let hit = try await web.evaluateJavaScript("""
            (()=>{
              const key='\(id)'
              const b=document.getElementById(key),r=b?.getBoundingClientRect()
              window.originalPage=document.getElementById('page')
              window.oldRevision=native.revision
              if(key.startsWith('Arrow')){
                const send=(el,opts={})=>el.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true,...opts}))
                for(const field of [draft,note,$('priority')])if(!send(field))return false
                for(const opt of ['metaKey','ctrlKey','shiftKey','altKey','isComposing']){
                  if(!send(document.body,{[opt]:true}))return false
                }
                return !send(document.body)
              }
              const ok=b.contains(document.elementFromPoint(r.left+r.width/2,r.top+r.height/2))
              b.click()
              return ok
            })()
            """)
            XCTAssertEqual(hit as? Bool,true,id)
            for _ in 0..<50 where diary.date == date { try await Task.sleep(for:.milliseconds(20)) }
            XCTAssertTrue(calendar.isDate(diary.date,inSameDayAs:target),id)
            let key = diary.week.iso(diary.index)
            diary.drafts[key] = ("目标日草稿","Sup")
            board.updateView(web,bridge:bridge)
            let kept = try await web.evaluateJavaScript("""
            (()=>{
              window.webkit.messageHandlers.rhythm.postMessage({revision:window.oldRevision,action:'note',text:'过期消息'})
              return window.originalPage===$('page') && iso(day)==='\(key)' &&
                     draft.value==='目标日草稿' && data().kind==='Sup' && note.value===native.note
            })()
            """)
            XCTAssertEqual(kept as? Bool,true,id)
            try await Task.sleep(for:.milliseconds(50))
            XCTAssertNotEqual(diary.entry.actual,"过期消息")
        }
    }

    func testWeekLabelWidths() async throws {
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
        let result = try await web.evaluateJavaScript("""
        (()=>{
          const names=['PPMS2','SQUID','XAFS','PPMS2','EBL','项目讨论','PPMS2']
          names.forEach((v,i)=>data(shift(monday(day),i)).focus=v)
          calendar()
          const selected=document.querySelector('.day[aria-pressed=true]')
          const other=shift(day,day.getDay()===0?-1:1)
          for(const date of [day,other,shift(day,7)]){
            markToday(date)
            const marked=document.querySelectorAll('.day[aria-current=date]')
            const expected=iso(monday(date))===iso(monday(day))
            if(marked.length!==(expected?1:0)||selected.getAttribute('aria-pressed')!=='true')return false
            if(expected&&(marked[0].dataset.date!==iso(date)||getComputedStyle(marked[0].firstChild).boxShadow==='none'))return false
          }
          markToday()
          const labels=[...document.querySelectorAll('.day small')]
          const sizes=labels.map(el=>{
            const w=el.getBoundingClientRect().width
            const copy=el.cloneNode(true)
            copy.style.cssText='position:absolute;max-width:none;width:max-content;visibility:hidden'
            el.after(copy)
            const natural=copy.getBoundingClientRect().width
            copy.remove()
            return [el.textContent,w,natural,getComputedStyle(el).fontSize]
          })
          const ok=labels.length===7 && sizes.every(([name,w,natural],i)=>natural<=w&&labels[i].parentElement.title.includes(name))
          return (ok?'OK ':'CLIPPED ')+JSON.stringify(sizes)
        })()
        """)
        let widths = try XCTUnwrap(result as? String)
        print("Week widths",widths)
        XCTAssertTrue(widths.hasPrefix("OK"),widths)
    }

    func testAllDayAcrossCalendarsAndDates() throws {
        let diary = try fixture()
        let c = Week.calendar, today = Week.calendar.startOfDay(for:diary.date)
        let end = c.date(byAdding:.day,value:1,to:today)!
        let holiday = ["CHRISTMAS DAY","圣诞节","Christmas Day","Christmas Day"].map {
            Booking(title:$0,start:today,end:end,allDay:true)
        }
        let travel = Booking(title:"出差",start:c.date(byAdding:.day,value:-1,to:today)!,
                             end:c.date(byAdding:.day,value:1,to:end)!,allDay:true)
        let timed = Booking(title:"圣诞节",start:today,end:end)
        diary.receiveCalendar((holiday+[travel,timed]).flatMap { $0.rows(from:today) })
        XCTAssertEqual(diary.dayLabels[diary.week.iso(diary.index)],["圣诞节","出差"])
        XCTAssertEqual(diary.dayLabels.count,2)
        XCTAssertEqual(diary.calendarRows.map { $0["name"] },["00:00–24:00 圣诞节"])
    }

    func testDragSurfaceLeavesControlsInteractive() async throws {
        let diary = try fixture()
        diary.entry.tasks = [PlanItem(name:"示例任务",type:"Core")]
        let board = TaskBoard(diary:diary,html:try XCTUnwrap(TaskBoard.html))
        let bridge = board.makeCoordinator()
        let web = board.makeView(bridge)
        defer { TaskBoard.dismantleNSView(web,coordinator:bridge) }
        web.frame = NSRect(x:0,y:0,width:356,height:320)
        let surface = try XCTUnwrap(bridge.dragSurface)
        func draggable(_ x: CGFloat,_ y: CGFloat) -> Bool {
            let point = surface.convert(NSPoint(x:x,y:y),to:web)
            return web.hitTest(web.convert(point,to:web.superview)) === surface
        }
        for _ in 0..<70 {
            if draggable(20,20) { break }
            try await Task.sleep(for:.milliseconds(40))
        }
        XCTAssertTrue(draggable(20,20))
        XCTAssertTrue(draggable(142,20))
        XCTAssertTrue(draggable(265,5))
        XCTAssertTrue(draggable(20,111))
        XCTAssertTrue(draggable(180,300))
        let result = try await web.evaluateJavaScript("""
        Array.from(document.querySelectorAll('header button,#week>button,.day,.task,#priority,#note,.composer')).map(el=>{
          const r=el.getBoundingClientRect()
          return [r.left+r.width/2,r.top+r.height/2]
        })
        """)
        let points = try XCTUnwrap(result as? [[Double]])
        XCTAssertGreaterThan(points.count,15)
        for p in points { XCTAssertFalse(draggable(p[0],p[1]),"Intercepted control at \(p)") }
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

        let toggled = try await web.evaluateJavaScript("""
        (()=>{
          draft.value='保留草稿'
          draft.dispatchEvent(new Event('input'))
          kind.click()
          if(kind.textContent!=='Sup'||!popup.hidden||kind.querySelector('svg'))return false
          kind.click()
          return kind.textContent==='Core'&&popup.hidden&&draft.value==='保留草稿'&&tasks.length===0
        })()
        """)
        XCTAssertEqual(toggled as? Bool,true)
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
