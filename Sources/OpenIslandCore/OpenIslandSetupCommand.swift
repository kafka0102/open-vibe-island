import Foundation

public enum OpenIslandSetupError: Error, LocalizedError, Equatable {
    case usage
    case missingValue(String)
    case unexpectedArgument(String)

    public var errorDescription: String? {
        switch self {
        case .usage:
            """
            Usage:
              swift run OpenIslandSetup install [--hooks-binary /abs/path/to/OpenIslandHooks] [--codex-dir /abs/path/to/.codex]
              swift run OpenIslandSetup uninstall [--codex-dir /abs/path/to/.codex]
              swift run OpenIslandSetup status [--hooks-binary /abs/path/to/OpenIslandHooks] [--codex-dir /abs/path/to/.codex]
              swift run OpenIslandSetup installClaude [--hooks-binary /abs/path/to/OpenIslandHooks] [--claude-dir /abs/path/to/.claude]
              swift run OpenIslandSetup uninstallClaude [--claude-dir /abs/path/to/.claude]
              swift run OpenIslandSetup statusClaude [--hooks-binary /abs/path/to/OpenIslandHooks] [--claude-dir /abs/path/to/.claude]
              swift run OpenIslandSetup installKimi [--hooks-binary /abs/path/to/OpenIslandHooks] [--kimi-dir /abs/path/to/.kimi]
              swift run OpenIslandSetup uninstallKimi [--kimi-dir /abs/path/to/.kimi]
              swift run OpenIslandSetup statusKimi [--hooks-binary /abs/path/to/OpenIslandHooks] [--kimi-dir /abs/path/to/.kimi]
              swift run OpenIslandSetup installGrok [--hooks-binary /abs/path/to/OpenIslandHooks] [--grok-dir /abs/path/to/.grok]
              swift run OpenIslandSetup uninstallGrok [--grok-dir /abs/path/to/.grok]
              swift run OpenIslandSetup statusGrok [--hooks-binary /abs/path/to/OpenIslandHooks] [--grok-dir /abs/path/to/.grok]
              swift run OpenIslandSetup installAntigravity [--hooks-binary /abs/path/to/OpenIslandHooks] [--antigravity-dir /abs/path/to/.gemini/config]
              swift run OpenIslandSetup uninstallAntigravity [--antigravity-dir /abs/path/to/.gemini/config]
              swift run OpenIslandSetup statusAntigravity [--hooks-binary /abs/path/to/OpenIslandHooks] [--antigravity-dir /abs/path/to/.gemini/config]
            """
        case let .missingValue(flag):
            "Missing value for \(flag)"
        case let .unexpectedArgument(argument):
            "Unexpected argument: \(argument)"
        }
    }
}

public struct OpenIslandSetupCommand: Sendable {
    public enum Action: String, Sendable {
        case install
        case uninstall
        case status
        case installClaude
        case uninstallClaude
        case statusClaude
        case installKimi
        case uninstallKimi
        case statusKimi
        case installGrok
        case uninstallGrok
        case statusGrok
        case installAntigravity
        case uninstallAntigravity
        case statusAntigravity
    }

    public let action: Action
    public let codexDirectory: URL
    public let claudeDirectory: URL
    public let kimiDirectory: URL
    public let grokDirectory: URL
    public let antigravityDirectory: URL
    public let hooksBinary: URL?
    public let managedHooksBinaryURL: URL

    public init(
        arguments: [String],
        managedHooksBinaryURL: URL = ManagedHooksBinary.defaultURL(),
        hooksBinaryLocator: () -> URL? = { HooksBinaryLocator.locate() }
    ) throws {
        guard let rawAction = arguments.first,
              let action = Action(rawValue: rawAction) else {
            throw OpenIslandSetupError.usage
        }

        self.action = action

        var hooksBinary: URL?
        var codexDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        var claudeDirectory = ClaudeConfigDirectory.resolved()
        var kimiDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kimi", isDirectory: true)
        var grokDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok", isDirectory: true)
        var antigravityDirectory = AntigravityHookInstallationManager.defaultConfigDirectory()

        var index = 1
        while index < arguments.count {
            switch arguments[index] {
            case "--hooks-binary":
                index += 1
                guard index < arguments.count else {
                    throw OpenIslandSetupError.missingValue("--hooks-binary")
                }
                hooksBinary = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--codex-dir":
                index += 1
                guard index < arguments.count else {
                    throw OpenIslandSetupError.missingValue("--codex-dir")
                }
                codexDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--claude-dir":
                index += 1
                guard index < arguments.count else {
                    throw OpenIslandSetupError.missingValue("--claude-dir")
                }
                claudeDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--kimi-dir":
                index += 1
                guard index < arguments.count else {
                    throw OpenIslandSetupError.missingValue("--kimi-dir")
                }
                kimiDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--grok-dir":
                index += 1
                guard index < arguments.count else {
                    throw OpenIslandSetupError.missingValue("--grok-dir")
                }
                grokDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--antigravity-dir":
                index += 1
                guard index < arguments.count else {
                    throw OpenIslandSetupError.missingValue("--antigravity-dir")
                }
                antigravityDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            default:
                throw OpenIslandSetupError.unexpectedArgument(arguments[index])
            }

            index += 1
        }

        let requiresBinary: Bool = switch action {
        case .install, .installClaude, .installKimi, .installGrok, .installAntigravity:
            true
        default:
            false
        }
        if requiresBinary, hooksBinary == nil {
            hooksBinary = hooksBinaryLocator()
        }

        self.codexDirectory = codexDirectory
        self.claudeDirectory = claudeDirectory
        self.kimiDirectory = kimiDirectory
        self.grokDirectory = grokDirectory
        self.antigravityDirectory = antigravityDirectory
        self.hooksBinary = hooksBinary
        self.managedHooksBinaryURL = managedHooksBinaryURL.standardizedFileURL
    }

    @discardableResult
    public func run() throws -> [String] {
        switch action {
        case .install:
            try install()
        case .uninstall:
            try uninstall()
        case .status:
            try status()
        case .installClaude:
            try installClaude()
        case .uninstallClaude:
            try uninstallClaude()
        case .statusClaude:
            try statusClaude()
        case .installKimi:
            try installKimi()
        case .uninstallKimi:
            try uninstallKimi()
        case .statusKimi:
            try statusKimi()
        case .installGrok:
            try installGrok()
        case .uninstallGrok:
            try uninstallGrok()
        case .statusGrok:
            try statusGrok()
        case .installAntigravity:
            try installAntigravity()
        case .uninstallAntigravity:
            try uninstallAntigravity()
        case .statusAntigravity:
            try statusAntigravity()
        }
    }

    private func install() throws -> [String] {
        guard let hooksBinary else {
            throw OpenIslandSetupError.usage
        }

        let manager = CodexHookInstallationManager(
            codexDirectory: codexDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        var lines = [
            "Installed Open Island 2 Codex hooks.",
            "Codex dir: \(status.codexDirectory.path)",
            "Hooks binary: \(hooksBinary.path)",
        ]
        if status.manifest?.enabledCodexHooksFeature == true {
            lines.append("Updated config.toml to enable Codex hooks")
        } else {
            lines.append("config.toml already had Codex hooks enabled")
        }
        return lines
    }

    private func uninstall() throws -> [String] {
        let manager = CodexHookInstallationManager(
            codexDirectory: codexDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.uninstall()

        var lines = [
            "Removed Open Island 2 Codex hooks.",
            "Codex dir: \(status.codexDirectory.path)",
        ]
        if FileManager.default.fileExists(atPath: status.hooksURL.path) {
            lines.append("Preserved unrelated hooks.json entries.")
        }
        return lines
    }

    private func status() throws -> [String] {
        let manager = CodexHookInstallationManager(
            codexDirectory: codexDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        var lines = [
            "Codex dir: \(status.codexDirectory.path)",
            "Feature flag enabled: \(status.featureFlagEnabled ? "yes" : "no")",
            "Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")",
            "Managed command stale: \(status.managedCommandIsStale ? "yes" : "no")",
        ]
        if let hooksBinary {
            lines.append("Hooks binary: \(hooksBinary.path)")
        }
        if let manifest = status.manifest {
            lines.append("Manifest: present")
            lines.append("Feature enabled by installer: \(manifest.enabledCodexHooksFeature ? "yes" : "no")")
        } else {
            lines.append("Manifest: missing")
        }
        return lines
    }

    private func installClaude() throws -> [String] {
        guard let hooksBinary else {
            throw OpenIslandSetupError.usage
        }

        let manager = ClaudeHookInstallationManager(
            claudeDirectory: claudeDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        var lines = [
            "Installed Open Island 2 Claude hooks.",
            "Claude dir: \(status.claudeDirectory.path)",
            "Hooks binary: \(hooksBinary.path)",
        ]
        if status.hasClaudeIslandHooks {
            lines.append("Note: claude-island hooks are still present alongside Open Island 2 hooks.")
        }
        return lines
    }

    private func uninstallClaude() throws -> [String] {
        let manager = ClaudeHookInstallationManager(
            claudeDirectory: claudeDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.uninstall()

        var lines = [
            "Removed Open Island 2 Claude hooks.",
            "Claude dir: \(status.claudeDirectory.path)",
        ]
        if status.hasClaudeIslandHooks {
            lines.append("Preserved claude-island hooks.")
        }
        return lines
    }

    private func statusClaude() throws -> [String] {
        let manager = ClaudeHookInstallationManager(
            claudeDirectory: claudeDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        var lines = [
            "Claude dir: \(status.claudeDirectory.path)",
            "Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")",
            "Managed command stale: \(status.managedCommandIsStale ? "yes" : "no")",
            "claude-island hooks present: \(status.hasClaudeIslandHooks ? "yes" : "no")",
        ]
        if let hooksBinary {
            lines.append("Hooks binary: \(hooksBinary.path)")
        }
        if let manifest = status.manifest {
            lines.append("Manifest: present")
            lines.append("Hook command: \(manifest.hookCommand)")
        } else {
            lines.append("Manifest: missing")
        }
        return lines
    }

    private func installKimi() throws -> [String] {
        guard let hooksBinary else {
            throw OpenIslandSetupError.usage
        }

        let manager = KimiHookInstallationManager(
            kimiDirectory: kimiDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        return [
            "Installed Open Island 2 Kimi hooks.",
            "Kimi dir: \(status.kimiDirectory.path)",
            "Hooks binary: \(hooksBinary.path)",
        ]
    }

    private func uninstallKimi() throws -> [String] {
        let manager = KimiHookInstallationManager(
            kimiDirectory: kimiDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.uninstall()

        var lines = [
            "Removed Open Island 2 Kimi hooks.",
            "Kimi dir: \(status.kimiDirectory.path)",
        ]
        if FileManager.default.fileExists(atPath: status.configURL.path) {
            lines.append("Preserved unrelated [[hooks]] entries in config.toml.")
        }
        return lines
    }

    private func statusKimi() throws -> [String] {
        let manager = KimiHookInstallationManager(
            kimiDirectory: kimiDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        var lines = [
            "Kimi dir: \(status.kimiDirectory.path)",
            "Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")",
            "Managed command stale: \(status.managedCommandIsStale ? "yes" : "no")",
        ]
        if let hooksBinary {
            lines.append("Hooks binary: \(hooksBinary.path)")
        }
        if let manifest = status.manifest {
            lines.append("Manifest: present")
            lines.append("Hook command: \(manifest.hookCommand)")
        } else {
            lines.append("Manifest: missing")
        }
        return lines
    }

    private func installGrok() throws -> [String] {
        guard let hooksBinary else {
            throw OpenIslandSetupError.usage
        }

        let manager = GrokHookInstallationManager(
            grokDirectory: grokDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        return [
            "Installed Open Island 2 Grok hooks.",
            "Grok dir: \(status.grokDirectory.path)",
            "Hooks file: \(status.hooksURL.path)",
            "Hooks binary: \(hooksBinary.path)",
        ]
    }

    private func uninstallGrok() throws -> [String] {
        let manager = GrokHookInstallationManager(
            grokDirectory: grokDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.uninstall()

        var lines = [
            "Removed Open Island 2 Grok hooks.",
            "Grok dir: \(status.grokDirectory.path)",
        ]
        if FileManager.default.fileExists(atPath: status.hooksURL.path) {
            lines.append("Note: hooks file still present.")
        }
        return lines
    }

    private func statusGrok() throws -> [String] {
        let manager = GrokHookInstallationManager(
            grokDirectory: grokDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        var lines = [
            "Grok dir: \(status.grokDirectory.path)",
            "Hooks file: \(status.hooksURL.path)",
            "Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")",
            "Managed command stale: \(status.managedCommandIsStale ? "yes" : "no")",
        ]
        if let hooksBinary {
            lines.append("Hooks binary: \(hooksBinary.path)")
        }
        if let manifest = status.manifest {
            lines.append("Manifest: present")
            lines.append("Hook command: \(manifest.hookCommand)")
        } else {
            lines.append("Manifest: missing")
        }
        return lines
    }

    private func installAntigravity() throws -> [String] {
        guard let hooksBinary else {
            throw OpenIslandSetupError.usage
        }

        let manager = AntigravityHookInstallationManager(
            antigravityDirectory: antigravityDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        return [
            "Installed Open Island 2 Antigravity hooks.",
            "Antigravity dir: \(status.antigravityDirectory.path)",
            "Hooks file: \(status.hooksURL.path)",
            "Hooks binary: \(hooksBinary.path)",
        ]
    }

    private func uninstallAntigravity() throws -> [String] {
        let manager = AntigravityHookInstallationManager(
            antigravityDirectory: antigravityDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.uninstall()

        var lines = [
            "Removed Open Island 2 Antigravity hooks.",
            "Antigravity dir: \(status.antigravityDirectory.path)",
        ]
        if FileManager.default.fileExists(atPath: status.hooksURL.path) {
            lines.append("Preserved unrelated hooks.json entries.")
        }
        return lines
    }

    private func statusAntigravity() throws -> [String] {
        let manager = AntigravityHookInstallationManager(
            antigravityDirectory: antigravityDirectory,
            managedHooksBinaryURL: managedHooksBinaryURL
        )
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        var lines = [
            "Antigravity dir: \(status.antigravityDirectory.path)",
            "Hooks file: \(status.hooksURL.path)",
            "Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")",
            "Managed command stale: \(status.managedCommandIsStale ? "yes" : "no")",
        ]
        if let hooksBinary {
            lines.append("Hooks binary: \(hooksBinary.path)")
        }
        if let manifest = status.manifest {
            lines.append("Manifest: present")
            lines.append("Hook command: \(manifest.hookCommand)")
        } else {
            lines.append("Manifest: missing")
        }
        return lines
    }
}
