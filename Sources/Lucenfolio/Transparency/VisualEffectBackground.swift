import SwiftUI

/// 磨りガラスの背景。種類は見た目の差が小さいので fullScreenUI に固定し、フォーカスに関係なく常にぼかす
struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .fullScreenUI
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// 設定に応じた背景（磨りガラスまたは素通し）にテーマの背景色を重ねる
struct TransparentBackground: View {
    @AppStorage(SettingsKey.mode) private var mode = TransparencyMode.blur
    @AppStorage(SettingsKey.opacity) private var opacity = 0.4

    var body: some View {
        ZStack {
            if mode == .blur {
                VisualEffectBackground()
            }
            Theme.background.opacity(opacity)
        }
    }
}
