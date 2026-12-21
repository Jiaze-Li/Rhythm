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
    }
}
