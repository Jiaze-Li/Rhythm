import Foundation

struct PreferenceBook: Codable {
    struct Choice: Codable, Equatable {
        let date: String
        let previous: String
        let selected: String
        enum CodingKeys: String, CodingKey {
            case date = "日期", previous = "原重点", selected = "改选"
        }
    }
    enum CodingKeys: String, CodingKey {
        case aliases = "重点简写", choices = "星标改选"
    }
    var aliases = [String:String]()
    var choices = [Choice]()

    static func title(_ name: String) -> String {
        let pattern = #"^\d{1,2}:\d{2}(?:\s*[–—-]\s*(?:次日|\+\d+天 )?\d{1,2}:\d{2})?\s+"#
        let text = name.replacingOccurrences(of:pattern,with:"",options:.regularExpression)
        return text.isEmpty ? name : text
    }

    func relevant(_ tasks: [PlanItem]) -> [[String:String]] {
        let titles = Set(tasks.filter { !$0.done }.map { Self.title($0.name) })
        return choices.filter { titles.contains($0.previous) && titles.contains($0.selected) }
            .suffix(12).map { ["insteadOf":$0.previous,"preferred":$0.selected] }
    }

    mutating func learn(date: String, old: Entry, new: Entry, manualStar: Bool, manualFocus: Bool) {
        guard let star = new.tasks.first(where:{ $0.starred == true }) else { return }
        let name = Self.title(star.name)
        if manualFocus, new.focus != old.focus {
            let short = new.focus.trimmingCharacters(in:.whitespacesAndNewlines)
            if short == name || short.isEmpty { aliases[name] = nil }
            else if short.count < name.count { aliases[name] = short }
        }
        guard manualStar, let before = old.tasks.first(where:{ $0.starred == true }),
              before.id != star.id else { return }
        let original = Self.title(before.name)
        guard original != name else { return }
        // For a day with several corrections retain only the final choice.
        let first = choices.last(where:{ $0.date == date })?.previous ?? original
        choices.removeAll { $0.date == date }
        if first != name { choices.append(Choice(date:date,previous:first,selected:name)) }
    }
}

extension Store {
    var bookURL: URL { backups.deletingLastPathComponent().appendingPathComponent("Preferences.json") }

    func readBook() throws -> PreferenceBook {
        guard FileManager.default.fileExists(atPath:bookURL.path) else { return PreferenceBook() }
        return try JSONDecoder().decode(PreferenceBook.self,from:Data(contentsOf:bookURL))
    }

    func record(date: String, old: Entry, new: Entry, manualStar: Bool, manualFocus: Bool) throws {
        var book = try readBook()
        let original = book
        book.learn(date:date,old:old,new:new,manualStar:manualStar,manualFocus:manualFocus)
        guard book.aliases != original.aliases || book.choices != original.choices else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        try FileManager.default.createDirectory(at:bookURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        try encoder.encode(book).write(to:bookURL,options:.atomic)
        try updatePreferenceNote(from:original,to:book)
    }
}

extension Store {
    var preferenceNote: URL { root.appendingPathComponent("Rhythm 偏好.md") }

    // Keep one readable copy across weeks. Only replace our exact previous block.
    func updatePreferenceNote(from old: PreferenceBook, to book: PreferenceBook) throws {
        func block(_ value: PreferenceBook) -> String {
            func literal(_ title: String) -> String {
                let ticks = String(repeating:"`",count:1+(title.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0))
                return ticks+" "+title+" "+ticks
            }
            let aliases = value.aliases.keys.sorted().map { "- "+literal($0)+" → "+literal(value.aliases[$0]!) }
            let choices = value.choices.map { "- "+$0.date+"　"+literal($0.previous)+" → "+literal($0.selected) }
            return ["<!-- rhythm-preferences:start -->","## 重点简写",aliases.joined(separator:"\n"),
                    "","## 星标改选",choices.joined(separator:"\n"),"<!-- rhythm-preferences:end -->"].joined(separator:"\n")
        }
        let url = preferenceNote
        let fm = FileManager.default
        if !fm.fileExists(atPath:url.path) {
            let text = "# Rhythm 偏好\n\n> 以下记录由 Rhythm 更新。个人补充可以写在下方的「备注」里。\n\n"+block(book)+"\n\n## 备注\n"
            try Data(text.utf8).write(to:url,options:.withoutOverwriting)
            return
        }
        guard (try url.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true else {
            throw Problem("偏好笔记路径指向链接。")
        }
        let original = try String(contentsOf:url,encoding:.utf8)
        if original.contains(block(book)) { return }
        let parts = original.components(separatedBy:block(old))
        guard parts.count == 2 else { throw Problem("偏好笔记已手动修改，保留原文。") }
        let updated = parts.joined(separator:block(book))
        var issue: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt:url,options:[],error:&issue) { file in
            do {
                guard try String(contentsOf:file,encoding:.utf8) == original else { throw Problem("偏好笔记已更改。") }
                try Data(updated.utf8).write(to:file,options:.atomic)
            } catch { failure = error }
        }
        if let error = failure ?? issue { throw error }
    }
}
