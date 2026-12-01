import Foundation

public struct AntigravityHookInstallerManifest: Equatable, Codable, Sendable {
    public static let fileName = "open-island-antigravity-hooks-install.json"

    public var hookCommand: String
    public var installedAt: Date

    public init(hookCommand: String, installedAt: Date = .now) {
        self.hookCommand = hookCommand
        self.installedAt = installedAt
    }
}

public struct AntigravityHookFileMutation: Equatable, Sendable {
    public var contents: Data?
    public var changed: Bool
    public var managedHooksPresent: Bool

    public init(contents: Data?, changed: Bool, managedHooksPresent: Bool) {
        self.contents = contents
        self.changed = changed
        self.managedHooksPresent = managedHooksPresent
    }

    public var hasRemainingHooks: Bool {
        contents != nil
    }
}

public enum AntigravityHookInstallerError: Error, LocalizedError, Equatable {
    case invalidHooksJSON
    case managedEntryNotOwnedByOpenIsland

    public var errorDescription: String? {
        switch self {
        case .invalidHooksJSON:
            "The existing Antigravity hooks file is not valid JSON."
        case .managedEntryNotOwnedByOpenIsland:
            "Refusing to uninstall \"\(AntigravityHookInstaller.managedHookName)\" from Antigravity hooks.json: the entry is not managed by Open Island 2."
        }
    }
}

/// Installs Open Island's managed Antigravity CLI (`agy`) hooks under the
/// top-level `"open-island"` key in `~/.gemini/config/hooks.json` without
/// disturbing sibling user-configured named hooks (e.g. `"orca-status"`).
public enum AntigravityHookInstaller {
    public static let managedHookName = "open-island"
    public static let managedTimeout = 45

    public struct EventSpec: Equatable, Sendable {
        public let name: String
        public let grouped: Bool
        public let matcher: String?
        public let timeout: Int

        public init(name: String, grouped: Bool, matcher: String?, timeout: Int) {
            self.name = name
            self.grouped = grouped
            self.matcher = matcher
            self.timeout = timeout
        }
    }

    /// Managed non-blocking event set registered by Open Island.
    ///
    /// `PreToolUse` is deliberately omitted so Open Island never interferes
    /// with `agy`'s permission engine.
    public static let requiredEventSpecs: [EventSpec] = [
        EventSpec(name: "SessionStart", grouped: false, matcher: nil, timeout: managedTimeout),
        EventSpec(name: "PreInvocation", grouped: false, matcher: nil, timeout: managedTimeout),
        EventSpec(name: "PostInvocation", grouped: false, matcher: nil, timeout: managedTimeout),
        EventSpec(name: "PostToolUse", grouped: true, matcher: "*", timeout: managedTimeout),
        EventSpec(name: "Stop", grouped: false, matcher: nil, timeout: managedTimeout),
    ]

    public static var requiredEventNames: [String] {
        requiredEventSpecs.map(\.name)
    }

    public static func hookCommand(for binaryPath: String) -> String {
        "\(shellQuote(binaryPath)) --source antigravity"
    }

    public static func installHooksJSON(
        existingData: Data? = nil,
        hookCommand: String
    ) throws -> AntigravityHookFileMutation {
        let existingRoot = try loadRootObject(from: existingData)
        var updatedRoot = existingRoot
        updatedRoot[managedHookName] = managedEntry(hookCommand: hookCommand)

        if let existingData, NSDictionary(dictionary: existingRoot).isEqual(to: updatedRoot) {
            return AntigravityHookFileMutation(
                contents: existingData,
                changed: false,
                managedHooksPresent: true
            )
        }

        let data = try serialize(updatedRoot)
        let changed = data != existingData
        return AntigravityHookFileMutation(
            contents: data,
            changed: changed,
            managedHooksPresent: true
        )
    }

    public static func uninstallHooksJSON(
        existingData: Data?,
        managedCommand: String? = nil
    ) throws -> AntigravityHookFileMutation {
        guard let existingData else {
            return AntigravityHookFileMutation(
                contents: nil,
                changed: false,
                managedHooksPresent: false
            )
        }

        var rootObject = try loadRootObject(from: existingData)
        guard let existingEntry = rootObject[managedHookName] else {
            return AntigravityHookFileMutation(
                contents: existingData,
                changed: false,
                managedHooksPresent: false
            )
        }

        guard isOpenIslandOwnedManagedEntry(existingEntry, managedCommand: managedCommand) else {
            throw AntigravityHookInstallerError.managedEntryNotOwnedByOpenIsland
        }

        rootObject.removeValue(forKey: managedHookName)
        if rootObject.isEmpty {
            return AntigravityHookFileMutation(
                contents: nil,
                changed: true,
                managedHooksPresent: false
            )
        }

        let data = try serialize(rootObject)
        return AntigravityHookFileMutation(
            contents: data,
            changed: true,
            managedHooksPresent: false
        )
    }

    /// Managed integration is present only when `"open-island"` exists,
    /// `enabled` is not `false`, and **every** required event contains an
    /// Open Island Antigravity command hook in the expected flat/grouped shape.
    ///
    /// Commercial Vibe Island commands (`vibe-island-bridge --source antigravity`)
    /// do **not** count as Open Island installed.
    public static func managedHooksPresent(in data: Data?, managedCommand: String?) -> Bool {
        guard let entry = managedEntryObject(in: data) else {
            return false
        }

        if let enabled = entry["enabled"] as? Bool, !enabled {
            return false
        }

        for spec in requiredEventSpecs {
            guard let items = entry[spec.name] as? [Any] else {
                return false
            }

            let commands = extractCommands(from: items, grouped: spec.grouped)
            let hasManaged = commands.contains {
                isOpenIslandManagedAntigravityCommand($0, managedCommand: managedCommand)
            }
            if !hasManaged {
                return false
            }
        }

        return true
    }

    /// Returns all Open Island Antigravity hook commands recorded across the
    /// required events under `"open-island"`. Used by the installation manager
    /// to detect stale binary paths even if the manifest is missing or corrupt.
    public static func recordedManagedCommands(in data: Data?, managedCommand: String?) -> [String] {
        guard let entry = managedEntryObject(in: data) else {
            return []
        }

        var commands: [String] = []
        for spec in requiredEventSpecs {
            guard let items = entry[spec.name] as? [Any] else {
                continue
            }
            for command in extractCommands(from: items, grouped: spec.grouped)
                where isOpenIslandManagedAntigravityCommand(command, managedCommand: managedCommand) {
                commands.append(command)
            }
        }
        return commands
    }

    /// True when the `"open-island"` entry contains at least one recognizably
    /// Open Island Antigravity hook command (in either flat or grouped form).
    /// Used to refuse uninstalling user-authored `"open-island"` entries.
    public static func isOpenIslandOwnedManagedEntry(
        _ entryValue: Any,
        managedCommand: String? = nil
    ) -> Bool {
        guard let entry = entryValue as? [String: Any] else {
            return false
        }

        for value in entry.values {
            guard let items = value as? [Any] else {
                continue
            }
            let flatCommands = extractCommands(from: items, grouped: false)
            let groupedCommands = extractCommands(from: items, grouped: true)
            if (flatCommands + groupedCommands).contains(where: {
                isOpenIslandManagedAntigravityCommand($0, managedCommand: managedCommand)
            }) {
                return true
            }
        }

        return false
    }

    private static func managedEntryObject(in data: Data?) -> [String: Any]? {
        guard let data,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = root[managedHookName] as? [String: Any] else {
            return nil
        }
        return entry
    }

    private static func extractCommands(from items: [Any], grouped: Bool) -> [String] {
        var commands: [String] = []
        for item in items {
            guard let dictionary = item as? [String: Any] else {
                continue
            }

            if grouped {
                guard let hooks = dictionary["hooks"] as? [Any] else {
                    continue
                }
                for hookItem in hooks {
                    guard let hook = hookItem as? [String: Any],
                          let command = commandString(from: hook) else {
                        continue
                    }
                    commands.append(command)
                }
            } else {
                if let command = commandString(from: dictionary) {
                    commands.append(command)
                }
            }
        }
        return commands
    }

    private static func commandString(from hook: [String: Any]) -> String? {
        guard let command = hook["command"] as? String else {
            return nil
        }
        if let type = hook["type"] as? String, type != "command" {
            return nil
        }
        return command
    }

    /// Open Island only — never treat Vibe Island as our install.
    private static func isOpenIslandManagedAntigravityCommand(
        _ command: String,
        managedCommand: String?
    ) -> Bool {
        if let managedCommand, command == managedCommand {
            return true
        }

        let normalized = command.lowercased()
        guard normalized.contains("--source antigravity") else {
            return false
        }

        return normalized.contains("openislandhooks")
            || normalized.contains("open-island-bridge")
    }

    private static func managedEntry(hookCommand: String) -> [String: Any] {
        var entry: [String: Any] = [:]
        for spec in requiredEventSpecs {
            let handler: [String: Any] = [
                "type": "command",
                "command": hookCommand,
                "timeout": spec.timeout,
            ]
            if spec.grouped {
                var group: [String: Any] = [
                    "hooks": [handler],
                ]
                if let matcher = spec.matcher {
                    group["matcher"] = matcher
                }
                entry[spec.name] = [group]
            } else {
                entry[spec.name] = [handler]
            }
        }
        return entry
    }

    private static func loadRootObject(from data: Data?) throws -> [String: Any] {
        guard let data else {
            return [:]
        }

        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw AntigravityHookInstallerError.invalidHooksJSON
        }

        guard let rootObject = object as? [String: Any] else {
            throw AntigravityHookInstallerError.invalidHooksJSON
        }

        return rootObject
    }

    private static func serialize(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    private static func shellQuote(_ string: String) -> String {
        guard !string.isEmpty else { return "''" }
        return "'\(string.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
