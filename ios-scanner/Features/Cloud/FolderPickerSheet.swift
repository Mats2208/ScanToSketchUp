import SwiftUI

/// Reusable sheet to file a scan into a folder (CLOUD_API.md §8). Lists "Sin carpeta",
/// the existing folders, and an inline "Nueva carpeta" creator. Used both after upload
/// ("¿A qué carpeta?") and from the "Mover" swipe action in the Nube tab.
struct FolderPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Folders known to the caller. New folders created here are appended locally so they
    /// show immediately; the caller reloads on dismiss to stay authoritative.
    let initialFolders: [CloudFolder]
    /// The scan's current folder, to show a checkmark. `nil` = currently unfiled.
    let currentFolderId: String?
    /// Called with the chosen folder id (`nil` = Sin carpeta). The sheet dismisses after.
    let onPick: (String?) -> Void

    @State private var folders: [CloudFolder] = []
    @State private var newName: String = ""
    @State private var creating = false
    @State private var errorText: String?
    /// Bumped when a destination is chosen, to fire a selection haptic.
    @State private var pickTick = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        SectionHeader(title: "Elegí un destino")
                        Card(padding: 0) {
                            VStack(spacing: 0) {
                                destinationRow(title: "Sin carpeta", systemImage: "tray",
                                               tint: AppColor.textSecondary,
                                               isSelected: currentFolderId == nil) {
                                    pickTick += 1; onPick(nil); dismiss()
                                }
                                ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
                                    Divider().overlay(AppColor.separator).padding(.leading, 60)
                                    destinationRow(title: folder.name, systemImage: "folder.fill",
                                                   tint: AppColor.accent,
                                                   isSelected: folder.id == currentFolderId,
                                                   count: folder.scanCount) {
                                        pickTick += 1; onPick(folder.id); dismiss()
                                    }
                                    .staggeredAppear(index: index)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: Space.sm) {
                        SectionHeader(title: "Crear carpeta")
                        Card {
                            HStack(spacing: Space.md) {
                                IconTile(systemImage: "folder.badge.plus",
                                         size: 40, gradient: AppColor.brandGradient)
                                TextField("Nueva carpeta", text: $newName)
                                    .font(AppFont.body)
                                    .textInputAutocapitalization(.words)
                                    .submitLabel(.done)
                                    .onSubmit { Task { await create() } }
                                Button {
                                    Task { await create() }
                                } label: {
                                    if creating {
                                        ProgressView()
                                    } else {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.title3)
                                            .foregroundStyle(canCreate ? AppColor.accent : AppColor.textSecondary)
                                    }
                                }
                                .buttonStyle(.spring)
                                .disabled(!canCreate || creating)
                                .accessibilityLabel("Crear carpeta")
                            }
                        }
                        if let errorText {
                            Text(errorText)
                                .font(AppFont.caption)
                                .foregroundStyle(AppColor.danger)
                                .padding(.horizontal, Space.xs)
                        }
                    }
                }
                .padding(Space.lg)
            }
            .background(AppColor.canvas.ignoresSafeArea())
            .navigationTitle("Carpeta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
            .hapticSelection(trigger: pickTick)
        }
        .onAppear { if folders.isEmpty { folders = initialFolders } }
    }

    private var canCreate: Bool {
        !newName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    @ViewBuilder
    private func destinationRow(title: String, systemImage: String, tint: Color,
                                isSelected: Bool, count: Int? = nil,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.md) {
                IconTile(systemImage: systemImage, tint: tint, size: 40)
                Text(title)
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                Spacer()
                // `scanCount` comes straight from the folder object (CP-0003) — no need to
                // load every scan just to show a count in this lightweight picker.
                if let count {
                    StatusPill(text: "\(count)", tone: .neutral)
                }
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.headline)
                        .foregroundStyle(AppColor.accent)
                }
            }
            .padding(Space.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.spring)
    }

    @MainActor private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !creating else { return }
        creating = true
        errorText = nil
        do {
            let folder = try await model.cloud.createFolder(name: name)
            folders.append(folder)
            newName = ""
            creating = false
            onPick(folder.id)     // file straight into the just-created folder
            dismiss()
        } catch let e as CloudError {
            errorText = e.userMessage
            creating = false
        } catch {
            errorText = "No se pudo crear la carpeta."
            creating = false
        }
    }
}
