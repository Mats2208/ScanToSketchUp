import SwiftUI

/// Proyectos tab, v2: hero header + colorful per-type project cards on the tinted
/// canvas (no stock List). Create with `+`, tap to open, long-press to
/// rename/delete. Durable — projects persist their scan.
struct ProjectsView: View {
    @Environment(AppModel.self) private var model
    @State private var showingNew = false
    @State private var renaming: ScanProject?
    @State private var renameText = ""

    var body: some View {
        Group {
            if model.projects.isEmpty {
                emptyState
            } else {
                projectList
            }
        }
        .background(AppColor.canvas.ignoresSafeArea())
        .navigationTitle("Proyectos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationDestination(for: ScanProject.self) { project in
            ScanReviewView(project: project)
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { model.requestOnboarding() } label: { Image(systemName: "questionmark.circle") }
                    .accessibilityLabel("Ayuda")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { showingNew = true } label: {
                    Image(systemName: "plus.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .font(.title3)
                }
                .accessibilityLabel("Nuevo proyecto")
            }
        }
        .sheet(isPresented: $showingNew) { NewProjectSheet() }
        .alert("Renombrar proyecto", isPresented: renamingBinding, presenting: renaming) { project in
            TextField("Nombre", text: $renameText)
            Button("Guardar") { model.rename(project, to: renameText) }
            Button("Cancelar", role: .cancel) {}
        }
        .hapticSelection(trigger: showingNew)
    }

    private var projectList: some View {
        ScrollView {
            LazyVStack(spacing: Space.md) {
                ScreenTitle(title: "Proyectos",
                            subtitle: "Escaneás una sección, la revisás y la exportás.")
                    .padding(.bottom, Space.sm)

                ForEach(Array(model.projects.enumerated()), id: \.element.id) { index, project in
                    NavigationLink(value: project) {
                        ProjectCard(project: project)
                    }
                    .buttonStyle(.spring)
                    .staggeredAppear(index: index)
                    .contextMenu {
                        Button { startRename(project) } label: { Label("Renombrar", systemImage: "pencil") }
                        Button(role: .destructive) {
                            withAnimation(.spring) { model.delete(project) }
                        } label: { Label("Borrar", systemImage: "trash") }
                    }
                }
            }
            .padding(Space.lg)
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: Space.xl) {
                EmptyState(systemImage: "square.stack.3d.up",
                           title: "Sin proyectos",
                           message: "Creá tu primer proyecto para escanear una pared, esquina o área.")
                PrimaryButton(title: "Nuevo proyecto", systemImage: "plus") { showingNew = true }
                    .padding(.horizontal, Space.xl)
            }
            .padding(.top, Space.xxl)
        }
    }

    private func startRename(_ project: ScanProject) {
        renameText = project.name
        renaming = project
    }

    private var renamingBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }
}

/// v2 project card: gradient icon tile, name, status and date on a squircle
/// surface that glows softly in the project type's own color.
private struct ProjectCard: View {
    let project: ScanProject

    var body: some View {
        HStack(spacing: Space.md) {
            IconTile(systemImage: project.scanType.systemImage,
                     tint: project.scanType.tint,
                     size: 52,
                     gradient: project.scanType.gradient)
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name)
                    .font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
                    .lineLimit(1)
                HStack(spacing: Space.sm) {
                    Text(project.scanType.displayName)
                        .font(AppFont.caption).foregroundStyle(project.scanType.tint)
                        .fontWeight(.semibold)
                    if project.hasScan {
                        StatusPill(text: "Escaneado", tone: .success, systemImage: "checkmark")
                    } else {
                        StatusPill(text: "Sin escanear", tone: .neutral, systemImage: "viewfinder")
                    }
                }
                Text((project.updatedAt ?? project.createdAt)
                    .formatted(date: .abbreviated, time: .shortened))
                    .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppColor.textSecondary)
        }
        .padding(Space.lg)
        .background(AppColor.surface, in: Squircle(Radius.card))
        .overlay(Squircle(Radius.card)
            .strokeBorder(project.scanType.tint.opacity(0.18), lineWidth: 1))
        .glow(project.scanType.tint, strength: 0.25)
        .accessibilityElement(children: .combine)
    }
}

/// Create a project and choose the capture engine directly (RoomPlan or mesh).
/// The old per-type category picker is gone — the engine drives everything.
struct NewProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var engine: ScanEngine

    /// Engines the device can actually run (RoomPlan needs a LiDAR device).
    private let available: [ScanEngine]

    init(initialEngine: ScanEngine? = nil) {
        let caps = DeviceCapabilityService().capabilities()
        let engines: [ScanEngine] = caps.supportsRoomPlan ? [.roomPlan, .mesh] : [.mesh]
        available = engines
        let seed = initialEngine.flatMap { engines.contains($0) ? $0 : nil } ?? engines.first ?? .mesh
        _engine = State(initialValue: seed)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        SectionHeader(title: "Nombre")
                        TextField("Ej. Sala principal", text: $name)
                            .textFieldStyle(.plain)
                            .padding(Space.md)
                            .background(AppColor.surface, in: Squircle(Radius.control))
                            .overlay(Squircle(Radius.control)
                                .strokeBorder(AppColor.separator))
                    }

                    VStack(alignment: .leading, spacing: Space.sm) {
                        SectionHeader(title: "Método de escaneo")
                        ForEach(available) { option in
                            EngineTile(engine: option, selected: engine == option) { engine = option }
                        }
                    }
                }
                .padding(Space.lg)
            }
            .background(AppColor.canvas.ignoresSafeArea())
            .navigationTitle("Nuevo proyecto")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                PrimaryButton(title: "Crear proyecto", systemImage: "checkmark") {
                    _ = model.createProject(name: name, engine: engine)
                    dismiss()
                }
                .padding(Space.lg)
                .background(alignment: .top) {
                    AppColor.canvas
                        .overlay(alignment: .top) {
                            Rectangle().fill(AppColor.separator).frame(height: 1)
                        }
                        .ignoresSafeArea(edges: .bottom)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            }
            .hapticSelection(trigger: engine)
        }
    }
}

private struct EngineTile: View {
    let engine: ScanEngine
    let selected: Bool
    let action: () -> Void

    private var tint: Color { engine.defaultScanType.tint }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.md) {
                Image(systemName: engine.systemImage).font(.title2)
                    .symbolRenderingMode(selected ? .monochrome : .hierarchical)
                    .foregroundStyle(selected ? AnyShapeStyle(Color.white)
                                              : AnyShapeStyle(tint))
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(engine.displayName)
                        .font(AppFont.headline).fontWeight(selected ? .semibold : .regular)
                        .foregroundStyle(selected ? Color.white : AppColor.textPrimary)
                    Text(engine.subtitle)
                        .font(AppFont.caption)
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : AppColor.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.lg)
            .background {
                if selected {
                    Squircle(Radius.tile).fill(engine.defaultScanType.gradient)
                } else {
                    Squircle(Radius.tile).fill(AppColor.surface)
                }
            }
            .overlay(Squircle(Radius.tile)
                .strokeBorder(selected ? .clear : AppColor.separator, lineWidth: 1))
            .glow(tint, strength: selected ? 0.25 : 0)
        }
        .buttonStyle(.spring)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: selected)
        .accessibilityLabel(engine.displayName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
