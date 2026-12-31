import SwiftUI

/// ホストしているNSWindowを透過可能にする
struct WindowConfigurator: NSViewRepresentable {
    let state: WindowState

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { configure(view.window) }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        state.hostWindow = window
        if window.tabbingMode != .disallowed { window.tabbingMode = .disallowed }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.styleMask.insert(.fullSizeContentView)
    }
}
