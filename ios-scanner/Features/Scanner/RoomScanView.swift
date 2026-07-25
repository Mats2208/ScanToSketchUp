import SwiftUI
#if canImport(RoomPlan)
import RoomPlan

/// Interior scan screen powered by Apple **RoomPlan**, with **MultiRoom** capture: scan a
/// room, tap *Agregar cuarto* to keep going into the next one (the `ARSession` stays alive
/// so every room shares one coordinate frame), then *Finalizar* fuses them with
/// `StructureBuilder` into a single normalized `.scanpkg` `Scene`. A single room finalizes
/// exactly as before. Device-only: RoomPlan requires LiDAR.
struct RoomScanView: View {
    @Environment(\.dismiss) private var dismiss
    /// Module-qualified to avoid colliding with `SwiftUI.Scene`. The optional URL is
    /// RoomPlan's own USDZ (parametric model) for a polished local preview.
    let onFinish: (ScanToSketchUp.Scene, MeshSample, URL?) -> Void

    @State private var coordinator = RoomScanCoordinator()
    @State private var isProcessing = false
    @State private var isFinalizing = false
    @State private var savedRooms = 0
    @State private var showError = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoomCaptureContainer(coordinator: coordinator)

                // Top-only scrim so the header/guidance stay legible; no bottom scrim —
                // the controls now live in their own bar below the camera.
                LinearGradient(colors: [.black.opacity(0.4), .clear],
                               startPoint: .top, endPoint: .center)
                    .allowsHitTesting(false)

                VStack(spacing: Space.md) {
                    header
                    guidance
                    Spacer(minLength: 0)
                }
                .padding(Space.lg)

                if isProcessing { processingOverlay }
            }
            .clipped()

            // Controls in a dedicated bottom bar (not overlaying the camera) so they never
            // cover RoomPlan's live model preview — fixes the reported overlap.
            controls
                .padding(.horizontal, Space.lg)
                .padding(.top, Space.md)
                .padding(.bottom, Space.xs)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.92))
        }
        .background(Color.black)
        .ignoresSafeArea(edges: .top)
        .navigationBarBackButtonHidden(true)
        .onAppear {
            coordinator.onProcessingChange = { isProcessing = $0 }
            coordinator.onRoomSaved = { savedRooms = $0 }
            coordinator.onComplete = { scene, raw, usdz in onFinish(scene, raw, usdz); dismiss() }
            coordinator.onFailure = { isProcessing = false; isFinalizing = false; showError = true }
        }
        .onDisappear { coordinator.stopSession() }
        .alert("No se pudo procesar el escaneo", isPresented: $showError) {
            Button("Cerrar", role: .cancel) { dismiss() }
        } message: {
            Text("RoomPlan no pudo reconstruir la escena. Probá recorriendo cada ambiente más despacio, cubriendo las esquinas.")
        }
    }

    // MARK: - Pieces

    /// Room counter: shows which room you're on and how many are already banked.
    private var header: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "square.stack.3d.up.fill").foregroundStyle(AppColor.accent)
            Text("Cuarto \(savedRooms + 1)").font(AppFont.headline).foregroundStyle(.white)
            if savedRooms > 0 {
                Text("· \(savedRooms) guardado\(savedRooms == 1 ? "" : "s")")
                    .font(AppFont.subheadline).foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Capsule().fill(.black.opacity(0.35)))
    }

    private var guidance: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Image(systemName: "viewfinder").foregroundStyle(AppColor.accent)
            Text(savedRooms == 0
                 ? "Recorré el cuarto: paredes, ventanas y puertas. Para un espacio de varios ambientes, sumá cada uno con «Agregar cuarto»."
                 : "Pasá al siguiente ambiente y recorrelo. No cierres la app: los cuartos se unen en un mismo modelo.")
                .font(AppFont.callout).foregroundStyle(.white)
            Spacer()
        }
        .padding(Space.md)
        .softGlass(tint: AppColor.accent)
    }

    private var controls: some View {
        VStack(spacing: Space.md) {
            HStack(spacing: Space.md) {
                Button {
                    coordinator.cancel()
                    dismiss()
                } label: {
                    Label("Cancelar", systemImage: "xmark").font(AppFont.headline)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .foregroundStyle(.white)
                        .interactiveGlass()
                }
                .buttonStyle(.spring)

                SecondaryButton(title: "Agregar cuarto", systemImage: "plus.viewfinder") {
                    isFinalizing = false
                    coordinator.addRoom()
                }
            }

            PrimaryButton(title: finalizeTitle, systemImage: "checkmark") {
                isFinalizing = true
                coordinator.finish()
            }
        }
        .disabled(isProcessing)
        .hapticImpact(trigger: isProcessing)
    }

    private var finalizeTitle: String {
        savedRooms == 0 ? "Finalizar" : "Finalizar (\(savedRooms + 1) cuartos)"
    }

    private var processingOverlay: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: Space.lg) {
                ProgressView().controlSize(.large).tint(.white)
                Text(isFinalizing ? "Uniendo los cuartos…" : "Guardando cuarto…")
                    .font(AppFont.headline).foregroundStyle(.white)
                Text(isFinalizing
                     ? "Fusionando ambientes en un solo modelo (paredes, ventanas y puertas)."
                     : "Reconstruyendo este ambiente. Seguí con el siguiente en un momento.")
                    .font(AppFont.caption).foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
            }
            .padding(Space.xxl)
            .softGlass()
            .padding(Space.xl)
        }
        .transition(.opacity)
    }
}

/// Hosts RoomPlan's `RoomCaptureView` and starts the capture session on creation. The
/// session is driven by the coordinator (add room / finish / cancel / stop).
private struct RoomCaptureContainer: UIViewRepresentable {
    let coordinator: RoomScanCoordinator

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        view.delegate = coordinator
        coordinator.attach(view)
        return view
    }

    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}

/// Owns the RoomPlan MultiRoom capture lifecycle: accumulates a `CapturedRoom` per scanned
/// room (the `ARSession` is kept alive between them via `stop(pauseARSession: false)` so
/// they share one world frame) and, on finish, fuses them into a normalized `Scene` with
/// `RoomStructureFuser`. Plain `NSObject` delegate (no `@Observable`, which conflicts with
/// `NSObject`); UI state is pushed out through closures.
@MainActor
final class RoomScanCoordinator: NSObject, RoomCaptureViewDelegate {
    /// Built scene + an empty raw mesh (the package's `reference_mesh.ply` is derived
    /// from the scene, not the dense LiDAR mesh) + RoomPlan's USDZ for local preview.
    var onComplete: ((ScanToSketchUp.Scene, MeshSample, URL?) -> Void)?
    var onFailure: (() -> Void)?
    var onProcessingChange: ((Bool) -> Void)?
    /// Fires with the running total of banked rooms after each one is captured.
    var onRoomSaved: ((Int) -> Void)?

    private weak var captureView: RoomCaptureView?
    private var isRunning = false
    private var cancelled = false
    /// True while a stop was requested to bank the room and keep scanning the next one.
    private var continueScanning = false
    /// Rooms captured so far, all in the same ARSession world frame.
    private var capturedRooms: [CapturedRoom] = []

    // `RoomCaptureViewDelegate` refines `NSCoding` in the RoomPlan SDK, so the delegate
    // must supply these. We never archive it — the stubs just satisfy the protocol.
    override init() { super.init() }
    nonisolated required init?(coder: NSCoder) { super.init() }
    nonisolated func encode(with coder: NSCoder) {}

    func attach(_ view: RoomCaptureView) {
        captureView = view
        start()
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        cancelled = false
        captureView?.captureSession.run(configuration: RoomCaptureSession.Configuration())
    }

    /// Bank the current room and immediately continue into the next one, keeping the
    /// ARSession (and thus the shared coordinate frame) alive.
    func addRoom() {
        guard isRunning else { return }
        continueScanning = true
        onProcessingChange?(true)
        stopSession(pauseARSession: false)
    }

    /// Stop, bank the current room, then fuse everything into the final scene.
    func finish() {
        guard isRunning else { return }
        continueScanning = false
        onProcessingChange?(true)
        stopSession(pauseARSession: false)
    }

    /// Abandon the capture without using any result.
    func cancel() {
        cancelled = true
        stopSession()
    }

    /// Idempotent stop. `pauseARSession: false` preserves the world frame between rooms.
    func stopSession(pauseARSession: Bool = true) {
        guard isRunning else { return }
        isRunning = false
        captureView?.captureSession.stop(pauseARSession: pauseARSession)
    }

    private func restartForNextRoom() {
        guard let captureView else { return }
        isRunning = true
        captureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
    }

    private func finalize() async {
        let dto = await RoomStructureFuser.fusedDTO(from: capturedRooms)
        guard let scene = try? RoomPlanSceneBuilder().build(from: dto) else {
            onProcessingChange?(false)
            onFailure?()
            return
        }
        // Export RoomPlan's own polished USDZ for a nicer local preview (best-effort;
        // preview-only, not part of the .scanpkg).
        let usdzURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).usdz")
        let exported = await RoomStructureFuser.exportUSDZ(from: capturedRooms, to: usdzURL)
        onProcessingChange?(false)
        onComplete?(scene, MeshSample(faces: []), exported ? usdzURL : nil)
    }

    // MARK: - RoomCaptureViewDelegate

    nonisolated func captureView(shouldPresent roomDataForProcessing: CapturedRoomData,
                                 error: Error?) -> Bool {
        true
    }

    nonisolated func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        Task { @MainActor in
            guard !self.cancelled else { return }
            if error != nil {
                self.onProcessingChange?(false)
                self.onFailure?()
                return
            }
            self.capturedRooms.append(processedResult)
            self.onRoomSaved?(self.capturedRooms.count)

            if self.continueScanning {
                self.continueScanning = false
                self.onProcessingChange?(false)
                self.restartForNextRoom()
            } else {
                await self.finalize()
            }
        }
    }
}
#endif
