import SwiftUI

// Uncompressed height = actual stack + any space lost by the two scrollable views.
// Measuring only the stack would prevent a full window from growing.
private struct ContentSize: PreferenceKey {
    static var defaultValue: [String:CGFloat] = [:]
    static func reduce(value: inout [String:CGFloat], nextValue: () -> [String:CGFloat]) {
        value.merge(nextValue(),uniquingKeysWith:{ _,new in new })
    }
}
private extension View {
    func measure(_ key: String, desired: CGFloat? = nil) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key:ContentSize.self,value:[
                key:desired.map { max(0,$0-proxy.size.height) } ?? proxy.size.height
            ])
        })
    }
}

struct Panel: View {
    @State private var noteHeight: CGFloat = 44
    @ObservedObject var diary: Diary
    var desktop = false
    let accent = Color(red: 0.88, green: 0.31, blue: 0.17)
    let names = Array("一二三四五六日")
    var title: String {
        let c = Week.calendar.dateComponents([.month, .day], from: diary.date)
        return "\(c.month!) 月 \(c.day!) 日"
    }
    var tools: some View {
        HStack(spacing: 9) {
            Image(systemName: "waveform.path.ecg").font(.system(size: 20, weight: .bold)).foregroundStyle(accent)
            Text("Rhythm").font(.system(size: 19, weight: .bold, design: .rounded))
            Spacer()
            Button("今天") { diary.navigate(Date()) }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(.secondary.opacity(0.09), in: Capsule())
            Menu {
                Button("立即保存") { diary.save() }.keyboardShortcut("s").disabled(!diary.dirty)
                Button("重新读取周记") { diary.navigate(diary.date) }
                Button("在访达中显示周记") {
                    if let url = diary.snapshot?.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }.disabled(diary.snapshot?.original == nil)
                Divider()
                Button("退出 Rhythm") { diary.navigate(nil) }
            } label: { Image(systemName:"ellipsis.circle").font(.system(size: 17)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }
    var dateBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 23, weight: .semibold, design: .rounded))
            Text("星期" + String(names[diary.index])).foregroundStyle(.secondary)
            Spacer()
            Button { diary.navigate(diary.week.day(diary.index-7)) } label: {
                Image(systemName: "chevron.left").frame(width: 18, height: 20)
            }.accessibilityLabel("上一周")
            Text(String(diary.week.id.suffix(3))).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            Button { diary.navigate(diary.week.day(diary.index+7)) } label: {
                Image(systemName: "chevron.right").frame(width: 18, height: 20)
            }.accessibilityLabel("下一周")
        }.buttonStyle(.plain)
    }
    var strip: some View {
        HStack(spacing: 5) {
            ForEach(0..<7,id: \.self) { i in
                let day = diary.week.day(i)
                let selected = i == diary.index
                let kind = selected ? diary.entry.type : diary.snapshot?.note.entries[i].type ?? ""
                let label = kind == "Supportive" ? "Sup" : kind
                let tint: Color = kind == "Rest" ? .indigo : kind == "Supportive" ? .teal : kind == "Core" ? accent : .secondary
                Button { diary.navigate(day) } label: {
                    VStack(spacing: 4) {
                        Text(String(names[i])).font(.system(size: 11)).opacity(selected ? 0.94 : 0.6)
                        Text(String(Week.calendar.component(.day,from:day))).font(.system(size: 16,weight:.semibold,design:.rounded))
                        Text(label.isEmpty ? "–" : label).font(.system(size:11,weight:.semibold))
                    }
                    .frame(maxWidth:.infinity).padding(.vertical,7)
                    .foregroundStyle(selected ? Color.white : tint)
                    .background(selected ? tint : tint.opacity(0.09),in:RoundedRectangle(cornerRadius:14))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(diary.week.iso(i))
            }
        }.animation(.easeOut(duration:0.16),value:diary.index)
    }
    var dayTypes: some View {
        HStack(spacing: 2) {
            ForEach(["Core","Supportive","Rest"],id:\.self) { type in
                let on = diary.entry.type == type
                let color = type == "Core" ? accent : type == "Rest" ? Color.indigo : Color.teal
                Button { diary.entry.type = on ? "" : type } label: {
                    HStack(spacing: 6) {
                        Image(systemName: type == "Core" ? "sun.max.fill" : type == "Rest" ? "moon.stars.fill" : "leaf.fill")
                            .foregroundStyle(color)
                        Text(type).fontWeight(on ? .semibold : .medium)
                    }.font(.system(size: 12, design: .rounded))
                    .frame(maxWidth:.infinity).padding(.vertical,8)
                    .background(on ? color.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:10))
                    .foregroundStyle(on ? color : .secondary).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(3).background(.secondary.opacity(0.065),in:RoundedRectangle(cornerRadius:12))
    }
    @ViewBuilder var editor: some View {
        if desktop {
            if diary.snapshot?.note.plans[diary.index].supported == true, let html = TaskBoard.html {
                TaskBoard(diary:diary,html:html).id(diary.revision)
                    .frame(minHeight:128,idealHeight:diary.planHeight,maxHeight:diary.planHeight)
                    .measure("plan",desired:diary.planHeight)
                    .clipShape(RoundedRectangle(cornerRadius:16))
            } else {
                Text("无法加载计划，请检查周记的 Core 和 Supportive 分区或重新安装。")
                    .foregroundStyle(.orange)
            }
            VStack(alignment:.leading,spacing:6) {
                if !diary.entry.focus.isEmpty { Text("原计划 · " + diary.entry.focus).foregroundStyle(.secondary).textSelection(.enabled) }
                if !diary.entry.status.isEmpty { Text("原随手记 · " + diary.entry.status).foregroundStyle(.secondary).textSelection(.enabled) }
                Label("笔记",systemImage:"square.and.pencil").font(.headline)
                ZStack(alignment:.topLeading) {
                    if diary.entry.actual.isEmpty {
                        Text("记录进展、想法或感受…").foregroundStyle(.tertiary).padding(.leading,5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text:$diary.entry.actual).scrollContentBackground(.hidden)
                        .accessibilityLabel("当日笔记")
                }.font(.system(size:14))
                .frame(minHeight:44,idealHeight:noteHeight,maxHeight:noteHeight)
                .measure("notes",desired:noteHeight)
                .background(alignment:.topLeading) {
                    Text(verbatim:diary.entry.actual + "\u{200B}")
                        .font(.system(size:14)).frame(maxWidth:.infinity,alignment:.leading)
                        .padding(.horizontal,5).fixedSize(horizontal:false,vertical:true)
                        .measure("text").hidden().accessibilityHidden(true)
                }
            }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.white,in:RoundedRectangle(cornerRadius:14))
        } else {
            Button("打开桌面计划") { diary.showDesktop() }
                .buttonStyle(.borderedProminent)
        }
    }
    var footer: some View {
        HStack {
            Label("Obsidian · " + diary.week.id, systemImage:"book.closed")
            Spacer()
            if !diary.error.isEmpty {
                Label("未保存",systemImage:"exclamationmark.circle").foregroundStyle(.red)
            } else if diary.needsSave {
                Label("正在保存…",systemImage:"arrow.triangle.2.circlepath")
            } else if diary.saved {
                Label("已自动保存",systemImage:"checkmark.circle.fill").foregroundStyle(Color(red:0.07,green:0.49,blue:0.43))
            } else {
                Label("自动保存",systemImage:"checkmark.circle")
            }
        }.font(.system(size: 11, weight:.medium)).foregroundStyle(.secondary)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            tools
            dateBar.padding(.top,4)
            strip
            if diary.snapshot != nil {
                dayTypes
                editor
                footer
            }
            if !diary.error.isEmpty {
                Text(diary.error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
                HStack {
                    if diary.dirty { Button("重试保存") { diary.save() } }
                    Button("重新读取") { diary.navigate(diary.date) }
                }
            }
            if diary.snapshot == nil { Button("打开桌面计划") { diary.showDesktop() } }
        }.padding(.horizontal,16).padding(.vertical,12)
        .measure("total")
        .onPreferenceChange(ContentSize.self) { sizes in
            guard desktop, let total = sizes["total"], total > 0 else { return }
            let desired = min(16000,max(44,ceil(sizes["text"] ?? 0)+10))
            if noteHeight != desired { noteHeight = desired; return }
            diary.fitDesktop(total + (sizes["plan"] ?? 0) + (sizes["notes"] ?? 0))
        }
        .frame(minWidth:desktop ? 380 : 388,maxWidth:desktop ? .infinity : 388,maxHeight:desktop ? .infinity : nil,alignment:.top)
        .background(Color(nsColor:.windowBackgroundColor))
        .tint(accent).disabled(diary.navigating)
        .alert("周记未能保存",isPresented:Binding(get:{desktop && diary.confirm},set:{diary.confirm = $0})) {
            Button("重试保存") { diary.navigate(diary.pending) }
            Button("放弃草稿",role:.destructive) { diary.discardAndProceed() }
            Button("取消",role:.cancel) {}
        } message: { Text(diary.error) }
    }
}
