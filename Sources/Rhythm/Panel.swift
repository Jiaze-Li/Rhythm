import SwiftUI

struct Panel: View {
    @ObservedObject var diary: Diary
    @FocusState var activeField: String?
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
                let logged = selected ? diary.entry.recorded : diary.snapshot?.note.entries[i].recorded == true
                Button { diary.navigate(day) } label: {
                    VStack(spacing: 4) {
                        Text(String(names[i])).font(.system(size: 11)).opacity(selected ? 0.94 : 0.6)
                        Text(String(Week.calendar.component(.day,from:day))).font(.system(size: 16,weight:.semibold,design:.rounded))
                        Circle().fill(logged ? (selected ? .white : accent) : .clear).frame(width: 4, height: 4)
                    }
                    .frame(maxWidth:.infinity).padding(.vertical,7)
                    .foregroundStyle(selected ? Color.white : .primary)
                    .background(selected ? accent : Color.clear,in:RoundedRectangle(cornerRadius:14))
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
    func field(_ label: String,_ icon: String,_ hint: String,_ text: Binding<String>) -> some View {
        VStack(alignment: .leading,spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(activeField == label ? accent : .secondary)
                Text(label).fontWeight(.medium).foregroundStyle(.secondary)
            }.font(.system(size: 12))
            TextField(hint,text:text).textFieldStyle(.plain).font(.system(size:15))
                .focused($activeField, equals: label).padding(.vertical,2)
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(.vertical,12).contentShape(Rectangle())
        .onTapGesture { activeField = label }
    }
    var editor: some View {
        VStack(spacing:0) {
            field("计划","scope",diary.entry.type == "Rest" ? "今天想怎么休息？" : "今天做到哪一步就够了？",$diary.entry.focus)
            Divider()
            field("实际记录","pencil.line","今天实际做了什么？",$diary.entry.actual)
            Divider()
            field("随手记","text.bubble","状态、感受，选填",$diary.entry.status)
        }.padding(.horizontal,15)
        .background(Color(nsColor:.textBackgroundColor).opacity(0.82),in:RoundedRectangle(cornerRadius:16))
        .overlay(RoundedRectangle(cornerRadius:16).stroke(.primary.opacity(0.07)))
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
        VStack(alignment:.leading,spacing:14) {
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
        }.padding(20).frame(width:388)
        .background(Color(nsColor:.windowBackgroundColor))
        .tint(accent).disabled(diary.navigating)
        .alert("周记未能保存",isPresented:$diary.confirm) {
            Button("重试保存") { diary.navigate(diary.pending) }
            Button("放弃草稿",role:.destructive) { diary.discardAndProceed() }
            Button("取消",role:.cancel) {}
        } message: { Text(diary.error) }
    }
}
