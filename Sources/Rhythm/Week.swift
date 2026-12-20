import Foundation

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Entry: Equatable {
    var type = ""
    var focus = ""
    var actual = ""
    var status = ""
    var tasks: [PlanItem] = []
    var recorded: Bool { self != Entry() }
}

struct Week {
    static var calendar: Calendar {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = .current
        return c
    }
    static let names = ["Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday"]
    let start: Date
    init(_ date: Date) {
        start = Self.calendar.dateInterval(of: .weekOfYear, for: date)!.start
    }
    func day(_ index: Int) -> Date { Self.calendar.date(byAdding: .day, value: index, to: start)! }
    func iso(_ index: Int) -> String {
        let c = Self.calendar.dateComponents([.year,.month,.day], from: day(index))
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    func short(_ i: Int) -> String { iso(i).suffix(5).replacingOccurrences(of: "-", with: ".") }
    func heading(_ i: Int) -> String { "## \(Self.names[i]) · \(short(i))" }
    var id: String {
        String(format: "%04d-W%02d", Self.calendar.component(.yearForWeekOfYear, from: start),
               Self.calendar.component(.weekOfYear, from: start))
    }
    var filename: String { "\(id) \(short(0))-\(short(6)).md" }

    func blank() throws -> String {
        let options = [["label":"Core","color":"blue"],["label":"Supportive","color":"green"],
                       ["label":"Rest","color":"gray"]]
        let columns: [[String: Any]] = [
            ["id":"day","name":"Day","type":"text","width":120],
            ["id":"date","name":"Date","type":"text","width":80],
            ["id":"type","name":"Type","type":"select","width":130,"options":options],
            ["id":"focus","name":"Main focus","type":"text","width":180],
            ["id":"status","name":"Status","type":"text","width":120]]
        var rows = [[String:Any]]()
        for i in 0..<7 {
            let cells = ["day":Self.names[i],"date":short(i),"type":"","focus":"","status":""]
            rows.append(["id":"day-\(i)", "cells":cells])
        }
        let table: [String:Any] = ["columns":columns,"rows":rows,"sort":NSNull(),"filters":[String:String](),"showFilters":false]
        var lines = ["---","type: weekly","week_start: "+iso(0),"week_end: "+iso(6),"---",
                     "## 本周节奏","```smart-table",try json(table),"```",""]
        for i in 0..<7 {
            lines += ["---",heading(i),"","### Core","- [ ] core1：","\t- ","- [ ] core2：","\t- ",
                      "### Supportive","- [ ] s1：","\t- ","- [ ] s2：","\t- ","- [ ] ","","### Notes","- ",""]
        }
        lines += ["---","## Weekly review","","### 本周完成了什么","","","### 下周调整",""]
        return lines.joined(separator:"\n")
    }
}

private func json(_ object: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes,.sortedKeys]), as: UTF8.self)
}

struct Note {
    private static let marker = "- 实际进展："
    private static let continuation = "  <!-- rhythm --> "
    private(set) var plans: [PlanBlock] = []
    private var lines: [String]
    private var table: [String:Any]
    private var rows: [[String:Any]]
    private let block: Range<Int>
    private let newline: String
    private var positions: [(row: Int, notes: Int, actual: Int?)] = []
    private(set) var entries: [Entry] = []

    init(_ source: String, week: Week) throws {
        let error = Problem("周记格式或日期不匹配，请在 Obsidian 检查。原文件未改动。")
        newline = source.contains("\r\n") ? "\r\n" : "\n"
        let l = source.components(separatedBy:newline)
        lines = l
        guard l.prefix(12).contains("week_start: "+week.iso(0)),
              l.filter({ $0 == "```smart-table" }).count == 1,
              let first = l.firstIndex(of:"```smart-table"),
              let last = l[(first+1)...].firstIndex(of:"```") else { throw error }
        block = (first+1)..<last
        let bytes = Data(l[block].joined(separator:"\n").utf8)
        guard let t = try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
              let r = t["rows"] as? [[String:Any]], r.count == 7 else { throw error }
        table = t
        rows = r
        for i in 0..<7 {
            guard let index = r.firstIndex(where:{ ($0["cells"] as? [String:Any])?["date"] as? String == week.short(i) }),
                  let cells = r[index]["cells"] as? [String:Any],
                  let type = cells["type"] as? String, let focus = cells["focus"] as? String,
                  let status = cells["status"] as? String,
                  let h = l.firstIndex(of:week.heading(i)), h > last,
                  l.lastIndex(of:week.heading(i)) == h else { throw error }
            let end = l[(h+1)...].firstIndex(where:{ $0.hasPrefix("## ") }) ?? l.count
            let section = l[(h+1)..<end]
            guard let notes = section.firstIndex(of:"### Notes"), section.lastIndex(of:"### Notes") == notes else { throw error }
            let matches = l[(notes+1)..<end].indices.filter { l[$0].hasPrefix(Self.marker) }
            guard matches.count <= 1 else { throw error }
            var actual = matches.first.map { String(l[$0].dropFirst(Self.marker.count)) } ?? ""
            if let start = matches.first {
                for line in l[(start+1)..<end].prefix(while: { $0.hasPrefix(Self.continuation) }) {
                    actual += "\n" + line.dropFirst(Self.continuation.count)
                }
            }
            let plan = PlanBlock(l,section:(h+1)..<notes)
            plans.append(plan)
            positions.append((index,notes,matches.first))
            entries.append(Entry(type:type,focus:focus,actual:actual,status:status,tasks:plan.slots.map(\.item)))
        }
    }

    mutating func retainIDs(from previous: [Entry]) throws {
        guard entries == previous else { throw Problem("写入后的周记无法完整还原，原文件未改动。") }
        entries = previous
    }

    func updating(_ i: Int, with entry: Entry, types: [String]? = nil) throws -> String {
        var l = lines
        let p = positions[i], old = entries[i]
        if old.actual != entry.actual {
            let start = p.actual ?? p.notes+1
            let count = p.actual == nil ? 0 : old.actual.components(separatedBy:"\n").count
            let parts = entry.actual.components(separatedBy:"\n")
            let replacement = entry.actual.isEmpty ? [] : [Self.marker + parts[0]] + parts.dropFirst().map { Self.continuation + $0 }
            l.replaceSubrange(start..<(start+count),with:replacement)
        }
        if old.tasks != entry.tasks {
            try plans[i].apply(entry.tasks,old:old.tasks,to:&l)
        }
        if let types, types.count != 7 { throw Problem("周类型数据不完整。") }
        if old.type != entry.type || old.focus != entry.focus || old.status != entry.status ||
            (types != nil && types != entries.map(\.type)) {
            var copy = table, r = rows
            var cells = r[p.row]["cells"] as! [String:Any]
            cells["type"] = entry.type
            cells["focus"] = entry.focus
            cells["status"] = entry.status
            r[p.row]["cells"] = cells
            if let types {
                for (day,type) in types.enumerated() where day != i && entries[day].type != type {
                    let row = positions[day].row
                    var other = r[row]["cells"] as! [String:Any]
                    other["type"] = type
                    r[row]["cells"] = other
                }
            }
            copy["rows"] = r
            l.replaceSubrange(block,with:[try json(copy)])
        }
        return l.joined(separator:newline)
    }
}
