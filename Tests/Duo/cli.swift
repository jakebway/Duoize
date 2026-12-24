import Foundation

// duoize-cli <in.ipa> <out.ipa> <helper or -> <whole|clear> <fix|nofix>
@main enum CLI {
    static func main() throws {
        let a = CommandLine.arguments
        let input = URL(fileURLWithPath: a[1])
        let report = try Patcher.inspect(input)
        print("\(report.name) \(report.version) built with \(report.builtWith): \(report.kind)")
        guard a.count > 5 else { return }
        try Patcher.patch(input, to: URL(fileURLWithPath: a[2]), options: PatchOptions(style: a[4] == "clear" ? .clear : .whole, screenFix: a[5] == "fix"),
                          helper: a[3] == "-" ? nil : URL(fileURLWithPath: a[3])) { _ in true }
        print("  now: \(try Patcher.inspect(URL(fileURLWithPath: a[2])).kind)")
    }
}
