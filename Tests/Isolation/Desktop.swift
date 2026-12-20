// Test substitutes for the desktop and note storage. No AppKit or real files.
import Foundation

struct Logger {
    init(subsystem: String, category: String) {}
    func notice(_ message: String) {}
}
protocol NSApplicationDelegate {}
protocol NSPopoverDelegate: AnyObject {}

@MainActor let NSApp = NSApplication()
@MainActor final class NSApplication {
    enum TerminateReply { case terminateNow, terminateLater }
    func reply(toApplicationShouldTerminate: Bool) {}
    var mainMenu: NSMenu?
    var activations = 0
    func activate(ignoringOtherApps: Bool) { activations += 1 }
}
class NSText: NSObject {
    @objc func cut(_ sender: Any?) {}
    @objc func copy(_ sender: Any?) {}
    @objc func paste(_ sender: Any?) {}
    @objc func selectAll(_ sender: Any?) {}
}
final class NSMenu {
    init(title: String = "") {}
    var submenu: NSMenu?
    @discardableResult func addItem(withTitle: String, action: Selector?, keyEquivalent: String) -> NSMenu { self }
}
struct NSImage { init(systemSymbolName: String, accessibilityDescription: String) {} }
@MainActor final class NSStatusBar {
    static let system = NSStatusBar()
    let button: Button? = Button()
    func statusItem(withLength: Int) -> NSStatusBar { self }
}
enum NSStatusItem { static let variableLength = 0 }
final class Button {
    var image: NSImage?
    var toolTip: String?
    weak var target: NSObject?
    var action: Selector?
    let bounds = 0
}
final class NSPopover {
    enum Behavior { case transient }
    enum Edge { case minY }
    weak var delegate: NSPopoverDelegate?
    var behavior = Behavior.transient
    var contentViewController: NSHostingController?
    var isShown = false
    var shows = 0
    func show(relativeTo: Int, of: Button, preferredEdge: Edge) { shows += 1; isShown = true }
    func performClose(_ sender: Any?) { isShown = false }
}
final class NSHostingController {
    init(rootView: Panel) {}
    var view: NSHostingController { self }
    var window: NSHostingController? { self }
    var forcedKeys = 0
    func makeKey() { forcedKeys += 1 }
}
struct Panel { let diary: Diary }
final class Desktop {
    var restores = 0
    func applicationInactive() {}
    func addAppMenu(to menu: NSMenu) {}
    func restoreIfNeeded() { restores += 1 }
    func start(_ diary: Diary) { diary.read(Date()) }
}
final class Diary {
    var snapshot: Int? { reads == 0 ? nil : reads }
    var confirm = false
    var dirty = false
    var needsSave: Bool { dirty }
    var navigating = false
    var saves = 0
    func save() { saves += 1 }
    func flush() async -> Bool { !dirty }
    var reads = 0
    func read(_ date: Date) { reads += 1 }
}

@main struct Replay {
    @MainActor static func main() {
        let delegate = Delegate()
        delegate.applicationDidFinishLaunching(Notification(name: .init("launch")))
        let panel = delegate.popover
        let launchShows = panel.shows
        let handled = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        let forcedKeys = panel.contentViewController?.forcedKeys ?? 0
        print("launch=\(launchShows) reopen=\(panel.shows - launchShows) activate=\(NSApp.activations) makeKey=\(forcedKeys) allowDefault=\(handled)")
        guard delegate.desktop.restores == 1, panel.shows == 0, NSApp.activations == 0, forcedKeys == 0, !handled else { exit(1) }
        guard let button = delegate.item.button, let action = button.action,
              let target = button.target, target.responds(to: action) else { exit(2) }
        target.perform(action)
        guard panel.isShown, delegate.diary.reads == 1 else { exit(3) }
        print("manual activate=\(NSApp.activations) makeKey=\(panel.contentViewController?.forcedKeys ?? 0)")
        guard NSApp.activations == 0, panel.contentViewController?.forcedKeys == 0 else { exit(4) }
        delegate.diary.dirty = true
        for _ in 0..<1000 {
            guard !delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true),
                  panel.isShown else { exit(5) }
            target.perform(action)
            guard !panel.isShown else { exit(6) }
            guard !delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false),
                  !panel.isShown else { exit(7) }
            target.perform(action)
            guard panel.isShown, delegate.diary.reads == 1 else { exit(8) }
        }
        guard panel.shows == 1001, NSApp.activations == 0,
              panel.contentViewController?.forcedKeys == 0 else { exit(9) }
        delegate.applicationDidResignActive(Notification(name: .init("resign")))
        guard !panel.isShown, delegate.diary.dirty else { exit(10) }
        guard panel.delegate === delegate else { exit(11) }
        delegate.popoverWillClose(Notification(name: .init("close")))
        guard delegate.diary.saves == 1,
              delegate.applicationShouldTerminate(NSApp) == .terminateLater else { exit(12) }
        delegate.diary.dirty = false
        guard delegate.applicationShouldTerminate(NSApp) == .terminateNow else { exit(13) }
        print("1000 manual cycles and deactivation passed without reloading dirty data")
    }
}
