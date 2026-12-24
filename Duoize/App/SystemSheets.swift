import UIKit
import UniformTypeIdentifiers

/// Whatever is on screen right now, so system screens can be shown on top of it.
enum Presenter {
    static func top() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var vc = windows.first(where: \.isKeyWindow)?.rootViewController ?? windows.first?.rootViewController
        while let next = vc?.presentedViewController { vc = next }
        return vc
    }
}

/// The system file browser, straight from UIKit (not SwiftUI's file importer). Same picker as iOXcode, PanelSnap, FlashDown and
/// eLibrary: presented from the top view controller after a short delay, with asCopy true so iOS hands us a private copy.
enum FilePicker {
    private static var holder: Delegate?

    static func present(types: [UTType], onPick: @escaping (URL) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
            vc.allowsMultipleSelection = false
            let d = Delegate(onPick)
            holder = d
            vc.delegate = d
            Presenter.top()?.present(vc, animated: true)
        }
    }

    private final class Delegate: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(_ onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            FilePicker.holder = nil
            if let url = urls.first { onPick(url) }
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { FilePicker.holder = nil }
    }
}

enum ShareSheet {
    static func present(_ url: URL) {
        guard let host = Presenter.top() else { return }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // On the open Duo iOS shows this as a popover, which has to point at something.
        vc.popoverPresentationController?.sourceView = host.view
        vc.popoverPresentationController?.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.maxY - 60, width: 1, height: 1)
        host.present(vc, animated: true)
    }
}
