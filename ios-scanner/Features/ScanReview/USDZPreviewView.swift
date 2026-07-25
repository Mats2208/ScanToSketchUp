import SwiftUI
import QuickLook

/// Full-screen viewer for a local USDZ — RoomPlan's own parametric model (walls with
/// thickness, real doors/windows). Uses QuickLook, the same polished 3D viewer Files and
/// Photos use (rotate, pinch-zoom, and an AR button), so a RoomPlan scan previews exactly
/// like RoomPlan instead of flat colored quads.
struct USDZPreviewView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
