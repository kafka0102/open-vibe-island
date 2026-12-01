import Foundation

public struct AntigravityHookInstallationStatus: Equatable, Sendable {
    public var antigravityDirectory: URL
    public var hooksURL: URL
    public var manifestURL: URL
    public var hooksBinaryURL: URL?
    public var managedHooksPresent: Bool
    /// Managed hooks are present, but the recorded command does not invoke
    /// the current managed binary. Does not change `managedHooksPresent`.
    public var managedCommandIsStale: Bool
    public var manifest: AntigravityHookInstallerManifest?

    public init(
        antigravityDirectory: URL,
        hooksURL: URL,
        manifestURL: URL,
        hooksBinaryURL: URL?,
        managedHooksPresent: Bool,
        managedCommandIsStale: Bool = false,
        manifest: AntigravityHookInstallerManifest?
    ) {
        self.antigravityDirectory = antigravityDirectory
        self.hooksURL = hooksURL
        self.manifestURL = manifestURL
        self.hooksBinaryURL = hooksBinaryURL
        self.managedHooksPresent = managedHooksPresent
        self.managedCommandIsStale = managedCommandIsStale
        self.manifest = manifest
    }
}

public final class AntigravityHookInstallationManager: @unchecked Sendable {
    public let antigravityDirectory: URL
    public let managedHooksBinaryURL: URL
    private let fileManager: FileManager

    public static func defaultConfigDirectory(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)
    }

    public init(
        antigravityDirectory: URL = AntigravityHookInstallationManager.defaultConfigDirectory(),
        managedHooksBinaryURL: URL = ManagedHooksBinary.defaultURL(),
        fileManager: FileManager = .default
    ) {
        self.antigravityDirectory = antigravityDirectory
        self.managedHooksBinaryURL = managedHooksBinaryURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public var hooksURL: URL {
        antigravityDirectory.appendingPathComponent("hooks.json")
    }

    public var manifestURL: URL {
        antigravityDirectory.appendingPathComponent(AntigravityHookInstallerManifest.fileName)
    }

    public func status(hooksBinaryURL: URL? = nil) throws -> AntigravityHookInstallationStatus {
        let resolvedBinaryURL = resolvedHooksBinaryURL(explicitURL: hooksBinaryURL)
        let hooksData = try? Data(contentsOf: hooksURL)
        // Corrupt/partial manifests must not block status reads — treat as absent.
        let manifest = loadManifest(at: manifestURL)
        let managedCommand = manifest?.hookCommand
            ?? resolvedBinaryURL.map { AntigravityHookInstaller.hookCommand(for: $0.path) }
        let managedHooksPresent = AntigravityHookInstaller.managedHooksPresent(
            in: hooksData,
            managedCommand: managedCommand
        )

        let recordedCommands = AntigravityHookInstaller.recordedManagedCommands(
            in: hooksData,
            managedCommand: managedCommand
        )
        let hooksUseCurrentBinary = !recordedCommands.isEmpty
            && recordedCommands.allSatisfy {
                ManagedHooksBinary.commandUsesCurrentBinary($0, managedBinaryURL: managedHooksBinaryURL)
            }
        let manifestUsesCurrentBinary = manifest.map {
            ManagedHooksBinary.commandUsesCurrentBinary($0.hookCommand, managedBinaryURL: managedHooksBinaryURL)
        } ?? true
        let managedCommandIsStale = managedHooksPresent
            && (!hooksUseCurrentBinary || !manifestUsesCurrentBinary)

        return AntigravityHookInstallationStatus(
            antigravityDirectory: antigravityDirectory,
            hooksURL: hooksURL,
            manifestURL: manifestURL,
            hooksBinaryURL: resolvedBinaryURL,
            managedHooksPresent: managedHooksPresent,
            managedCommandIsStale: managedCommandIsStale,
            manifest: manifest
        )
    }

    @discardableResult
    public func install(hooksBinaryURL: URL) throws -> AntigravityHookInstallationStatus {
        let existingData: Data? = fileManager.fileExists(atPath: hooksURL.path)
            ? try Data(contentsOf: hooksURL)
            : nil
        let targetCommand = AntigravityHookInstaller.hookCommand(for: managedHooksBinaryURL.path)
        let mutation = try AntigravityHookInstaller.installHooksJSON(
            existingData: existingData,
            hookCommand: targetCommand
        )

        try fileManager.createDirectory(at: antigravityDirectory, withIntermediateDirectories: true)

        let installedBinaryURL = try ManagedHooksBinary.install(
            from: hooksBinaryURL,
            to: managedHooksBinaryURL,
            fileManager: fileManager
        )
        let command = AntigravityHookInstaller.hookCommand(for: installedBinaryURL.path)

        if mutation.changed {
            if fileManager.fileExists(atPath: hooksURL.path) {
                try backupFile(at: hooksURL)
            }
            if let contents = mutation.contents {
                try contents.write(to: hooksURL, options: .atomic)
            }
        }

        // Rewrite manifest whenever the command changes or the previous
        // file was missing/corrupt (loadManifest returns nil in both cases).
        let previousManifest = loadManifest(at: manifestURL)
        if previousManifest?.hookCommand != command {
            let manifest = AntigravityHookInstallerManifest(hookCommand: command)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(manifest).write(to: manifestURL, options: .atomic)
        }

        return try status(hooksBinaryURL: installedBinaryURL)
    }

    @discardableResult
    public func uninstall() throws -> AntigravityHookInstallationStatus {
        let manifest = loadManifest(at: manifestURL)

        if fileManager.fileExists(atPath: hooksURL.path) {
            let existingData = try Data(contentsOf: hooksURL)
            let mutation = try AntigravityHookInstaller.uninstallHooksJSON(
                existingData: existingData,
                managedCommand: manifest?.hookCommand
            )

            if mutation.changed {
                try backupFile(at: hooksURL)
                if let contents = mutation.contents {
                    try contents.write(to: hooksURL, options: .atomic)
                } else {
                    try fileManager.removeItem(at: hooksURL)
                }
            }
        }

        if fileManager.fileExists(atPath: manifestURL.path) {
            try fileManager.removeItem(at: manifestURL)
        }

        return try status()
    }

    /// Returns nil when the file is missing or unreadable/corrupt so status
    /// and reinstall can still proceed.
    private func loadManifest(at url: URL) -> AntigravityHookInstallerManifest? {
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(AntigravityHookInstallerManifest.self, from: data)
    }

    private func resolvedHooksBinaryURL(explicitURL: URL?) -> URL? {
        if let explicitURL {
            return explicitURL.standardizedFileURL
        }

        guard fileManager.isExecutableFile(atPath: managedHooksBinaryURL.path) else {
            return nil
        }

        return managedHooksBinaryURL
    }

    private func backupFile(at url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let timestamp = formatter.string(from: .now).replacingOccurrences(of: ":", with: "-")
        let backupURL = url.appendingPathExtension("backup.\(timestamp)")
        if fileManager.fileExists(atPath: backupURL.path) {
            try fileManager.removeItem(at: backupURL)
        }
        try fileManager.copyItem(at: url, to: backupURL)
    }
}
