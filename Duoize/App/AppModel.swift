import SwiftUI
import UniformTypeIdentifiers

/// A finished app in Duoize's folder.
struct DuoApp: Codable, Identifiable, Equatable {
    var file: String                // name inside Documents
    var name: String
    var version: String
    var builtWith: String
    var bundleID: String
    var options: PatchOptions
    var older: Bool                 // got the helper because it was made before scenes
    var date: Date
    var id: String { file }

    var url: URL { Store.documents.appendingPathComponent(file) }
    var icon: URL { Store.icons.appendingPathComponent(file + ".png") }
}

/// Folders and the list of finished apps. The IPAs themselves sit in Files > On My iPhone > Duoize.
enum Store {
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let support = folder(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    static let icons = folder(support.appendingPathComponent("Icons", isDirectory: true))
    static let incoming = folder(FileManager.default.temporaryDirectory.appendingPathComponent("Incoming", isDirectory: true))
    private static let list = support.appendingPathComponent("apps.json")

    private static func folder(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Apps deleted in the Files app drop off the list by themselves.
    static func load() -> [DuoApp] {
        guard let data = try? Data(contentsOf: list), let all = try? JSONDecoder().decode([DuoApp].self, from: data) else { return [] }
        return all.filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    static func save(_ apps: [DuoApp]) { try? JSONEncoder().encode(apps).write(to: list, options: .atomic) }

    static func fileName(for report: AppReport) -> String {
        let clean = report.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters)).joined()
            .trimmingCharacters(in: .whitespaces)
        return (clean.isEmpty || clean.hasPrefix(".") ? "App" : clean) + (report.version.isEmpty ? "" : " " + report.version) + " Duo.ipa"
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Stage: Equatable {
        case empty
        case checking
        case ready(AppReport)
        case working(AppReport, Double)
        case done(DuoApp)
        case failed(String)
    }

    @Published private(set) var stage: Stage = .empty
    @Published private(set) var apps = Store.load()
    @Published var options = PatchOptions()

    private var source: URL?                    // the IPA being looked at
    private var stop: StopFlag?

    init() {
        // Anything left over from an earlier run is no longer needed.
        for f in (try? FileManager.default.contentsOfDirectory(at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        where f.lastPathComponent.hasPrefix("work-") || f.lastPathComponent == "Incoming" { try? FileManager.default.removeItem(at: f) }
        try? FileManager.default.createDirectory(at: Store.incoming, withIntermediateDirectories: true)
    }

    var busy: Bool { switch stage { case .checking, .working: return true; default: return false } }

    // MARK: Choosing

    func choose() {
        let ipa = UTType(filenameExtension: "ipa") ?? .data
        FilePicker.present(types: [ipa, .data, .item]) { [weak self] in self?.open($0) }
    }

    func open(_ url: URL) {
        guard !busy else { return }
        stage = .checking
        forgetSource()
        Task {
            do {
                let mine = try await Task.detached(priority: .userInitiated) { () -> URL in
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let copy = Store.incoming.appendingPathComponent(UUID().uuidString + ".ipa")
                    // A file iOS already copied for us is moved, so a big app is never on the phone twice.
                    if url.path.hasPrefix(FileManager.default.temporaryDirectory.path) || url.path.contains("/Documents/Inbox/") {
                        try FileManager.default.moveItem(at: url, to: copy)
                    } else {
                        try FileManager.default.copyItem(at: url, to: copy)
                    }
                    return copy
                }.value
                await look(at: mine)
            } catch { fail(error) }
        }
    }

    /// Goes back to a finished app to try other settings. It works on the finished IPA, so the original isn't needed.
    func adjust(_ app: DuoApp) {
        guard !busy else { return }
        stage = .checking
        forgetSource()
        Task { await look(at: app.url) }
    }

    private func look(at url: URL) async {
        do {
            let report = try await Task.detached(priority: .userInitiated) { try Patcher.inspect(url) }.value
            source = url
            if case .duoized(let used) = report.kind { options = used } else { options = PatchOptions() }
            withAnimation(.snappy) { stage = .ready(report) }
        } catch {
            source = url
            fail(error)
        }
    }

    // MARK: Making

    func start() {
        guard case .ready(let report) = stage, let source else { return }
        let options = options, flag = StopFlag()
        let helper = Bundle.main.url(forResource: "DuoHelper", withExtension: "bin")
        let made = Store.incoming.appendingPathComponent(UUID().uuidString + "-new.ipa")
        stop = flag
        withAnimation(.snappy) { stage = .working(report, 0) }
        UIApplication.shared.isIdleTimerDisabled = true
        let background = UIApplication.shared.beginBackgroundTask()
        Task {
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                UIApplication.shared.endBackgroundTask(background)
            }
            do {
                try await Task.detached(priority: .userInitiated) { [weak self] in
                    var shown = 0.0
                    try Patcher.patch(source, to: made, options: options, helper: helper) { p in
                        if p - shown >= 0.01 || p >= 1 {
                            shown = p
                            Task { @MainActor in self?.moved(to: p) }
                        }
                        return !flag.stopped
                    }
                }.value
                finish(report, made, options)
            } catch is CancellationError {
                withAnimation(.snappy) { stage = .ready(report) }
            } catch {
                try? FileManager.default.removeItem(at: made)
                fail(error)
            }
        }
    }

    func cancel() { stop?.stopped = true }

    private func moved(to p: Double) {
        if case .working(let r, let old) = stage, p > old { stage = .working(r, p) }
    }

    private func finish(_ report: AppReport, _ made: URL, _ used: PatchOptions) {
        let older: Bool
        switch report.kind {
        case .older: older = true
        case .duoized: older = apps.first { $0.url == source }?.older ?? false
        default: older = false
        }
        let app = DuoApp(file: Store.fileName(for: report), name: report.name, version: report.version, builtWith: report.builtWith,
                         bundleID: report.bundleID, options: used, older: older, date: Date())
        do {
            _ = try? FileManager.default.removeItem(at: app.url)
            try FileManager.default.moveItem(at: made, to: app.url)
        } catch { return fail(error) }
        _ = try? FileManager.default.removeItem(at: app.icon)
        try? report.icon?.write(to: app.icon)
        apps.removeAll { $0.file == app.file }
        apps.insert(app, at: 0)
        Store.save(apps)
        forgetSource()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.snappy) { stage = .done(app) }
    }

    // MARK: Finished apps

    func show(_ app: DuoApp) {
        guard !busy else { return }
        forgetSource()
        withAnimation(.snappy) { stage = .done(app) }
    }

    func delete(_ app: DuoApp) {
        try? FileManager.default.removeItem(at: app.url)
        try? FileManager.default.removeItem(at: app.icon)
        withAnimation(.snappy) {
            apps.removeAll { $0.id == app.id }
            if stage == .done(app) { stage = .empty }
        }
        Store.save(apps)
    }

    /// Coming back from Files: drop anything that was deleted there.
    func refresh() {
        let kept = apps.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard kept.count != apps.count else { return }
        apps = kept
        Store.save(kept)
        if case .done(let app) = stage, !kept.contains(app) { stage = .empty }
    }

    func reset() {
        guard !busy else { return }
        forgetSource()
        withAnimation(.snappy) { stage = .empty }
    }

    private func fail(_ error: Error) {
        forgetSource()
        withAnimation(.snappy) { stage = .failed(error.localizedDescription) }
    }

    /// The working copy goes as soon as it isn't needed (finished apps and the user's own files are never touched).
    private func forgetSource() {
        if let source, source.path.hasPrefix(Store.incoming.path) { try? FileManager.default.removeItem(at: source) }
        source = nil
    }
}

/// Lets the Stop button reach the copy running in the background.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var stopped: Bool {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

#if targetEnvironment(simulator)
extension AppModel {
    /// For Tests/Duo/check.py: goes to the step named by "-step", using the test IPA. Not in the real app.
    func walkThrough() async {
        guard let step = UserDefaults.standard.string(forKey: "step"), step != "empty" else { return }
        open(URL(fileURLWithPath: "/tmp/duoize-test.ipa"))
        while busy { try? await Task.sleep(for: .milliseconds(100)) }
        if step == "done" { start() }
    }
}
#endif
