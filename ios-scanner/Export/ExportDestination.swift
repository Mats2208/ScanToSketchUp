import Foundation

/// User-facing export destinations. `filesApp` covers Google Drive today (the user
/// picks Drive in the iOS Files sheet). `googleDriveAPI` is a placeholder for a
/// future direct integration — added without touching the scanning/packaging code.
public enum ExportDestination: String, CaseIterable, Identifiable {
    case shareSheet       // AirDrop, Mail, Messages, Drive app, Files, third-party…
    case filesApp         // document picker (save into Files / Google Drive)
    case localDebug
    case googleDriveAPI   // future; not yet available

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .shareSheet: return "Compartir (AirDrop, Mail…)"
        case .filesApp: return "Guardar en Archivos"
        case .localDebug: return "Guardar local (debug)"
        case .googleDriveAPI: return "Google Drive API (próximamente)"
        }
    }

    public var systemImage: String {
        switch self {
        case .shareSheet: return "square.and.arrow.up"
        case .filesApp: return "folder"
        case .localDebug: return "ladybug"
        case .googleDriveAPI: return "cloud"
        }
    }

    public var isAvailable: Bool {
        switch self {
        case .shareSheet, .filesApp, .localDebug: return true
        case .googleDriveAPI: return false
        }
    }
}

/// Abstraction over "get this `.scanpkg` to its destination". New destinations
/// (e.g. `GoogleDriveApiExporter`) conform to this without changing the scanner.
///
/// `sidecarURLs` are optional companion files (e.g. the `.scanpkg.sha256` integrity
/// sidecar) that should travel with the package when the destination supports it.
public protocol ScanPackageExporter {
    func export(packageURL: URL, sidecarURLs: [URL]) async throws
}

public extension ScanPackageExporter {
    func export(packageURL: URL) async throws {
        try await export(packageURL: packageURL, sidecarURLs: [])
    }
}
