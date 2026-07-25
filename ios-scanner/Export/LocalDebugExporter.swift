import Foundation

/// Copies a `.scanpkg` into the app's Documents directory (visible via the Files
/// app when `UIFileSharingEnabled` is on) for debugging without going through the
/// document picker.
public struct LocalDebugExporter: ScanPackageExporter {

    public var directory: URL

    public init(directory: URL? = nil) {
        self.directory = directory
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Exports", isDirectory: true)
    }

    public func export(packageURL: URL, sidecarURLs: [URL]) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for src in [packageURL] + sidecarURLs {
            let dest = directory.appendingPathComponent(src.lastPathComponent)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: src, to: dest)
        }
    }
}
