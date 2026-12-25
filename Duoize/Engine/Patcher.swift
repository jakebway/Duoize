import Foundation

/// How much of the open screen an app gets. iOS decides this from the SDK version the app says it was built with.
enum ScreenStyle: String, Codable, CaseIterable {
    case whole      // 27.1: edge to edge
    case clear      // 27.0: fills the screen but stays out of the strip with the camera and clock

    var version: String { self == .whole ? "27.1" : "27.0" }
    var sdk: UInt32 { self == .whole ? 0x1B0100 : 0x1B0000 }
}

struct PatchOptions: Equatable, Codable {
    var style: ScreenStyle = .whole
    /// Answers "how big is the screen?" with the real size, for apps that ask in the old way (see DuoHelper.m).
    var screenFix = false
}

/// What Duoize found in an IPA.
struct AppReport: Equatable {
    enum Kind: Equatable {
        case simple                 // only needs the new version label
        case older                  // also needs the helper, or it wouldn't open
        case ready                  // its developer already made it for the Duo
        case duoized(PatchOptions)  // made by Duoize; can be adjusted
        case blocked(String)        // can't be done, and why
    }
    var name: String
    var bundleID: String
    var version: String
    var builtWith: String           // "18.2"
    var kind: Kind
    var size: Int64
    var icon: Data?
}

struct PatchError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Makes an app fill the iPhone Duo. Everything happens on the phone:
///   1. raise the SDK version in the app's program file and Info.plist
///   2. give apps from before "scenes" the helper library that adds one
///   3. copy every other file across untouched
/// The original IPA is only ever read.
enum Patcher {
    static let marker = "Duoize"        // Info.plist key the helper reads, and how we recognise our own work
    static let helperName = "Duo.dylib"      // short on purpose: with it, even an app with the usual minimum of free header space fits
    private static let helperLoad = "@executable_path/Frameworks/Duo.dylib"
    private static let helperNeeds: UInt32 = 80     // header space for loading the helper, plus the signature's own entry

    // MARK: Looking

    static func inspect(_ ipa: URL) throws -> AppReport {
        try withWorkFolder { work in
            let zip = try Archive(ipa)
            let app = try zip.app(work)
            let info = app.info
            var program = macho_info()
            try check(macho_inspect(app.program.path, &program))
            let ours = info[marker] as? [String: Any]
            let kind: AppReport.Kind
            if !program.arm64 {
                kind = .blocked("This app is 32-bit only, and iOS can't run those any more.")
            } else if program.encrypted {
                kind = .blocked("This copy is still locked by the App Store. Duoize needs a decrypted IPA.")
            } else if let ours {
                kind = .duoized(PatchOptions(style: program.sdk < ScreenStyle.whole.sdk ? .clear : .whole, screenFix: ours["Screen"] as? Bool ?? false))
            } else if program.sdk >= ScreenStyle.whole.sdk {
                kind = .ready
            } else if needsScenes(info, program) {
                kind = program.room < helperNeeds ? .blocked("This older app has no space for the helper it needs, so it would crash when opened.") : .older
            } else {
                kind = .simple
            }
            let from = ours?["From"] as? String
            return AppReport(name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? app.folder,
                             bundleID: info["CFBundleIdentifier"] as? String ?? "",
                             version: info["CFBundleShortVersionString"] as? String ?? "",
                             builtWith: from ?? text(program.sdk), kind: kind, size: ipa.fileSize,
                             icon: zip.icon(app, work))
        }
    }

    /// Apps from before scenes don't mention them in Info.plist. SwiftUI apps set theirs up in code.
    private static func needsScenes(_ info: [String: Any], _ program: macho_info) -> Bool {
        info["UIApplicationSceneManifest"] == nil && !program.swiftui
    }

    private static func text(_ sdk: UInt32) -> String { sdk == 0 ? "" : "\(sdk >> 16).\((sdk >> 8) & 0xFF)" }

    // MARK: Changing

    static func patch(_ ipa: URL, to output: URL, options: PatchOptions, helper: URL?, progress: @escaping (Double) -> Bool) throws {
        try withWorkFolder { work in
            let zip = try Archive(ipa)
            let app = try zip.app(work)
            var program = macho_info()
            try check(macho_inspect(app.program.path, &program))
            let ours = app.info[marker] as? [String: Any]
            let scenes = ours?["Scenes"] as? Bool ?? needsScenes(app.info, program)
            let addHelper = scenes || options.screenFix

            try check(macho_patch(app.program.path, options.style.sdk, ours != nil, addHelper ? helperLoad : nil))
            let info = newInfo(app.info, options: options, scenes: scenes, from: ours?["From"] as? String ?? text(program.sdk))
            let plist = work.appendingPathComponent("new.plist")
            try PropertyListSerialization.data(fromPropertyList: info, format: app.infoFormat, options: 0).write(to: plist)

            var edits = [Archive.Edit(name: app.programName, file: app.program, executable: true),
                         Archive.Edit(name: app.infoName, file: plist, executable: false)]
            if addHelper {
                guard let helper else { throw PatchError(message: "Duoize's helper is missing. Please reinstall Duoize.") }
                edits.append(Archive.Edit(name: "Payload/\(app.folder).app/Frameworks/\(helperName)", file: helper, executable: true))
            }
            try zip.copy(to: output, edits: edits, progress: progress)
        }
    }

    static func newInfo(_ old: [String: Any], options: PatchOptions, scenes: Bool, from: String) -> [String: Any] {
        var info = old
        let current = old["DTPlatformVersion"] as? String ?? "0"
        if old[marker] != nil || current.compare(options.style.version, options: .numeric) == .orderedAscending {
            info["DTPlatformVersion"] = options.style.version
            info["DTSDKName"] = "iphoneos" + options.style.version
        }
        // "Must have the whole screen to itself" makes iOS shrink the app inside black bars instead of resizing it.
        for key in ["UIRequiresFullScreen", "UIRequiresFullScreen~iphone", "UIRequiresFullScreen~ipad"] { info[key] = nil }
        // Without any launch screen, iOS treats an app as made for a tiny old iPhone.
        if !info.keys.contains(where: { $0.hasPrefix("UILaunchScreen") || $0.hasPrefix("UILaunchStoryboardName") }) {
            info["UILaunchScreen"] = [String: Any]()
        }
        if scenes && info["UIApplicationSceneManifest"] == nil {
            info["UIApplicationSceneManifest"] = [
                "UIApplicationSupportsMultipleScenes": false,
                "UISceneConfigurations": ["UIWindowSceneSessionRoleApplication": [[
                    "UISceneConfigurationName": "Duoize", "UISceneDelegateClassName": "DuoHelperSceneDelegate",
                ]]],
            ] as [String: Any]
        }
        // Older apps ask for the screen size in the old way far more often, so they always get the fix.
        info[marker] = ["From": from, "Scenes": scenes, "Screen": options.screenFix || scenes] as [String: Any]
        return info
    }

    // MARK: Tools

    fileprivate static func check(_ error: UnsafePointer<CChar>?) throws {
        if let error { throw PatchError(message: String(cString: error)) }
    }

    private static func withWorkFolder<T>(_ body: (URL) throws -> T) throws -> T {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("work-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        return try body(dir)
    }
}

/// Swift front for ipazip.c.
private final class Archive {
    struct Edit { let name: String, file: URL, executable: Bool }
    struct App { let folder: String, infoName: String, info: [String: Any], infoFormat: PropertyListSerialization.PropertyListFormat, programName: String, program: URL }

    private let zip: OpaquePointer

    init(_ url: URL) throws {
        var z: OpaquePointer?
        try Patcher.check(ipazip_open(url.path, &z))
        zip = z!
    }

    deinit { ipazip_close(zip) }

    private var names: [String] { (0..<ipazip_count(zip)).map { String(cString: ipazip_name(zip, $0)) } }

    /// Unpacks the two files that matter: the app's Info.plist and its main program.
    func app(_ work: URL) throws -> App {
        guard let infoName = names.first(where: { $0.hasPrefix("Payload/") && $0.hasSuffix(".app/Info.plist") && $0.split(separator: "/").count == 3 }) else {
            throw PatchError(message: "There's no iPhone app inside this file.")
        }
        let folder = String(infoName.dropFirst(8).dropLast(15))
        let plist = work.appendingPathComponent("Info.plist"), program = work.appendingPathComponent("program")
        try extract(infoName, to: plist)
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), options: [], format: &format) as? [String: Any],
              let executable = info["CFBundleExecutable"] as? String else { throw PatchError(message: "This app's Info.plist can't be read.") }
        let programName = "Payload/\(folder).app/\(executable)"
        try extract(programName, to: program)
        return App(folder: folder, infoName: infoName, info: info, infoFormat: format, programName: programName, program: program)
    }

    private func extract(_ name: String, to url: URL) throws {
        let i = ipazip_find(zip, name)
        guard i >= 0 else { throw PatchError(message: "This IPA is missing \((name as NSString).lastPathComponent).") }
        try Patcher.check(ipazip_extract(zip, i, url.path))
    }

    /// The biggest home-screen icon that is a plain file in the app (newer apps keep it in there too).
    func icon(_ app: App, _ work: URL) -> Data? {
        var wanted: [String] = []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            let primary = (app.info[key] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
            wanted += primary?["CFBundleIconFiles"] as? [String] ?? []
        }
        wanted += app.info["CFBundleIconFiles"] as? [String] ?? []
        if let one = app.info["CFBundleIconFile"] as? String { wanted.append(one) }
        let stems = wanted.map { ($0 as NSString).pathExtension == "png" ? ($0 as NSString).deletingPathExtension : $0 }
        let root = "Payload/\(app.folder).app/"
        var best: (index: Int32, size: UInt64)?
        for i in 0..<ipazip_count(zip) {
            let name = String(cString: ipazip_name(zip, i))
            guard name.hasPrefix(root), name.hasSuffix(".png") else { continue }
            let file = name.dropFirst(root.count)
            guard !file.contains("/"), stems.contains(where: { file.hasPrefix($0) }) else { continue }
            let size = ipazip_size(zip, i)
            if size > best?.size ?? 0 { best = (i, size) }
        }
        guard let best else { return nil }
        let url = work.appendingPathComponent("icon.png")
        guard ipazip_extract(zip, best.index, url.path) == nil else { return nil }
        return try? Data(contentsOf: url)
    }

    func copy(to url: URL, edits: [Edit], progress: @escaping (Double) -> Bool) throws {
        final class Box { let call: (Double) -> Bool; init(_ c: @escaping (Double) -> Bool) { call = c } }
        let box = Box(progress)
        let cEdits = edits.map { ipazip_edit(name: UnsafePointer(strdup($0.name)), path: UnsafePointer(strdup($0.file.path)), executable: $0.executable) }
        defer { for e in cEdits { free(UnsafeMutablePointer(mutating: e.name)); free(UnsafeMutablePointer(mutating: e.path)) } }
        let error = withExtendedLifetime(box) {
            ipazip_copy(zip, url.path, cEdits, Int32(cEdits.count), { done, total, ctx in
                Unmanaged<Box>.fromOpaque(ctx!).takeUnretainedValue().call(total == 0 ? 1 : min(1, Double(done) / Double(total)))
            }, Unmanaged.passUnretained(box).toOpaque())
        }
        if error == ipazip_stopped { throw CancellationError() }
        try Patcher.check(error)
    }
}

extension URL {
    var fileSize: Int64 { ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0 }
}
