import SwiftUI

/// The app being worked on, whatever step it's at.
struct StageView: View {
    @EnvironmentObject private var model: AppModel
    var tall = true
    var corner: CGFloat = 0         // room the clock and camera take at the top right (folded Duo)

    var body: some View {
        switch model.stage {
        case .empty: empty
        case .checking:
            ProgressView().controlSize(.large).tint(Theme.accent).frame(maxWidth: .infinity, minHeight: 260)
                .accessibilityLabel("Checking the app")
        case .ready(let report): ready(report)
        case .working(let report, let done): working(report, done)
        case .done(let app): finished(app)
        case .failed(let message):
            notice("exclamationmark.triangle.fill", .orange, "That didn't work", message)
        }
    }

    // MARK: Steps

    private var empty: some View {
        VStack(alignment: .leading, spacing: 18) {
            DuoPicture().frame(height: tall ? 230 : 150).padding(.trailing, corner).padding(.vertical, 8)
            VStack(alignment: .leading, spacing: 8) {
                Text("Make an app fill your Duo").font(.title2.weight(.bold)).foregroundStyle(.white)
                Text("Pick an unsigned IPA and get back the same app without the black bars. Your original stays as it is.")
                    .font(.body).foregroundStyle(Theme.text2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func ready(_ r: AppReport) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            header(image: r.icon.flatMap(UIImage.init(data:)), name: r.name, detail: [r.version, Words.size(r.size)])
            switch r.kind {
            case .blocked(let why):
                note("lock.fill", .orange, why)
            case .ready:
                note("checkmark.circle.fill", Theme.accent, "This app was already made for the Duo. If its layout still looks wrong, you can add the size fix below.")
                settings(style: false)
            case .simple:
                note("checkmark.circle.fill", Theme.accent, "Good to go. \(builtWith(r))It should open full screen.")
                settings(style: true)
            case .older:
                note("wand.and.stars", Theme.accent, "This is an older app\(r.builtWith.isEmpty ? "" : ", built for iOS \(r.builtWith)"). Duoize will add a small helper so it still opens. Older apps are more likely to have a quirk or two.")
                settings(style: true, sizeFix: false)
            case .duoized:
                note("slider.horizontal.3", Theme.accent, "Change a setting, then make it again and reinstall it.")
                settings(style: true)
            }
        }
    }

    private func working(_ r: AppReport, _ done: Double) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            header(image: r.icon.flatMap(UIImage.init(data:)), name: r.name, detail: [r.version, Words.size(r.size)])
            VStack(alignment: .leading, spacing: 10) {
                ProgressView(value: done).tint(Theme.accent)
                Text("\(Int(done * 100))%").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.text2)
            }
        }
    }

    private func finished(_ app: DuoApp) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            header(image: UIImage(contentsOfFile: app.icon.path), name: app.name, detail: [app.version, Words.size(app.url.fileSize)])
            note("checkmark.circle.fill", Theme.accent, "Ready. Share it to FlareStore to sign and install it. It's also in Files, in the Duoize folder.")
            Button { model.adjust(app) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(Theme.accent).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Doesn't look right?").font(.headline).foregroundStyle(.white)
                        Text("Try other settings").font(.subheadline).foregroundStyle(Theme.text2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.text3)
                }
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Pieces

    private func builtWith(_ r: AppReport) -> String { r.builtWith.isEmpty ? "" : "It was built for iOS \(r.builtWith). " }

    private func header(image: UIImage?, name: String, detail: [String]) -> some View {
        HStack(spacing: 16) {
            AppIconView(image: image)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.title2.weight(.bold)).foregroundStyle(.white).lineLimit(2)
                Text(detail.filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.text2)
            }
            Spacer(minLength: 0)
        }
        .padding(.trailing, corner)
        .frame(minHeight: corner > 0 ? 104 : 72, alignment: .top)       // the cards below start under the clock and camera
    }

    private func note(_ icon: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 24)
            Text(text).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    private func notice(_ icon: String, _ color: Color, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(color)
            Text(title).font(.title2.weight(.bold)).foregroundStyle(.white)
            Text(text).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 24).padding(.trailing, corner)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func settings(style: Bool, sizeFix: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if style {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Screen", selection: $model.options.style) {
                        Text("Whole screen").tag(ScreenStyle.whole)
                        Text("Clear of camera").tag(ScreenStyle.clear)
                    }
                    .pickerStyle(.segmented)
                    Text(model.options.style == .whole ? "Edge to edge. Best for most apps."
                                                       : "Leaves the strip with the camera and clock empty. Pick this if buttons end up under the camera.")
                        .font(.subheadline).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if style && sizeFix { Divider().overlay(Color(white: 0.2)) }
            if sizeFix {
                Toggle(isOn: $model.options.screenFix) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Fix the app's size").font(.headline).foregroundStyle(.white)
                        Text("Turn this on if the app opens full screen but its content stays small or cut off.")
                            .font(.subheadline).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Theme.accent)
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

/// The buttons at the bottom: always the one obvious next step.
struct StageButtons: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            switch model.stage {
            case .empty: choose("Choose IPA")
            case .checking: EmptyView()
            case .failed: choose("Choose another IPA")
            case .ready(let r):
                if case .blocked = r.kind { choose("Choose another IPA") } else {
                    Button("Cancel") { model.reset() }.buttonStyle(QuietButtonStyle()).frame(maxWidth: 120)
                    Button("Make it fill the Duo") { model.start() }.buttonStyle(MainButtonStyle())
                        .disabled(r.kind == .ready && !model.options.screenFix)
                        .opacity(r.kind == .ready && !model.options.screenFix ? 0.4 : 1)
                }
            case .working: Button("Stop") { model.cancel() }.buttonStyle(QuietButtonStyle())
            case .done(let app):
                Button("New") { model.reset() }.buttonStyle(QuietButtonStyle()).frame(maxWidth: 120)
                Button { ShareSheet.present(app.url) } label: { Label("Share to install", systemImage: "square.and.arrow.up") }.buttonStyle(MainButtonStyle())
            }
        }
        .padding(.top, 12)
    }

    private func choose(_ title: String) -> some View {
        Button(title) { model.choose() }.buttonStyle(MainButtonStyle())
    }
}
