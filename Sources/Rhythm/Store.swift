import Foundation

struct Snapshot {
    let week: Week
    let url: URL
    let original: Data?
    let note: Note
    // Keep original positions for undo across autosaves on this day.
    var session: (day: Int, source: Note)? = nil
}

struct Store {
    let root: URL
    let backups: URL
    private let fm = FileManager.default

    func load(_ week: Week) throws -> Snapshot {
        var failed = false
        guard let files = fm.enumerator(at:root, includingPropertiesForKeys:nil,options:[.skipsHiddenFiles,.skipsPackageDescendants],
                                        errorHandler:{ _,_ in failed = true; return false }) else {
            throw Problem("无法读取 01 Daily，请检查目录权限。")
        }
        var matches = [URL]()
        for case let url as URL in files where url.pathExtension == "md" {
            if url.lastPathComponent.hasPrefix(week.id) { matches.append(url) }
        }
        guard !failed else { throw Problem("部分文件夹无法读取，请检查权限。") }
        guard matches.count <= 1 else { throw Problem("找到多份 \(week.id) 周记，请先在 Obsidian 确认。") }
        let end = week.iso(6)
        let folder = String(end.prefix(4))+"年/"+String(Int(end.dropFirst(5).prefix(2))!)+"月"
        let url = matches.first ?? root.appendingPathComponent(folder).appendingPathComponent(week.filename)
        let original = try matches.first.map { try Data(contentsOf:$0) }
        let source: String
        if let original {
            guard let s = String(data:original,encoding:.utf8) else { throw Problem("周记编码不是 UTF-8。") }
            source = s
        } else { source = try week.blank() }
        return Snapshot(week:week,url:url,original:original,note:try Note(source,week:week))
    }

    func save(_ base: Snapshot, day: Int, entry: Entry, types: [String]? = nil) throws -> Snapshot {
        let source = base.session.flatMap { $0.day == day ? $0.source : nil } ?? base.note
        let text = try source.updating(day,with:entry,types:types)
        var parsed = try Note(text,week:base.week)
        var expected = base.note.entries
        if let types {
            for i in expected.indices { expected[i].type = types[i] }
        }
        expected[day] = entry
        try parsed.retainIDs(from:expected)
        let data = Data(text.utf8)
        let conflict = Problem("周记已在别处更改。草稿已保留，请先复制草稿，再切换日期处理冲突。")
        let latest = try load(base.week)
        guard latest.url.standardizedFileURL.path == base.url.standardizedFileURL.path, latest.original == base.original else { throw conflict }
        try fm.createDirectory(at:base.url.deletingLastPathComponent(),withIntermediateDirectories:true)
        var coordination: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt:base.url,options:[],error:&coordination) { url in
            do {
                if let original = base.original {
                    guard try Data(contentsOf:url) == original else { throw conflict }
                    try fm.createDirectory(at:backups,withIntermediateDirectories:true)
                    let name = base.week.id+"-"+UUID().uuidString+".md"
                    try original.write(to:backups.appendingPathComponent(name),options:.withoutOverwriting)
                    try data.write(to:url,options:.atomic)
                } else {
                    try data.write(to:url,options:.withoutOverwriting)
                }
            } catch { failure = error }
        }
        if let error = failure ?? coordination { throw error }
        return Snapshot(week:base.week,url:base.url,original:data,note:parsed,session:(day,source))
    }
}
