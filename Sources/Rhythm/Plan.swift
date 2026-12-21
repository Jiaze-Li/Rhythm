import Foundation

struct PlanItem: Codable, Equatable {
    var id = UUID()
    var name: String
    var type: String
    var done = false
    var time = ""
    var starred: Bool?
    static let starMarker = " <!-- rhythm:focus -->"

    static func == (a: Self, b: Self) -> Bool {
        a.name == b.name && a.type == b.type && a.done == b.done && a.time == b.time &&
        (a.starred == true) == (b.starred == true)
    }

    var valid: Bool {
        ["Core","Sup"].contains(type) && !name.trimmingCharacters(in:.whitespaces).isEmpty &&
        !name.contains(where: \.isNewline) &&
        (time.isEmpty || (done && time.range(of:"^([01][0-9]|2[0-3]):[0-5][0-9]$",options:.regularExpression) != nil))
    }
    var markdown: String {
        let text = "- [" + (done ? "x" : " ") + "] " + name + (time.isEmpty ? "" : " ⏱ " + time)
        return text + (starred == true ? Self.starMarker : "")
    }
}

struct PlanBlock {
    struct Slot {
        let index: Int
        let end: Int
        let item: PlanItem
    }
    var slots: [Slot] = []
    var ends: [String:Int] = [:]
    var supported: Bool { ends.count == 2 }

    init(_ lines: [String], section: Range<Int>) {
        for (type,heading) in [("Core","### Core"),("Sup","### Supportive")] {
            let heads = section.filter { lines[$0].trimmingCharacters(in:.whitespaces) == heading }
            guard heads.count == 1, let start = heads.first else { continue }
            var end = ((start+1)..<section.upperBound).first { lines[$0].hasPrefix("### ") || lines[$0] == "---" } ?? section.upperBound
            while end > start+1 && lines[end-1].isEmpty { end -= 1 }
            ends[type] = end
            for i in (start+1)..<end {
                let line = lines[i]
                guard ["- [ ] ","- [x] ","- [X] "].contains(String(line.prefix(6))) else { continue }
                var name = String(line.dropFirst(6))
                let starred = name.hasSuffix(PlanItem.starMarker)
                if starred { name.removeLast(PlanItem.starMarker.count) }
                let done = !line.hasPrefix("- [ ]")
                if !done && ["","core1：","core2：","s1：","s2："].contains(name.trimmingCharacters(in:.whitespaces)) { continue }
                var time = ""
                if done, let r = name.range(of:" ⏱ ([01][0-9]|2[0-3]):[0-5][0-9]$",options:.regularExpression) {
                    time = String(name.suffix(5))
                    name.removeSubrange(r)
                }
                let item = PlanItem(name:name,type:type,done:done,time:time,starred:starred ? true : nil)
                guard item.valid else { continue }
                var next = i+1
                while next < end && (lines[next].hasPrefix("\t") || lines[next].hasPrefix("  ")) { next += 1 }
                slots.append(Slot(index:i,end:next,item:item))
            }
        }
    }

    func apply(_ items: [PlanItem], old: [PlanItem], to lines: inout [String]) throws {
        guard supported, items.allSatisfy(\.valid), Set(items.map(\.id)).count == items.count,
              old.count == slots.count else { throw Problem("计划格式不匹配，未改动周记。") }
        let original = Dictionary(uniqueKeysWithValues:zip(old.map(\.id),slots))
        let surviving = Set(items.map(\.id))
        var changes: [(Range<Int>,[String])] = []
        for (type,end) in ends {
            // Anchor unchanged rows so unrelated Markdown stays in place. New and
            // restored tasks are inserted before their next surviving neighbour.
            var cursor = -1
            var pending = [String]()
            var anchored = Set<UUID>()
            for item in items where item.type == type {
                if let slot = original[item.id], slot.item.type == type, slot.index > cursor {
                    let line = item == slot.item ? lines[slot.index] : item.markdown
                    changes.append((slot.index..<(slot.index+1),pending + [line]))
                    pending.removeAll()
                    cursor = slot.index
                    anchored.insert(item.id)
                } else {
                    pending.append(item.markdown)
                    if let source = original[item.id] { pending += lines[(source.index+1)..<source.end] }
                }
            }
            if !pending.isEmpty { changes.append((end..<end,pending)) }
            for (prior,slot) in zip(old,slots) where prior.type == type && !anchored.contains(prior.id) {
                // Move nested notes with a moved checkbox, preserve them on deletion.
                let limit = surviving.contains(prior.id) ? slot.end : slot.index+1
                changes.append((slot.index..<limit,[]))
            }
        }
        for (range,replacement) in changes.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            lines.replaceSubrange(range,with:replacement)
        }
    }
}
