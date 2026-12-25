import SwiftUI

/// One screen. Folded: the current app on top, finished apps below, the main button at the bottom.
/// Open and wide: the current app on the left, finished apps on the right (or one centered column while there are none).
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        GeometryReader { geo in
            // On the folded Duo the system keeps a strip on the trailing edge for the camera and clock. Content below them may
            // use it; only the top corner has to stay clear.
            let strip = geo.safeAreaInsets.trailing > 30 ? geo.safeAreaInsets.trailing : 0
            let wide = geo.size.width > 720
            let twoColumns = wide && !model.apps.isEmpty        // nothing to list yet: one centered column
            let corner = wide ? 0 : strip
            ZStack {
                Theme.bg.ignoresSafeArea()
                if twoColumns {
                    HStack(spacing: 28) {
                        VStack(spacing: 0) {
                            title
                            ScrollView { StageView(tall: geo.size.height > 600).padding(.vertical, 12) }.scrollBounceBehavior(.basedOnSize)
                            StageButtons()
                        }
                        .frame(maxWidth: 460)
                        ScrollView { FinishedList().padding(.top, 84).padding(.bottom, 24) }      // starts under the clock and camera
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 28).padding(.vertical, 16)
                } else {
                    VStack(spacing: 0) {
                        title.padding(.trailing, corner)
                        ScrollView {
                            VStack(spacing: 26) {
                                StageView(tall: geo.size.height > 640, corner: corner)
                                FinishedList()
                            }
                            .padding(.top, 8).padding(.bottom, 20)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        StageButtons()
                    }
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 12)
                    .frame(width: geo.size.width + strip)
                    .frame(width: geo.size.width, alignment: .leading)
                }
            }
        }
        .onChange(of: phase) { _, now in if now == .active { model.refresh() } }
    }

    private var title: some View {
        HStack {
            Text("Duoize").font(.system(size: 32, weight: .bold, design: .rounded)).foregroundStyle(.white)
            Spacer(minLength: 0)
        }
        .frame(height: 44)
    }
}

/// Apps made so far. Tap one to share it again, press and hold for more.
struct FinishedList: View {
    @EnvironmentObject private var model: AppModel
    @State private var deleting: DuoApp?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.apps.isEmpty {
                Text("Your Duo apps").font(.title3.weight(.bold)).foregroundStyle(.white)
                ForEach(model.apps) { app in
                    Button { model.show(app) } label: { row(app) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button { ShareSheet.present(app.url) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                            Button { model.adjust(app) } label: { Label("Try other settings", systemImage: "slider.horizontal.3") }
                            Button(role: .destructive) { deleting = app } label: { Label("Delete", systemImage: "trash") }
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog("Delete this IPA?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { app in
            Button("Delete \(app.name)", role: .destructive) { model.delete(app) }
        } message: { _ in Text("If the app is installed, it stays on your iPhone.") }
    }

    private func row(_ app: DuoApp) -> some View {
        HStack(spacing: 14) {
            AppIconView(image: UIImage(contentsOfFile: app.icon.path), size: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                Text([app.version, Words.size(app.url.fileSize)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.text2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

enum Words {
    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
