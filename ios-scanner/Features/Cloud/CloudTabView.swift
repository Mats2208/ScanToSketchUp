import SwiftUI

/// Escaneos — the unified library. One place for every scan: local projects (created
/// on device, always available offline) merged with the cloud scans a signed-in user
/// has uploaded (`GET /v1/scans`), grouped into collapsible folders (`GET /v1/folders`,
/// CLOUD_API.md §8; nesting `parentId`, reorder `position`, batch move CP-0003). Each
/// item shows its sync state: local-only projects sit under "En este dispositivo" with
/// a "Sin subir" badge; uploaded scans live in their folders. Works signed out (shows
/// the local library + a sign-in nudge).
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var scans: [CloudScan] = []
    @State private var folders: [CloudFolder] = []
    @State private var state: LoadState = .idle
    /// The device + unfiled sections start open; folder ids are added on first load.
    @State private var expanded: Set<String> = ["__unfiled__", "__device__"]
    @State private var didInitExpansion = false
    /// Bumped on the "Ir a Perfil" tap to fire a selection haptic.
    @State private var goProfileTick = 0
    @State private var showingNewProject = false

    // Scan actions
    @State private var renaming: CloudScan?
    @State private var renameText = ""
    @State private var moving: CloudScan?

    // Cloud-only scans: download → re-hydrate as a local project → open.
    @State private var downloading: Set<String> = []
    @State private var openedProject: ScanProject?
    @State private var downloadError: String?

    // Batch scan selection (CP-0003 `PATCH /v1/scans`)
    @State private var selectionMode = false
    @State private var selectedScanIDs: Set<String> = []
    @State private var movingSelection = false

    // Folder actions
    @State private var creatingFolder = false
    @State private var newFolderParentId: String?
    @State private var newFolderText = ""
    @State private var renamingFolder: CloudFolder?
    @State private var renameFolderText = ""
    @State private var folderToDelete: CloudFolder?
    @State private var reparentingFolder: CloudFolder?

    private static let unfiledKey = "__unfiled__"
    private static let deviceKey = "__device__"

    enum LoadState: Equatable { case idle, loading, loaded, failed(String) }

    var body: some View {
        Group {
            if model.cloud.isSignedIn {
                signedInContent
            } else {
                offlineLibrary
            }
        }
        .background(AppColor.canvas.ignoresSafeArea())
        .navigationTitle("Escaneos")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ScanProject.self) { project in
            ScanReviewView(project: project)
        }
        // Programmatic push for a scan that just finished downloading (the value-based
        // link above can't be used there: the project doesn't exist until the download ends).
        .navigationDestination(item: $openedProject) { project in
            ScanReviewView(project: project)
        }
        .alert("No se pudo abrir", isPresented: downloadErrorBinding) {
            Button("OK", role: .cancel) { downloadError = nil }
        } message: {
            Text(downloadError ?? "")
        }
        .toolbar { toolbarContent }
        .sheet(isPresented: $showingNewProject) { NewProjectSheet() }
        .task(id: model.cloud.isSignedIn) {
            // Drop the previous account's snapshot BEFORE loading. These are @State
            // copies, independent of the service cache, and the view keeps its identity
            // across a sign-out — without this, signing in as someone else briefly
            // renders the previous user's scan names and folders.
            if !model.cloud.isSignedIn {
                scans = []; folders = []; state = .idle
                didInitExpansion = false
                expanded = [Self.unfiledKey, Self.deviceKey]
                selectionMode = false; selectedScanIDs = []
                return
            }
            await loadInitial()
        }
        .alert("Renombrar escaneo", isPresented: renamingBinding, presenting: renaming) { scan in
            TextField("Nombre", text: $renameText)
            Button("Guardar") { Task { await performRename(scan, to: renameText) } }
            Button("Cancelar", role: .cancel) {}
        }
        .alert(newFolderParentId == nil ? "Nueva carpeta" : "Nueva subcarpeta",
              isPresented: $creatingFolder) {
            TextField("Nombre", text: $newFolderText)
            Button("Crear") { Task { await createFolder(newFolderText, parentId: newFolderParentId) } }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("Renombrar carpeta", isPresented: renamingFolderBinding, presenting: renamingFolder) { folder in
            TextField("Nombre", text: $renameFolderText)
            Button("Guardar") { Task { await performRenameFolder(folder, to: renameFolderText) } }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog("¿Borrar carpeta?", isPresented: folderDeleteBinding, presenting: folderToDelete) { folder in
            Button("Borrar “\(folder.name)”", role: .destructive) { Task { await deleteFolder(folder) } }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("Los escaneos de adentro no se borran: quedan sin carpeta. Las subcarpetas pasan a la raíz.")
        }
        .sheet(item: $moving) { scan in
            FolderPickerSheet(initialFolders: folders, currentFolderId: scan.folderId) { folderId in
                Task { await move(scan, to: folderId) }
            }
        }
        .sheet(item: $reparentingFolder) { folder in
            // Reuse the same picker: "Sin carpeta" here means "raíz". Exclude the folder
            // itself and its descendants so the client never even offers an obvious cycle
            // (the server would reject it anyway, this just avoids a round-trip 400).
            let excluded = Set([folder.id]).union(descendantIDs(of: folder.id))
            FolderPickerSheet(initialFolders: folders.filter { !excluded.contains($0.id) },
                              currentFolderId: folder.parentId) { newParentId in
                Task { await performReparentFolder(folder, to: newParentId) }
            }
        }
        .sheet(isPresented: $movingSelection) {
            FolderPickerSheet(initialFolders: folders, currentFolderId: nil) { folderId in
                Task { await moveSelection(to: folderId) }
            }
        }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        if selectionMode {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancelar") { selectionMode = false; selectedScanIDs.removeAll() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Mover (\(selectedScanIDs.count))") { movingSelection = true }
                    .disabled(selectedScanIDs.isEmpty)
            }
        } else {
            // Manual refresh — the library is cached (TTL), so this is the way to force
            // a fresh fetch on demand (pull-to-refresh also works).
            if model.cloud.isSignedIn {
                ToolbarItem(placement: .topBarLeading) {
                    Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Recargar")
                        .disabled(state == .loading)
                }
            }
            // Create a new scan project — the primary action, always available.
            ToolbarItem(placement: .primaryAction) {
                Button { showingNewProject = true } label: {
                    Image(systemName: "plus.circle.fill")
                        .symbolRenderingMode(.hierarchical).font(.title3)
                }
                .accessibilityLabel("Nuevo escaneo")
            }
            if model.cloud.isSignedIn && state == .loaded {
                ToolbarItem(placement: .primaryAction) {
                    Button { newFolderParentId = nil; newFolderText = ""; creatingFolder = true } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .accessibilityLabel("Nueva carpeta")
                }
                if !scans.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Seleccionar") { selectionMode = true }
                    }
                }
            }
        }
    }

    /// Anything to show at all — local projects always count, so the library never
    /// hides behind a full-screen cloud error.
    private var hasAnyContent: Bool {
        !scans.isEmpty || !folders.isEmpty || !localOnlyProjects.isEmpty
    }

    @ViewBuilder private var signedInContent: some View {
        if !hasAnyContent {
            switch state {
            case .loading, .idle:
                ProgressView("Cargando…")
                    .tint(AppColor.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let msg):
                ScrollView {
                    VStack(spacing: Space.lg) {
                        Card {
                            EmptyState(systemImage: "wifi.exclamationmark",
                                       title: "No se pudo cargar", message: msg)
                        }
                        PrimaryButton(title: "Reintentar", systemImage: "arrow.clockwise") {
                            Task { await load() }
                        }
                    }
                    .padding(Space.lg).padding(.top, Space.xxl)
                }.refreshable { await load() }
            case .loaded:
                ScrollView {
                    Card {
                        EmptyState(systemImage: "square.stack.3d.up",
                                   title: "Sin escaneos",
                                   message: "Creá tu primer escaneo con el botón +. Se guarda acá y podés subirlo a la nube y agruparlo en carpetas.")
                    }
                    .padding(Space.lg).padding(.top, Space.xxl)
                }.refreshable { await load() }
            }
        } else {
            // Always show the library (local + any cloud). A cloud error becomes a
            // non-blocking banner instead of hiding everything.
            scanList
        }
    }

    private var scanList: some View {
        List {
            if case .failed(let msg) = state {
                Button { Task { await load() } } label: {
                    HStack(spacing: Space.sm) {
                        Image(systemName: "wifi.exclamationmark").foregroundStyle(AppColor.warning)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("No se pudo sincronizar la nube").font(AppFont.caption)
                                .fontWeight(.semibold).foregroundStyle(AppColor.textPrimary)
                            Text(msg).font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("Reintentar").font(AppFont.caption).foregroundStyle(AppColor.accent)
                    }
                }
                .listRowBackground(AppColor.warning.opacity(0.10))
            }

            ForEach(rootFolders) { folder in
                FolderNodeView(folder: folder, depth: 0, allFolders: folders, allScans: scans,
                              expanded: $expanded, actions: folderActions,
                              scanRow: { scan in AnyView(scanRow(scan)) })
                    .listRowBackground(AppColor.surface)
                    .listRowSeparatorTint(AppColor.separator)
            }

            // Unfiled scans, grouped by date (Hoy / Esta semana / Este mes / Más
            // antiguos) so the library reads as organized even without folders.
            let unfiled = scans(in: nil)
            ForEach(DateBucket.allCases, id: \.self) { b in
                let items = unfiled
                    .filter { dateBucket(for: $0) == b }
                    .sorted { (scanDate($0) ?? .distantPast) > (scanDate($1) ?? .distantPast) }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { scan in
                            scanRow(scan)
                                .listRowBackground(AppColor.surface)
                                .listRowSeparatorTint(AppColor.separator)
                        }
                    } header: {
                        Text(b.title).font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                    }
                }
            }

            // Local-only projects (created on device, not uploaded yet).
            let localOnly = localOnlyProjects
            if !localOnly.isEmpty {
                DisclosureGroup(isExpanded: expansionBinding(Self.deviceKey)) {
                    ForEach(localOnly) { project in localProjectRow(project) }
                } label: {
                    HStack(spacing: Space.md) {
                        IconTile(systemImage: "iphone", tint: AppColor.textSecondary)
                        Text("En este dispositivo").font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        Spacer()
                        StatusPill(text: "\(localOnly.count)", tone: .neutral)
                    }
                }
                .listRowBackground(AppColor.surface)
                .listRowSeparatorTint(AppColor.separator)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await load() }
    }

    /// A local-only project row: taps into its review, badged "Sin subir".
    private func localProjectRow(_ project: ScanProject) -> some View {
        NavigationLink(value: project) {
            HStack(spacing: Space.md) {
                IconTile(systemImage: project.scanType.systemImage,
                         tint: project.scanType.tint, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary).lineLimit(1)
                    Text(project.scanType.displayName).font(AppFont.caption)
                        .foregroundStyle(AppColor.textSecondary)
                }
                Spacer()
                StatusPill(text: "Sin subir", tone: .warning, systemImage: "arrow.up.circle")
            }
        }
        .listRowBackground(AppColor.surface)
        .listRowSeparatorTint(AppColor.separator)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { model.delete(project) } label: {
                Label("Borrar", systemImage: "trash")
            }.tint(AppColor.danger)
        }
    }

    /// Signed-out / offline: the local library plus a compact sign-in nudge.
    private var offlineLibrary: some View {
        Group {
            if model.projects.isEmpty {
                ScrollView {
                    VStack(spacing: Space.xl) {
                        signInNudge
                        Card {
                            EmptyState(systemImage: "square.stack.3d.up",
                                       title: "Sin escaneos",
                                       message: model.cloud.isCloudConfigured
                                       ? "Creá tu primer escaneo con el botón +. Iniciá sesión para sincronizarlos y organizarlos en carpetas."
                                       : "Creá tu primer escaneo con el botón +.")
                        }
                    }
                    .padding(Space.lg)
                    .padding(.top, Space.xl)
                }
            } else {
                List {
                    Section {
                        signInNudge.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    }
                    Section {
                        ForEach(model.projects) { project in localProjectRow(project) }
                    } header: {
                        Text("En este dispositivo").font(AppFont.caption)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .hapticSelection(trigger: goProfileTick)
    }

    /// Sign-in prompt, or the local-mode note when this build has no backend. Pushing
    /// someone toward a login screen that cannot succeed is worse than saying nothing.
    @ViewBuilder private var signInNudge: some View {
        if !model.cloud.isCloudConfigured {
            localModeNote
        } else {
            signInButton
        }
    }

    /// Non-interactive: there is nothing for the user to do here, and the message is
    /// reassurance rather than a call to action.
    private var localModeNote: some View {
        Card {
            HStack(spacing: Space.md) {
                IconTile(systemImage: "iphone", tint: AppColor.textSecondary, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Todo en este dispositivo").font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("Sin nube configurada. Exportá tu .scanpkg y compartilo por AirDrop o Archivos.")
                        .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
        }
    }

    private var signInButton: some View {
        Button {
            goProfileTick += 1
            model.selectedTab = .profile
        } label: {
            Card {
                HStack(spacing: Space.md) {
                    IconTile(systemImage: "icloud.and.arrow.up", tint: AppColor.accent, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sincronizá tus escaneos").font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        Text("Iniciá sesión para subirlos y organizarlos en carpetas.")
                            .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(AppFont.callout)
                        .foregroundStyle(AppColor.textSecondary)
                }
            }
        }
        .buttonStyle(.spring)
    }

    /// Bundled callbacks handed down into the recursive `FolderNodeView` tree, so it doesn't
    /// need a dozen separate closure parameters.
    private var folderActions: FolderNodeActions {
        FolderNodeActions(
            count: { self.scans(in: $0).count },
            onRename: startRenameFolder,
            onDelete: { folderToDelete = $0 },
            onNewSubfolder: { newFolderParentId = $0.id; newFolderText = ""; creatingFolder = true },
            onReparent: { reparentingFolder = $0 },
            onMoveToRoot: { folder in Task { await performReparentFolder(folder, to: nil) } },
            onMoveUp: { folder in Task { await reorder(folder, direction: -1) } },
            onMoveDown: { folder in Task { await reorder(folder, direction: 1) } })
    }

    /// A cloud scan row that OPENS: straight into the review when its package is
    /// already on this device, or download + re-hydrate first when it's cloud-only —
    /// so "en la nube" never means "no se puede abrir/compartir/exportar".
    @ViewBuilder private func scanRow(_ scan: CloudScan) -> some View {
        let local = localProject(for: scan)
        Group {
            if selectionMode {
                CloudScanRow(scan: scan, isSelected: selectedScanIDs.contains(scan.id),
                            selectionMode: true)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if selectedScanIDs.contains(scan.id) { selectedScanIDs.remove(scan.id) }
                        else { selectedScanIDs.insert(scan.id) }
                    }
            } else if let local {
                NavigationLink(value: local) { CloudScanRow(scan: scan, isLocal: true) }
            } else {
                Button { Task { await openCloudScan(scan) } } label: {
                    CloudScanRow(scan: scan, isDownloading: downloading.contains(scan.id))
                }
                .disabled(downloading.contains(scan.id))
            }
        }
        .listRowBackground(AppColor.surface)
        .listRowSeparatorTint(AppColor.separator)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if !selectionMode {
                Button(role: .destructive) {
                    Task { await deleteScan(scan) }
                } label: { Label("Borrar", systemImage: "trash") }
                    .tint(AppColor.danger)
                Button { startRename(scan) } label: {
                    Label("Renombrar", systemImage: "pencil")
                }.tint(AppColor.accent)
                Button { moving = scan } label: {
                    Label("Mover", systemImage: "folder")
                }.tint(.indigo)
            }
        }
    }

    /// The on-device project backing a cloud scan (uploads keep `scanId == project.id`),
    /// only if it actually has its scan persisted locally.
    private func localProject(for scan: CloudScan) -> ScanProject? {
        model.projects.first {
            $0.hasScan && $0.id.uuidString.caseInsensitiveCompare(scan.id) == .orderedSame
        }
    }

    /// Download a cloud-only scan, verify + re-hydrate it as a local project, and open it.
    @MainActor private func openCloudScan(_ scan: CloudScan) async {
        guard !downloading.contains(scan.id) else { return }
        downloading.insert(scan.id)
        defer { downloading.remove(scan.id) }
        do {
            let data = try await model.cloud.downloadScan(id: scan.id)
            let imported = try ScanPackageImporter.imported(from: data, expectedSHA256: scan.sha256)
            let project = model.adoptDownloadedScan(
                imported.savedScan,
                id: UUID(uuidString: scan.id) ?? UUID(),
                name: scan.projectName,
                createdAt: imported.createdAt ?? CloudDate.parse(scan.createdAt),
                objectModelUSDZ: imported.objectModelUSDZ)
            openedProject = project
        } catch let e as CloudError {
            downloadError = e.userMessage
        } catch let e as ScanPackageImporter.ImportError {
            downloadError = String(describing: e)
        } catch {
            downloadError = "No se pudo descargar el escaneo. Revisá tu conexión."
        }
    }

    // MARK: - Grouping helpers

    private var rootFolders: [CloudFolder] {
        folders.filter { $0.parentId == nil }.sorted { $0.position < $1.position }
    }

    /// Local projects that aren't in the cloud yet (id not present among cloud scans).
    /// The scanId a project uploads with IS its local UUID, so we correlate by id.
    private var localOnlyProjects: [ScanProject] {
        let cloudIDs = Set(scans.map { $0.id.uppercased() })
        return model.projects
            .filter { !cloudIDs.contains($0.id.uuidString.uppercased()) }
            .sorted { ($0.updatedAt ?? $0.createdAt) > ($1.updatedAt ?? $1.createdAt) }
    }

    private func scans(in folderId: String?) -> [CloudScan] {
        scans.filter { $0.folderId == folderId }
    }

    // MARK: - Date grouping (organizes the unfiled scans without needing folders)

    enum DateBucket: Int, CaseIterable {
        case today, week, month, older
        var title: String {
            switch self {
            case .today: return "Hoy"
            case .week: return "Esta semana"
            case .month: return "Este mes"
            case .older: return "Más antiguos"
            }
        }
    }

    private func scanDate(_ s: CloudScan) -> Date? { CloudDate.parse(s.updatedAt ?? s.createdAt) }

    private func dateBucket(for s: CloudScan) -> DateBucket {
        guard let date = scanDate(s) else { return .older }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return .today }
        if let week = cal.dateInterval(of: .weekOfYear, for: Date()), week.contains(date) { return .week }
        if let month = cal.dateInterval(of: .month, for: Date()), month.contains(date) { return .month }
        return .older
    }

    /// All folders whose `parentId` chain eventually reaches `id` — used to keep the
    /// reparent picker from offering an obvious cycle.
    private func descendantIDs(of id: String) -> Set<String> {
        var result: Set<String> = []
        var frontier = [id]
        while !frontier.isEmpty {
            let children = folders.filter { f in frontier.contains(f.parentId ?? "") }.map(\.id)
            result.formUnion(children)
            frontier = children
        }
        return result
    }

    private func expansionBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(key) },
                set: { if $0 { expanded.insert(key) } else { expanded.remove(key) } })
    }

    // MARK: - Loading

    /// On appear: show the cached library INSTANTLY (no spinner) if we have one,
    /// then refresh in the background only if it's stale. This kills the reload
    /// flash every time the tab is re-entered.
    @MainActor private func loadInitial() async {
        if model.cloud.libraryLoaded {
            syncFromCache()
            // Silent staleness refresh — no spinner, keeps showing current data.
            try? await model.cloud.loadLibraryIfNeeded()
            syncFromCache()
        } else {
            await load()
        }
    }

    /// Full refresh (mutations + pull-to-refresh). Shows the spinner only when there
    /// is nothing cached yet; otherwise it refreshes under the existing content.
    @MainActor private func load() async {
        if !model.cloud.libraryLoaded { state = .loading }
        do {
            try await model.cloud.refreshLibrary()
            syncFromCache()
        } catch let e as CloudError {
            if model.cloud.libraryLoaded { syncFromCache() } else { state = .failed(e.userMessage) }
        } catch {
            if model.cloud.libraryLoaded { syncFromCache() } else { state = .failed("Error de red.") }
        }
    }

    @MainActor private func syncFromCache() {
        scans = model.cloud.cachedScans
        folders = model.cloud.cachedFolders
        initExpansionIfNeeded()
        state = .loaded
    }

    /// Default every section open on first successful load; user toggles are preserved after that.
    private func initExpansionIfNeeded() {
        guard !didInitExpansion else { return }
        expanded = Set(folders.map(\.id))
        expanded.insert(Self.unfiledKey)
        expanded.insert(Self.deviceKey)
        didInitExpansion = true
    }

    // MARK: - Scan actions

    @MainActor private func deleteScan(_ scan: CloudScan) async {
        do {
            try await model.cloud.deleteScan(id: scan.id)
            withAnimation { scans.removeAll { $0.id == scan.id } }
        } catch {
            await load()   // re-sync on failure
        }
    }

    private func startRename(_ scan: CloudScan) {
        renameText = scan.projectName
        renaming = scan
    }

    @MainActor private func performRename(_ scan: CloudScan, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let updated = try await model.cloud.renameScan(id: scan.id, to: trimmed)
            if let i = scans.firstIndex(where: { $0.id == scan.id }) { scans[i] = updated }
        } catch {
            await load()
        }
    }

    @MainActor private func move(_ scan: CloudScan, to folderId: String?) async {
        do {
            _ = try await model.cloud.moveScan(id: scan.id, toFolder: folderId)
            await load()   // refresh scans + any folder created inside the picker
        } catch {
            await load()
        }
    }

    /// Batch-move the current selection (`PATCH /v1/scans`, CP-0003), then exit selection mode.
    @MainActor private func moveSelection(to folderId: String?) async {
        let ids = Array(selectedScanIDs)
        guard !ids.isEmpty else { return }
        do {
            _ = try await model.cloud.moveScans(ids: ids, toFolder: folderId)
        } catch {
            // fall through to reload either way — see what actually stuck
        }
        selectionMode = false
        selectedScanIDs.removeAll()
        await load()
    }

    // MARK: - Folder actions

    @MainActor private func createFolder(_ name: String, parentId: String?) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let folder = try await model.cloud.createFolder(name: trimmed, parentId: parentId)
            expanded.insert(folder.id)
            if let parentId { expanded.insert(parentId) }   // reveal the new subfolder
            await load()
        } catch {
            await load()
        }
    }

    private func startRenameFolder(_ folder: CloudFolder) {
        renameFolderText = folder.name
        renamingFolder = folder
    }

    @MainActor private func performRenameFolder(_ folder: CloudFolder, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let updated = try await model.cloud.renameFolder(id: folder.id, to: trimmed)
            if let i = folders.firstIndex(where: { $0.id == folder.id }) { folders[i] = updated }
        } catch {
            await load()
        }
    }

    @MainActor private func performReparentFolder(_ folder: CloudFolder, to parentId: String?) async {
        do {
            _ = try await model.cloud.moveFolder(id: folder.id, toParent: parentId)
            await load()
        } catch {
            await load()
        }
    }

    /// Swap `position` with the previous/next sibling (same `parentId`), sorted by
    /// `position`. `direction: -1` moves up, `+1` moves down; a no-op at either end.
    @MainActor private func reorder(_ folder: CloudFolder, direction: Int) async {
        let siblings = folders.filter { $0.parentId == folder.parentId }.sorted { $0.position < $1.position }
        guard let i = siblings.firstIndex(where: { $0.id == folder.id }) else { return }
        let j = i + direction
        guard siblings.indices.contains(j) else { return }
        let other = siblings[j]
        do {
            async let a = model.cloud.reorderFolder(id: folder.id, position: other.position)
            async let b = model.cloud.reorderFolder(id: other.id, position: folder.position)
            _ = try await (a, b)
            await load()
        } catch {
            await load()
        }
    }

    @MainActor private func deleteFolder(_ folder: CloudFolder) async {
        do {
            try await model.cloud.deleteFolder(id: folder.id)
            await load()   // scans inside fall back to "Sin carpeta", children promote to root
        } catch {
            await load()
        }
    }

    // MARK: - Alert bindings

    private var renamingBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }
    private var renamingFolderBinding: Binding<Bool> {
        Binding(get: { renamingFolder != nil }, set: { if !$0 { renamingFolder = nil } })
    }
    private var folderDeleteBinding: Binding<Bool> {
        Binding(get: { folderToDelete != nil }, set: { if !$0 { folderToDelete = nil } })
    }
    private var downloadErrorBinding: Binding<Bool> {
        Binding(get: { downloadError != nil }, set: { if !$0 { downloadError = nil } })
    }
}

/// Callbacks a `FolderNodeView` needs but doesn't own the state for — kept in one struct so
/// the recursive view doesn't take a dozen separate closure parameters.
private struct FolderNodeActions {
    let count: (String) -> Int
    let onRename: (CloudFolder) -> Void
    let onDelete: (CloudFolder) -> Void
    let onNewSubfolder: (CloudFolder) -> Void
    let onReparent: (CloudFolder) -> Void
    let onMoveToRoot: (CloudFolder) -> Void
    let onMoveUp: (CloudFolder) -> Void
    let onMoveDown: (CloudFolder) -> Void
}

/// One node in the folder tree (CP-0003 `parentId`). Recurses into its own children, so
/// sub-folders nest to any depth; a plain function returning `some View` can't call itself,
/// so this needs to be a concrete `View` type instead.
private struct FolderNodeView: View {
    let folder: CloudFolder
    let depth: Int
    let allFolders: [CloudFolder]
    let allScans: [CloudScan]
    @Binding var expanded: Set<String>
    let actions: FolderNodeActions
    let scanRow: (CloudScan) -> AnyView

    private var children: [CloudFolder] {
        allFolders.filter { $0.parentId == folder.id }.sorted { $0.position < $1.position }
    }
    private var scansInside: [CloudScan] {
        allScans.filter { $0.folderId == folder.id }
    }

    var body: some View {
        DisclosureGroup(isExpanded: expansionBinding) {
            ForEach(children) { child in
                FolderNodeView(folder: child, depth: depth + 1, allFolders: allFolders,
                              allScans: allScans, expanded: $expanded, actions: actions, scanRow: scanRow)
            }
            if scansInside.isEmpty && children.isEmpty {
                Text("Vacía")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
            } else {
                ForEach(scansInside) { scan in scanRow(scan) }
            }
        } label: {
            HStack(spacing: Space.md) {
                if depth > 0 {
                    Spacer().frame(width: CGFloat(depth) * Space.lg)
                    Image(systemName: "arrow.turn.down.right")
                        .font(.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                }
                if depth > 0 {
                    IconTile(systemImage: "folder.fill", tint: AppColor.accent, size: 40)
                } else {
                    IconTile(systemImage: "folder.fill", gradient: AppColor.brandGradient)
                }
                Text(folder.name).font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
                Spacer()
                StatusPill(text: "\(actions.count(folder.id))", tone: .neutral)
            }
            .contextMenu {
                Button { actions.onRename(folder) } label: { Label("Renombrar", systemImage: "pencil") }
                Button { actions.onNewSubfolder(folder) } label: {
                    Label("Nueva subcarpeta", systemImage: "folder.badge.plus")
                }
                Button { actions.onReparent(folder) } label: {
                    Label("Mover a otra carpeta", systemImage: "folder")
                }
                if folder.parentId != nil {
                    Button { actions.onMoveToRoot(folder) } label: {
                        Label("Mover a la raíz", systemImage: "arrow.up.to.line")
                    }
                }
                Button { actions.onMoveUp(folder) } label: { Label("Subir", systemImage: "arrow.up") }
                Button { actions.onMoveDown(folder) } label: { Label("Bajar", systemImage: "arrow.down") }
                Button(role: .destructive) { actions.onDelete(folder) } label: {
                    Label("Borrar carpeta", systemImage: "trash")
                }
            }
        }
    }

    private var expansionBinding: Binding<Bool> {
        Binding(get: { expanded.contains(folder.id) },
                set: { if $0 { expanded.insert(folder.id) } else { expanded.remove(folder.id) } })
    }
}

private struct CloudScanRow: View {
    let scan: CloudScan
    var isSelected: Bool = false
    var selectionMode: Bool = false
    /// The scan's package is already on this device (opens instantly).
    var isLocal: Bool = false
    /// A download for this scan is in flight (cloud-only tap).
    var isDownloading: Bool = false

    var body: some View {
        HStack(spacing: Space.md) {
            if selectionMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? AppColor.accent : AppColor.textSecondary)
            }
            IconTile(systemImage: "cube.transparent", gradient: AppColor.brandGradient)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(scan.projectName).font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
                HStack(spacing: Space.sm) {
                    StatusPill(text: scan.status == "complete" ? "Completo" : "Borrador",
                               tone: scan.status == "complete" ? .success : .warning)
                    Text(sizeString).font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                }
                Text(dateString).font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
            }
            Spacer()
            // Cloud-only rows announce "tap = download"; a spinner while it's in flight.
            if !selectionMode && !isLocal {
                if isDownloading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(AppFont.callout).foregroundStyle(AppColor.accent)
                        .accessibilityLabel("Descargar para abrir")
                }
            }
        }
        .padding(.vertical, Space.xs)
    }

    private var sizeString: String {
        ByteCountFormatter.string(fromByteCount: Int64(scan.sizeBytes), countStyle: .file)
    }
    private var dateString: String {
        guard let d = CloudDate.parse(scan.createdAt) else { return "" }
        return d.formatted(date: .abbreviated, time: .shortened)
    }
}
