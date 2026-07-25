import Foundation
import UIKit

/// Shares the `.scanpkg` (and its `.sha256` sidecar) through the iOS share sheet
/// (`UIActivityViewController`): AirDrop, Mail, Messages, the Google Drive app,
/// Files, and any third-party target the user has — all from one call. The exported
/// file is byte-identical to any other export path; only the delivery changes.
@MainActor
public final class ShareSheetExporter: NSObject, ScanPackageExporter {

    private var continuation: CheckedContinuation<Void, Error>?

    public enum ShareError: Error { case noPresenter, cancelled }

    public override init() { super.init() }

    public func export(packageURL: URL, sidecarURLs: [URL]) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.continuation = cont
            guard let presenter = Self.topViewController() else {
                cont.resume(throwing: ShareError.noPresenter)
                self.continuation = nil
                return
            }
            let items: [Any] = [packageURL] + sidecarURLs
            let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
            activity.completionWithItemsHandler = { [weak self] _, completed, _, error in
                guard let self, let cont = self.continuation else { return }
                self.continuation = nil
                if let error { cont.resume(throwing: error) }
                else if completed { cont.resume(returning: ()) }
                else { cont.resume(throwing: ShareError.cancelled) }
            }
            // iPad: anchor the popover to avoid a crash.
            if let pop = activity.popoverPresentationController {
                pop.sourceView = presenter.view
                pop.sourceRect = CGRect(x: presenter.view.bounds.midX,
                                        y: presenter.view.bounds.midY, width: 0, height: 0)
                pop.permittedArrowDirections = []
            }
            presenter.present(activity, animated: true)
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
