import Foundation

/// Orchestrates: build the `.scanpkg`, verify it, then hand it to the chosen
/// `ScanPackageExporter`. The scanning/UI layers depend on this, not on concrete
/// exporters, so a future `GoogleDriveApiExporter` slots in without changes here.
@MainActor
public struct FileExportService {

    public init() {}

    public func exporter(for destination: ExportDestination) -> ScanPackageExporter? {
        switch destination {
        case .shareSheet: return ShareSheetExporter()
        case .filesApp: return SystemDocumentExporter()
        case .localDebug: return LocalDebugExporter()
        case .googleDriveAPI: return nil // not implemented yet
        }
    }

    /// Build the package and export it. Returns the built package metadata.
    @discardableResult
    public func buildAndExport(builder: ScanPackageBuilder,
                               to destination: ExportDestination) async throws -> ScanPackageBuilder.Package {
        let package = try builder.build()
        guard let exporter = exporter(for: destination) else {
            throw ExportServiceError.destinationUnavailable(destination)
        }
        try await exporter.export(packageURL: package.url,
                                  sidecarURLs: [package.sidecarURL].compactMap { $0 })
        return package
    }

    public enum ExportServiceError: Error, CustomStringConvertible {
        case destinationUnavailable(ExportDestination)
        public var description: String {
            switch self {
            case .destinationUnavailable(let d):
                return "Destino no disponible: \(d.displayName)"
            }
        }
    }
}
