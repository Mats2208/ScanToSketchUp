import SwiftUI
#if canImport(ARKit)
import ARKit

/// Apple's AR coaching overlay (`goal = .tracking`) for the mesh pipeline: covers
/// session init and post-interruption relocalization with the system's animated
/// guidance, then auto-hides. It complements (not replaces) our own guidance
/// steps, which are about the SCAN flow, not tracking. RoomPlan ships its own
/// coaching, so this attaches only to `ScannerView`'s session.
public struct CoachingOverlay: UIViewRepresentable {
    public let session: ARSession
    /// Mirrors the overlay's visibility so the host can hide its own tracking text
    /// while Apple's coaching is on screen (two messages would fight).
    @Binding public var isCoaching: Bool

    public init(session: ARSession, isCoaching: Binding<Bool>) {
        self.session = session
        self._isCoaching = isCoaching
    }

    public func makeUIView(context: Context) -> ARCoachingOverlayView {
        let view = ARCoachingOverlayView()
        view.session = session
        view.goal = .tracking
        view.activatesAutomatically = true
        view.delegate = context.coordinator
        return view
    }

    public func updateUIView(_ uiView: ARCoachingOverlayView, context: Context) {}

    public func makeCoordinator() -> Coordinator { Coordinator(isCoaching: $isCoaching) }

    public final class Coordinator: NSObject, ARCoachingOverlayViewDelegate {
        @Binding var isCoaching: Bool
        init(isCoaching: Binding<Bool>) { self._isCoaching = isCoaching }

        public func coachingOverlayViewWillActivate(_ view: ARCoachingOverlayView) {
            isCoaching = true
        }
        public func coachingOverlayViewDidDeactivate(_ view: ARCoachingOverlayView) {
            isCoaching = false
        }
    }
}
#else
public struct CoachingOverlay: View {
    public init(session: Never, isCoaching: Binding<Bool>) { fatalError() }
    public var body: some View { EmptyView() }
}
#endif
