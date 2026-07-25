import Foundation
import SwiftUI
import UIKit

/// Presents the iOS document picker so the user can save the `.scanpkg` anywhere,
/// including Google Drive (via the Files provider). No Drive-specific code or paths.
@MainActor
public final class SystemDocumentExporter: NSObject, ScanPackageExporter {

    private var continuation: CheckedContinuation<Void, Error>?

    public enum ExportError: Error { case noPresenter, cancelled }

    public override init() { super.init() }

    public func export(packageURL: URL, sidecarURLs: [URL]) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.continuation = cont
            guard let presenter = Self.topViewController() else {
                cont.resume(throwing: ExportError.noPresenter)
                self.continuation = nil
                return
            }
            // `asCopy` so the sandbox original is preserved. The package plus any
            // sidecars (e.g. .scanpkg.sha256) are exported together.
            let picker = UIDocumentPickerViewController(
                forExporting: [packageURL] + sidecarURLs, asCopy: true)
            picker.delegate = self
            presenter.present(picker, animated: true)
        }
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

extension SystemDocumentExporter: UIDocumentPickerDelegate {
    public func documentPicker(_ controller: UIDocumentPickerViewController,
                               didPickDocumentsAt urls: [URL]) {
        continuation?.resume(returning: ())
        continuation = nil
    }

    public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        continuation?.resume(throwing: ExportError.cancelled)
        continuation = nil
    }
}
