import Foundation
import CryptoKit

extension Store {
    // Keep a receipt outside the vault. A deleted or renamed checkbox must stay
    // deleted or renamed when EventKit reports the same occurrence again.
    func importBookings(_ rows: [[String:String]], now: Date = Date()) throws {
        let file = backups.deletingLastPathComponent().appendingPathComponent("CalendarImports.json")
        let fm = FileManager.default
        var receipts = fm.fileExists(atPath:file.path)
            ? try JSONDecoder().decode([String:String].self,from:Data(contentsOf:file)) : [:]
        let today = Week.calendar.startOfDay(for:now)
        let cutoff = Week(Week.calendar.date(byAdding:.day,value:-30,to:today)!).iso(0)
        receipts = receipts.filter { $0.value >= cutoff }
        func key(_ text: String) -> String {
            text.uppercased().replacingOccurrences(of:"–",with:"-").replacingOccurrences(of:"—",with:"-")
                .filter { !$0.isWhitespace }
        }
        for offset in 0..<7 {
            let day = Week.calendar.date(byAdding:.day,value:offset,to:today)!
            let week = Week(day), index = (Week.calendar.component(.weekday,from:day)+5)%7
            let date = week.iso(index)
            let candidates = rows.filter { $0["date"] == date }
            var identifiers = [String]()
            var next = [[String:String]]()
            for row in candidates {
                guard let name = row["name"], let label = row["label"], !label.isEmpty,
                      !name.isEmpty, !name.contains(where:\.isNewline) else { continue }
                let identity = row["event"] ?? (date+" "+key(name))
                let id = Data(SHA256.hash(data:Data(identity.utf8))).base64EncodedString()
                guard receipts[id] == nil, !identifiers.contains(id) else { continue }
                identifiers.append(id)
                next.append(row)
            }
            guard !next.isEmpty else { continue }
            let base = try load(week)
            var entry = base.note.entries[index]
            for row in next {
                guard let name = row["name"], let label = row["label"] else { continue }
                let names = [key(name),key(label)]
                if entry.tasks.contains(where:{ names.contains(key($0.name)) }) { continue }
                var task = PlanItem(name:name,type:"Core")
                if entry.focus.isEmpty && !entry.tasks.contains(where:{ $0.starred == true }) {
                    entry.focus = label
                    task.starred = true
                }
                if entry.type.isEmpty { entry.type = "Core" }
                entry.tasks.insert(task,at:entry.tasks.firstIndex { $0.type == "Sup" } ?? entry.tasks.endIndex)
            }
            try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            if entry != base.note.entries[index] {
                _ = try save(base,day:index,entry:entry)
            }
            for id in identifiers { receipts[id] = date }
            try JSONEncoder().encode(receipts).write(to:file,options:.atomic)
        }
    }
}
