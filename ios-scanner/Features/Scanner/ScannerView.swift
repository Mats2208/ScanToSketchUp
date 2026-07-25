import SwiftUI

/// LiDAR scanning screen: camera + reconstructed mesh, live coverage/tracking
/// feedback, contextual guidance, and Cancel/Finish. Finishing with a single wall
/// or corner is valid — no closed-room requirement.
struct ScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: ScannerModel
    @State private var showNotEnough = false
    @State private var isCoaching = false
    @State private var showSuccess = false

    private let scanType: ScanType

    /// Module-qualified to avoid colliding with `SwiftUI.Scene`.
    let onFinish: (ScanToSketchUp.Scene, MeshSample) -> Void

    init(scanType: ScanType = .free,
         onFinish: @escaping (ScanToSketchUp.Scene, MeshSample) -> Void) {
        _model = State(initialValue: ScannerModel(scanType: scanType))
        self.scanType = scanType
        self.onFinish = onFinish
    }

    private var reachedTarget: Bool { model.coverageProgress >= 1 }

    var body: some View {
        ZStack {
            ARMeshView(controller: model.controller)
                .ignoresSafeArea()

            #if canImport(ARKit)
            // Apple's animated tracking coach (init/relocalization); auto-hides.
            CoachingOverlay(session: model.controller.session, isCoaching: $isCoaching)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            #endif

            // Legibility scrim top & bottom.
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.65)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack {
                statusBar
                Spacer()
                guidance
                controls
            }
            .padding(Space.lg)

            if model.phase == .processing {
                processingOverlay
            }
            if showSuccess {
                successOverlay
            }
        }
        .navigationBarBackButtonHidden(true)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .hapticImpact(trigger: model.phase)
        .hapticSuccess(trigger: showSuccess)
        .hapticSelection(trigger: model.currentStepIndex)
        .alert("Escaneo insuficiente", isPresented: $showNotEnough) {
            Button("Seguir escaneando", role: .cancel) { model.start() }
        } message: {
            Text("Necesito ver al menos el piso y la pared principal. Recorré la unión piso-pared y volvé a finalizar.")
        }
    }

    private var statusBar: some View {
        HStack(spacing: Space.md) {
            CoverageRing(progress: model.coverageProgress, label: "cobertura",
                         gradient: scanType.angularGradient)
                .frame(width: 68, height: 68)
            VStack(alignment: .leading, spacing: Space.xs) {
                // Apple's coaching overlay already narrates tracking problems while
                // it's active — two messages on screen would fight.
                if !isCoaching {
                    StatusPill(text: model.trackingMessage, tone: model.trackingTone,
                               systemImage: "dot.radiowaves.left.and.right",
                               active: model.trackingTone != .success)
                }
                Text(model.coverageText)
                    .font(AppFont.caption).foregroundStyle(.white.opacity(0.85))
            }
            Spacer()
        }
        .padding(Space.md)
        .softGlass(tint: scanType.tint)
    }

    private var guidance: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Image(systemName: "viewfinder").foregroundStyle(scanType.tint)
            Text(model.steps[model.currentStepIndex].text)
                .font(AppFont.callout).foregroundStyle(.white)
                .id(model.currentStepIndex)
                .transition(.push(from: .bottom))
            Spacer()
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8),
                   value: model.currentStepIndex)
        .padding(Space.md)
        .softGlass(tint: scanType.tint)
        .padding(.bottom, Space.sm)
    }

    private var controls: some View {
        HStack(spacing: Space.md) {
            Button {
                model.stop()
                dismiss()
            } label: {
                Label("Cancelar", systemImage: "xmark").font(AppFont.headline)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .foregroundStyle(.white)
                    .interactiveGlass()
            }
            .buttonStyle(.spring)

            PrimaryButton(title: "Finalizar", systemImage: "checkmark",
                          gradient: scanType.gradient, glowTint: scanType.tint) {
                Task {
                    let result = await model.finish()
                    if let scene = result.scene {
                        showSuccess = true
                        try? await Task.sleep(for: .milliseconds(650))
                        onFinish(scene, result.raw)
                        dismiss()
                    } else {
                        showNotEnough = true
                    }
                }
            }
            // Invitación a cerrar cuando la cobertura llegó al objetivo del tipo.
            .pulsing(reachedTarget && model.phase == .scanning)
        }
        .disabled(model.phase == .processing)
    }

    private var processingOverlay: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: Space.lg) {
                ProgressView().controlSize(.large).tint(.white)
                Text("Procesando escaneo…").font(AppFont.headline).foregroundStyle(.white)
                Text("Detectando superficies y guardando la geometría. No cierres la app.")
                    .font(AppFont.caption).foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
            }
            .padding(Space.xxl)
            .softGlass()
            .padding(Space.xl)
        }
        .transition(.opacity)
    }

    /// Brief success beat before handing off to review: checkmark bounce + haptic.
    private var successOverlay: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: Space.md) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(.white, scanType.tint)
                    .symbolEffect(.bounce, value: showSuccess)
                Text("¡Escaneo listo!").font(AppFont.title).foregroundStyle(.white)
            }
            .padding(Space.xxl)
            .softGlass(tint: scanType.tint)
        }
        .transition(.opacity)
    }
}
