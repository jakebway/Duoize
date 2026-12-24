import SwiftUI

/// The app's look: OLED black, soft greys and one mint accent.
enum Theme {
    static let accent = Color(red: 0.36, green: 0.93, blue: 0.72)
    static let bg = Color.black
    static let card = Color(white: 0.09)
    static let cardHi = Color(white: 0.15)
    static let text2 = Color(white: 0.66)
    static let text3 = Color(white: 0.46)
    static let radius: CGFloat = 26
}

struct MainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
    }
}

struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Theme.cardHi.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule())
    }
}

struct AppIconView: View {
    let image: UIImage?
    var size: CGFloat = 72
    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Theme.cardHi; Image(systemName: "app.dashed").font(.system(size: size * 0.42)).foregroundStyle(Theme.text2) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// An open Duo with a small app inside that grows to fill it: what Duoize does, in one picture.
struct DuoPicture: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var full = false

    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, g.size.height * 1.42), h = w / 1.42, r = w * 0.075
            ZStack {
                RoundedRectangle(cornerRadius: r, style: .continuous).fill(Color(white: 0.05))
                RoundedRectangle(cornerRadius: r * 0.72, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.accent, Color(red: 0.20, green: 0.55, blue: 0.95)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: full ? w * 0.94 : w * 0.40, height: full ? h * 0.915 : h * 0.80)
                Rectangle().fill(.black.opacity(0.16)).frame(width: 1.5, height: h * 0.915)
                RoundedRectangle(cornerRadius: r, style: .continuous).stroke(Color(white: 0.34), lineWidth: 2)
            }
            .frame(width: w, height: h)
            .frame(width: g.size.width, height: g.size.height)
        }
        .onAppear {
            if still { full = true } else { withAnimation(.spring(duration: 1.1, bounce: 0.18).delay(0.5)) { full = true } }
        }
        .accessibilityHidden(true)
    }
}
