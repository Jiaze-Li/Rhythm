import SwiftUI

// Only the non-interactive date title is a drag handle.
private struct DragHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with:event) }
    }
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct DesktopCard: View {
    @ObservedObject var diary: Diary
    var body: some View {
        Group {
            if diary.snapshot != nil, let html = TaskBoard.html {
                TaskBoard(diary:diary,html:html).id(diary.revision)
                    .disabled(diary.navigating)
                    .overlay(alignment:.topLeading) { DragHandle().frame(width:160,height:40) }
            } else {
                VStack(alignment:.leading,spacing:14) {
                    Text("Rhythm").font(.headline)
                    Text(diary.error.isEmpty ? "无法加载桌面卡片，请重新安装。" : diary.error)
                    Button("重新读取周记") { diary.navigate(diary.date) }
                }.padding()
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius:18))
        .onChange(of:diary.planHeight,initial:true) { _,height in diary.fitDesktop(height) }
        .alert("周记未能保存",isPresented:$diary.confirm) {
            Button("重试保存") { diary.navigate(diary.pending) }
            Button("放弃草稿",role:.destructive) { diary.discardAndProceed() }
            Button("取消",role:.cancel) {}
        } message: { Text(diary.error) }
    }
}

struct Panel: View {
    @ObservedObject var diary: Diary
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("Rhythm",systemImage:"waveform.path.ecg").font(.headline)
                Spacer()
                Text(diary.week.id).foregroundStyle(.secondary)
            }
            if !diary.error.isEmpty { Text(diary.error).foregroundStyle(.red) }
            Button("显示卡片") { diary.showDesktop() }
            Toggle("放在桌面层",isOn:Binding(get:{diary.onDesktop},set:{_ in diary.toggleLayer()}))
            Divider()
            Button("今天") { diary.navigate(Date()); diary.showDesktop() }
            Button(diary.needsSave ? "立即保存" : "已自动保存") { diary.save() }.disabled(!diary.dirty)
            Button("重新读取周记") { diary.navigate(diary.date) }
            Button("在访达中显示周记") {
                if let url = diary.snapshot?.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }.disabled(diary.snapshot?.original == nil)
            Divider()
            Button("退出 Rhythm") { diary.navigate(nil) }
        }.padding(16).frame(width:235,alignment:.leading).buttonStyle(.link)
        .tint(Color(red:0.04,green:0.39,blue:0.36)).disabled(diary.navigating)
    }
}
