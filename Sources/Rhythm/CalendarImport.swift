import Foundation
import CryptoKit

private func digest(_ value: String) -> String {
    Data(SHA256.hash(data:Data(value.utf8))).base64EncodedString()
}

private struct CalendarReceipt: Codable {
    let date: String
    let nameHash: String?
    var ignored: Bool?
}

extension Store {
    // Keep a receipt outside the vault. A deleted or renamed checkbox must stay
    // deleted or renamed when EventKit reports the same occurrence again.
    func importBookings(_ rows: [[String:String]], now: Date = Date(),
                        pick: (([PlanItem]) async -> UUID?)? = nil) async throws {
        var ranking = [(Week,Int,[String:String])]()
        let file = backups.deletingLastPathComponent().appendingPathComponent("CalendarImports.json")
        let fm = FileManager.default
        var receipts = [String:CalendarReceipt]()
        if fm.fileExists(atPath:file.path) {
            let data = try Data(contentsOf:file)
            if let legacy = try? JSONDecoder().decode([String:String].self,from:data) {
                receipts = legacy.mapValues { CalendarReceipt(date:$0,nameHash:nil) }
            } else {
                receipts = try JSONDecoder().decode([String:CalendarReceipt].self,from:data)
            }
        }
        let book = (try? readBook()) ?? PreferenceBook()
        let today = Week.calendar.startOfDay(for:now)
        let cutoff = Week(Week.calendar.date(byAdding:.day,value:-30,to:today)!).iso(0)
        receipts = receipts.filter { $0.value.date >= cutoff }
        func key(_ text: String) -> String {
            text.uppercased().replacingOccurrences(of:"–",with:"-").replacingOccurrences(of:"—",with:"-")
                .filter { !$0.isWhitespace }
        }
        let window = (0..<7).map { Week.calendar.date(byAdding:.day,value:$0,to:today)! }
        for day in window {
            let week = Week(day), index = (Week.calendar.component(.weekday,from:day)+5)%7
            let date = week.iso(index)
            let candidates = rows.filter { $0["date"] == date && $0["allDay"] != "true" }
            var seen = Set<String>()
            var next = [(id:String,name:String,label:String)]()
            for row in candidates {
                guard let name = row["name"], let label = row["label"], !label.isEmpty,
                      !name.isEmpty, !name.contains(where:\.isNewline) else { continue }
                let id = digest(row["event"] ?? (date+" "+key(name)))
                guard seen.insert(id).inserted else { continue }
                if let old = receipts[id] {
                    if old.ignored == true { continue }
                    if old.date != date {
                        guard let hash = old.nameHash, let source = window.first(where: {
                            Week($0).iso((Week.calendar.component(.weekday,from:$0)+5)%7) == old.date
                        }), try moveBooking(from:source,hash:hash,to:week,index:index,name:name,label:label,book:book) else { continue }
                        receipts[id] = CalendarReceipt(date:date,nameHash:digest(name))
                        try JSONEncoder().encode(receipts).write(to:file,options:.atomic)
                        continue
                    }
                    if old.nameHash == digest(name) { continue }
                }
                next.append((id,name,label))
            }
            guard !next.isEmpty else { continue }
            let base = try load(week)
            var entry = base.note.entries[index]
            var existing = Set(entry.tasks.map { key($0.name) })
            var labels = [String:String]()
            var changed = false
            for (id,name,label) in next {
                let receipt = CalendarReceipt(date:date,nameHash:digest(name))
                if let old = receipts[id] {
                    // Legacy receipts only recorded a date. Accept an exact match or
                    // a unique, starred title expanded in the very same time slot.
                    if old.nameHash != nil || !entry.tasks.contains(where:{ $0.name == name }) {
                        let matches: [Int]
                        if let hash = old.nameHash {
                            matches = entry.tasks.indices.filter { digest(entry.tasks[$0].name) == hash }
                        } else {
                            guard name.hasSuffix(" "+label) else { continue }
                            let slot = String(name.dropLast(label.count))
                            guard !slot.isEmpty, candidates.filter({ $0["name"]?.hasPrefix(slot) == true }).count == 1,
                                  !entry.focus.isEmpty, label.hasSuffix(entry.focus), book.aliases[label] == nil else { continue }
                            matches = entry.tasks.indices.filter { entry.tasks[$0].name.hasPrefix(slot) }
                            guard let i = matches.first, entry.tasks[i].starred == true,
                                  entry.tasks[i].name == slot+entry.focus else { continue }
                        }
                        guard matches.count == 1, let i = matches.first, !entry.tasks[i].done else { continue }
                        let previous = entry.tasks[i].name
                        guard !entry.tasks.indices.contains(where:{ $0 != i && key(entry.tasks[$0].name) == key(name) }),
                              !candidates.contains(where:{ $0["name"] == previous }) else { continue }
                        if entry.tasks[i].starred == true && entry.focus == PreferenceBook.title(previous) {
                            entry.focus = book.aliases[label] ?? label
                        }
                        existing.remove(key(previous))
                        entry.tasks[i].name = name
                        existing.insert(key(name))
                    }
                    guard entry.tasks.filter({ $0.name == name }).count == 1 else { continue }
                    receipts[id] = receipt
                    changed = true
                    continue
                }
                changed = true
                let duplicate = existing.contains(key(name)) || existing.contains(key(label))
                // A pre-existing manual task is not owned by this calendar event.
                receipts[id] = duplicate ? CalendarReceipt(date:date,nameHash:nil,ignored:true) : receipt
                if duplicate { continue }
                labels[name] = label
                existing.insert(key(name))
                let task = PlanItem(name:name,type:"Core")
                if entry.type.isEmpty { entry.type = "Core" }
                entry.tasks.insert(task,at:entry.tasks.firstIndex { $0.type == "Sup" } ?? entry.tasks.endIndex)
            }
            guard changed else { continue }
            try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            if entry != base.note.entries[index] {
                _ = try save(base,day:index,entry:entry)
                if !labels.isEmpty && entry.focus.isEmpty && !entry.tasks.contains(where:{ $0.starred == true }) {
                    ranking.append((week,index,labels))
                }
            }
            try JSONEncoder().encode(receipts).write(to:file,options:.atomic)
        }
        // Persist every event before consulting the model. A missing model or
        // concurrent manual edit can only prevent a star, never the import.
        let choose = pick ?? { await FocusPicker.pick($0,book:book) }
        for (week,index,labels) in ranking {
            guard let base = try? load(week) else { continue }
            var entry = base.note.entries[index]
            guard entry.focus.isEmpty, !entry.tasks.contains(where:{ $0.starred == true }),
                  let id = await choose(entry.tasks),
                  let i = entry.tasks.firstIndex(where:{ $0.id == id && !$0.done }) else { continue }
            entry.tasks[i].starred = true
            let title = labels[entry.tasks[i].name] ?? PreferenceBook.title(entry.tasks[i].name)
            entry.focus = book.aliases[title] ?? title
            _ = try? save(base,day:index,entry:entry)
        }
    }

    // Write the destination first. Never remove the original on a conflict,
    // an ambiguous match, or when the task has nested Markdown.
    private func moveBooking(from day: Date, hash: String, to week: Week, index: Int,
                             name: String, label: String, book: PreferenceBook) throws -> Bool {
        let origin = try load(Week(day))
        let source = (Week.calendar.component(.weekday,from:day)+5)%7
        var old = origin.note.entries[source]
        let matches = old.tasks.indices.filter { digest(old.tasks[$0].name) == hash }
        guard matches.count == 1, let i = matches.first, !old.tasks[i].done else { return false }
        let slot = origin.note.plans[source].slots[i]
        guard slot.end == slot.index+1 else { return false }
        let destination = origin.week.id == week.id ? origin : try load(week)
        var updated = destination.note.entries[index]
        var item = old.tasks.remove(at:i)
        let title = PreferenceBook.title(item.name)
        item.name = name
        if item.starred == true {
            if old.focus == title { old.focus = "" }
            if updated.focus.isEmpty && !updated.tasks.contains(where:{ $0.starred == true }) {
                updated.focus = book.aliases[label] ?? label
            } else { item.starred = nil }
        }
        guard !updated.tasks.contains(where:{ $0.name == name || $0.name == label }) else { return false }
        if updated.type.isEmpty { updated.type = "Core" }
        let insert = item.type == "Core" ? updated.tasks.firstIndex(where:{ $0.type == "Sup" }) : nil
        updated.tasks.insert(item,at:insert ?? updated.tasks.endIndex)
        let saved = try save(destination,day:index,entry:updated)
        let current = origin.url == saved.url ? saved : origin
        guard current.note.entries[source] == origin.note.entries[source] else { throw Problem("原计划已有修改") }
        _ = try save(current,day:source,entry:old)
        return true
    }
}
