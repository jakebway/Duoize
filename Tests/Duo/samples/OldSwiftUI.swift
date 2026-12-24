import SwiftUI

@main struct OldSwiftUI: App {
    var body: some Scene {
        WindowGroup {
            GeometryReader { g in
                Color.orange.ignoresSafeArea().overlay(Text("\(Int(g.size.width)) x \(Int(g.size.height))").font(.largeTitle))
                    .onChange(of: g.size, initial: true) { _, s in
                        let i = g.safeAreaInsets
                        let line = "layout view=\(Int(s.width + i.leading + i.trailing))x\(Int(s.height + i.top + i.bottom))\n"
                        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("report.txt")
                        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                        try? (old + line).write(to: url, atomically: true, encoding: .utf8)
                    }
            }
        }
    }
}
