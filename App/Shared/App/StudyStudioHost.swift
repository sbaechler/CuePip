import SwiftUI
import SwiftData
import AppKit

enum StudioSeed { case blank, text(String), files([URL]) }

@MainActor
final class StudyServices: NSObject, NSApplicationDelegate {
    static let shared = StudyServices()
    private var controllers = [NSWindowController]()
    weak var workspaceWindow: NSWindow?
    var reopenWorkspace: (() -> Void)?
    var settings: SettingsStore?
    var state: AppState?
    var database: ModelContainer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = Self.shared
        NSUpdateDynamicServices()
        // A test host and a production instance must never compete for the live store or socket.
        if !RuntimeEnvironment.isTestHost,
           let db = Self.shared.database, let state = Self.shared.state {
            let bridge=Self.shared
            AppMCP.shared.attach(AppTools(context:db.mainContext,state:state,presentMain:{
                if let win=bridge.workspaceWindow, win.isVisible || win.isMiniaturized {
                    guard win.attachedSheet == nil else { throw MCPFailure("Finish the open editor before switching pages.") }
                    if win.isMiniaturized { win.deminiaturize(nil) }
                    win.makeKeyAndOrderFront(nil)
                } else if let reopen=bridge.reopenWorkspace { reopen() }
                else { throw MCPFailure("Workspace not ready; open the main window first.") }
                NSApp.activate()
            },presentStudio:{ bridge.show($0) }))
        }
    }

    func applicationWillTerminate(_ notification: Notification) { AppMCP.shared.stop() }

    @objc func collectStudyMaterial(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !files.isEmpty { show(.files(files)); return }
        if let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { show(.text(text)); return }
        error.pointee = "No supported text or document was selected."
    }

    @discardableResult func show(_ seed: StudioSeed = .blank) -> Bool {
        guard let settings, let state, let database else { return false }
        let root = StudioWindow(seed: seed, track: state.track, kind: state.kind, lens: state.currentView)
            .environment(settings).modelContainer(database)
        let win = NSWindow(contentViewController: NSHostingController(rootView: root))
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.title = "CuePip · " + L10n.key("制卡工作室")
        win.setContentSize(NSSize(width: 760, height: 570)); win.center()
        win.isReleasedWhenClosed = false
        let ctl = StudioController(window: win)
        win.delegate = ctl
        ctl.didClose = { [weak self, weak ctl] in self?.controllers.removeAll { $0 === ctl } }
        controllers.append(ctl); ctl.showWindow(nil); win.makeKeyAndOrderFront(nil); NSApp.activate()
        return true
    }
}

@MainActor
private final class StudioController: NSWindowController, NSWindowDelegate {
    var didClose: (() -> Void)?
    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        didClose?()
    }
}
