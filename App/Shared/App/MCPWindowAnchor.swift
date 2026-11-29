import AppKit
import SwiftUI

/// Keep the actual workspace window, not whichever inspector/settings window
/// happens to be key when an external client asks to navigate.
struct MCPWindowAnchor: NSViewRepresentable {
    @Environment(\.openWindow) private var openWindow
    final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { StudyServices.shared.workspaceWindow=window }
        }
    }
    func makeNSView(context:Context) -> Anchor {
        StudyServices.shared.reopenWorkspace={ openWindow(id:"workspace") }
        return Anchor()
    }
    func updateNSView(_ view:Anchor,context:Context) {}
}
