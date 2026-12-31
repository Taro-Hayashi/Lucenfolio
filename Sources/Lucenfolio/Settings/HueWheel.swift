import SwiftUI

/// 色相環。リングをドラッグ（またはクリック）して色相を選び、中央にテーマ色のプレビューを出す
struct HueWheel: View {
    @Binding var hue: Double
    var size: CGFloat = 170
    private let ringWidth: CGFloat = 22

    private var stops: [Color] {
        (0...12).map { Color(hue: Double($0) / 12, saturation: 0.8, brightness: 0.95) }
    }

    var body: some View {
        let radius = size / 2 - ringWidth / 2
        let angle = hue / 180 * .pi
        let center = CGPoint(x: size / 2, y: size / 2)
        ZStack {
            Circle()
                .strokeBorder(AngularGradient(colors: stops, center: .center, startAngle: .zero, endAngle: .degrees(360)), lineWidth: ringWidth)
            preview.frame(width: size - ringWidth * 2 - 16)
            Circle()
                .fill(Color(hue: hue / 360, saturation: 0.8, brightness: 0.95))
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .shadow(radius: 1.5)
                .frame(width: ringWidth - 4, height: ringWidth - 4)
                .position(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { value in
                let dx = value.location.x - center.x
                let dy = value.location.y - center.y
                var degrees = atan2(dy, dx) * 180 / .pi
                if degrees < 0 { degrees += 360 }
                hue = degrees.rounded()
            }
        )
    }

    /// テーマ色がどう見えるかの小さな見本
    private var preview: some View {
        ZStack {
            Circle().fill(Theme.background)
            VStack(spacing: 6) {
                Text("Aa").font(.title2.bold()).foregroundStyle(Theme.text)
                Capsule().fill(Theme.selected).frame(width: 48, height: 8)
                Capsule().fill(Theme.accent).frame(width: 32, height: 6)
            }
        }
    }
}
