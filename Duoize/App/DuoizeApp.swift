import SwiftUI

@main
struct DuoizeApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { model.open($0) }       // "Open in Duoize" from Files or a browser
                #if targetEnvironment(simulator)
                .task { await model.walkThrough() }
                #endif
        }
    }
}
