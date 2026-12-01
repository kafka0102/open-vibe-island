import Foundation
import Testing
@testable import OpenIslandCore

@Suite("Antigravity Hook Installer")
struct AntigravityHookInstallerTests {
    private let openIslandCommand = "'/usr/local/bin/OpenIslandHooks' --source antigravity"

    // MARK: - AC-6: hooks.json Non-Destructive Install & Schema

    @Test("Installer constants and hookCommand shell-quoting")
    func constantsAndHookCommand() {
        #expect(AntigravityHookInstaller.managedHookName == "open-island")
        #expect(AntigravityHookInstaller.managedTimeout == 45)
        #expect(
            AntigravityHookInstaller.hookCommand(for: "/usr/local/bin/OpenIslandHooks")
                == "'/usr/local/bin/OpenIslandHooks' --source antigravity"
        )
        #expect(
            AntigravityHookInstaller.hookCommand(for: "/Users/o'neil/Application Support/OpenIslandHooks")
                == "'/Users/o'\\''neil/Application Support/OpenIslandHooks' --source antigravity"
        )
        #expect(AntigravityHookInstaller.hookCommand(for: "") == "'' --source antigravity")
        #expect(
            Set(AntigravityHookInstaller.requiredEventNames)
                == Set(["SessionStart", "PreInvocation", "PostInvocation", "PostToolUse", "Stop"])
        )
        #expect(!AntigravityHookInstaller.requiredEventNames.contains("PreToolUse"))
    }

    @Test("installHooksJSON writes open-island with 4 flat events, grouped PostToolUse, and no PreToolUse")
    func installHooksJSONWritesExactFiveEventsSchema() throws {
        let mutation = try AntigravityHookInstaller.installHooksJSON(
            existingData: nil,
            hookCommand: openIslandCommand
        )

        #expect(mutation.changed)
        #expect(mutation.managedHooksPresent)

        let data = try #require(mutation.contents)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(root.keys) == ["open-island"])

        let entry = try #require(root["open-island"] as? [String: Any])
        #expect(
            Set(entry.keys) == Set(["SessionStart", "PreInvocation", "PostInvocation", "PostToolUse", "Stop"])
        )
        #expect(entry["PreToolUse"] == nil)
        #expect(entry["enabled"] == nil)

        for flatEvent in ["SessionStart", "PreInvocation", "PostInvocation", "Stop"] {
            let handlers = try #require(entry[flatEvent] as? [[String: Any]])
            #expect(handlers.count == 1, "Expected 1 handler for \(flatEvent)")
            #expect(handlers[0]["type"] as? String == "command")
            #expect(handlers[0]["command"] as? String == openIslandCommand)
            #expect(handlers[0]["timeout"] as? Int == 45)
            #expect(handlers[0]["hooks"] == nil)
        }

        let postToolGroups = try #require(entry["PostToolUse"] as? [[String: Any]])
        #expect(postToolGroups.count == 1)
        #expect(postToolGroups[0]["matcher"] as? String == "*")
        let postToolHandlers = try #require(postToolGroups[0]["hooks"] as? [[String: Any]])
        #expect(postToolHandlers.count == 1)
        #expect(postToolHandlers[0]["type"] as? String == "command")
        #expect(postToolHandlers[0]["command"] as? String == openIslandCommand)
        #expect(postToolHandlers[0]["timeout"] as? Int == 45)
    }

    @Test("installHooksJSON preserves sibling top-level hooks like orca-status")
    func installHooksJSONPreservesSiblingKeys() throws {
        let existingJSON = Data("""
        {
          "orca-status": {
            "Stop": [
              {
                "type": "command",
                "command": "/usr/local/bin/orca-status --done",
                "timeout": 10
              }
            ],
            "PostToolUse": [
              {
                "matcher": "run_command",
                "hooks": [
                  {
                    "type": "command",
                    "command": "/usr/local/bin/orca-status --tool"
                  }
                ]
              }
            ]
          }
        }
        """.utf8)

        let mutation = try AntigravityHookInstaller.installHooksJSON(
            existingData: existingJSON,
            hookCommand: openIslandCommand
        )

        #expect(mutation.changed)
        let data = try #require(mutation.contents)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(root.keys) == Set(["open-island", "orca-status"]))

        let originalRoot = try #require(try JSONSerialization.jsonObject(with: existingJSON) as? [String: Any])
        let originalOrca = try #require(originalRoot["orca-status"] as? [String: Any])
        let preservedOrca = try #require(root["orca-status"] as? [String: Any])
        #expect(NSDictionary(dictionary: preservedOrca).isEqual(to: originalOrca))
    }

    @Test("installHooksJSON is idempotent when re-installing identical command")
    func installHooksJSONIsIdempotent() throws {
        let first = try AntigravityHookInstaller.installHooksJSON(
            existingData: nil,
            hookCommand: openIslandCommand
        )
        let firstData = try #require(first.contents)
        #expect(first.changed)

        let second = try AntigravityHookInstaller.installHooksJSON(
            existingData: firstData,
            hookCommand: openIslandCommand
        )
        #expect(second.changed == false)
        #expect(second.managedHooksPresent)
        #expect(second.contents == firstData)
    }

    @Test("installHooksJSON removes enabled: false and marks changed")
    func installHooksJSONClearsDisabledFlag() throws {
        let first = try AntigravityHookInstaller.installHooksJSON(
            existingData: nil,
            hookCommand: openIslandCommand
        )
        let firstData = try #require(first.contents)
        var root = try #require(try JSONSerialization.jsonObject(with: firstData) as? [String: Any])
        var entry = try #require(root["open-island"] as? [String: Any])
        entry["enabled"] = false
        root["open-island"] = entry
        let disabledData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])

        let repaired = try AntigravityHookInstaller.installHooksJSON(
            existingData: disabledData,
            hookCommand: openIslandCommand
        )
        #expect(repaired.changed)
        #expect(repaired.managedHooksPresent)
        let repairedData = try #require(repaired.contents)
        let repairedRoot = try #require(try JSONSerialization.jsonObject(with: repairedData) as? [String: Any])
        let repairedEntry = try #require(repairedRoot["open-island"] as? [String: Any])
        #expect(repairedEntry["enabled"] == nil)
    }

    @Test("installHooksJSON throws invalidHooksJSON on malformed or non-object JSON")
    func installHooksJSONRejectsMalformedJSON() {
        for invalid in [Data("{broken".utf8), Data("[]".utf8), Data("\"string\"".utf8), Data()] {
            #expect(throws: AntigravityHookInstallerError.invalidHooksJSON) {
                try AntigravityHookInstaller.installHooksJSON(
                    existingData: invalid,
                    hookCommand: openIslandCommand
                )
            }
        }
    }

    // MARK: - AC-7: managedHooksPresent & uninstallHooksJSON

    @Test("managedHooksPresent accepts complete open-island entry with OpenIslandHooks or open-island-bridge")
    func managedHooksPresentAcceptsCompleteOpenIslandCommands() throws {
        let openIslandData = try #require(
            try AntigravityHookInstaller.installHooksJSON(hookCommand: openIslandCommand).contents
        )
        #expect(AntigravityHookInstaller.managedHooksPresent(in: openIslandData, managedCommand: openIslandCommand))
        #expect(AntigravityHookInstaller.managedHooksPresent(in: openIslandData, managedCommand: nil))

        let bridgeCommand = "'/usr/local/bin/open-island-bridge' --source antigravity"
        let bridgeData = try #require(
            try AntigravityHookInstaller.installHooksJSON(hookCommand: bridgeCommand).contents
        )
        #expect(AntigravityHookInstaller.managedHooksPresent(in: bridgeData, managedCommand: nil))
    }

    @Test("managedHooksPresent returns false when enabled is false")
    func managedHooksPresentRejectsDisabledEntry() throws {
        let baseData = try #require(
            try AntigravityHookInstaller.installHooksJSON(hookCommand: openIslandCommand).contents
        )
        var root = try #require(try JSONSerialization.jsonObject(with: baseData) as? [String: Any])
        var entry = try #require(root["open-island"] as? [String: Any])
        entry["enabled"] = false
        root["open-island"] = entry
        let disabledData = try JSONSerialization.data(withJSONObject: root)

        #expect(AntigravityHookInstaller.managedHooksPresent(in: disabledData, managedCommand: openIslandCommand) == false)
    }

    @Test("managedHooksPresent returns false when any single required event is missing")
    func managedHooksPresentRejectsMissingAnySingleEvent() throws {
        let baseData = try #require(
            try AntigravityHookInstaller.installHooksJSON(hookCommand: openIslandCommand).contents
        )
        let baseRoot = try #require(try JSONSerialization.jsonObject(with: baseData) as? [String: Any])
        let baseEntry = try #require(baseRoot["open-island"] as? [String: Any])

        for eventName in AntigravityHookInstaller.requiredEventNames {
            var partialEntry = baseEntry
            partialEntry.removeValue(forKey: eventName)
            let data = try JSONSerialization.data(withJSONObject: ["open-island": partialEntry])
            #expect(
                AntigravityHookInstaller.managedHooksPresent(in: data, managedCommand: openIslandCommand) == false,
                "Expected false when \(eventName) is missing"
            )
        }
    }

    @Test("managedHooksPresent returns false when PostToolUse is flat (missing grouped hooks array)")
    func managedHooksPresentRejectsFlatPostToolUse() throws {
        let baseData = try #require(
            try AntigravityHookInstaller.installHooksJSON(hookCommand: openIslandCommand).contents
        )
        var root = try #require(try JSONSerialization.jsonObject(with: baseData) as? [String: Any])
        var entry = try #require(root["open-island"] as? [String: Any])
        entry["PostToolUse"] = [
            [
                "type": "command",
                "command": openIslandCommand,
                "timeout": 45,
            ],
        ]
        root["open-island"] = entry
        let flatPostToolData = try JSONSerialization.data(withJSONObject: root)

        #expect(
            AntigravityHookInstaller.managedHooksPresent(in: flatPostToolData, managedCommand: openIslandCommand) == false
        )
    }

    @Test("managedHooksPresent returns false for Vibe Island, wrong --source, or unrelated commands")
    func managedHooksPresentRejectsVibeIslandAndUnrelatedCommands() throws {
        let nonOpenIslandCommands = [
            "'/Users/me/.vibe-island/bin/vibe-island-bridge' --source antigravity",
            "'/Users/me/Library/Application Support/VibeIsland/bin/VibeIslandHooks' --source antigravity",
            "'/usr/local/bin/OpenIslandHooks' --source grok",
            "echo unrelated",
        ]

        for command in nonOpenIslandCommands {
            let data = try #require(
                try AntigravityHookInstaller.installHooksJSON(hookCommand: command).contents
            )
            #expect(
                AntigravityHookInstaller.managedHooksPresent(in: data, managedCommand: openIslandCommand) == false,
                "Expected false for command: \(command)"
            )
            #expect(
                AntigravityHookInstaller.managedHooksPresent(in: data, managedCommand: nil) == false,
                "Expected false with nil managedCommand for: \(command)"
            )
        }

        #expect(AntigravityHookInstaller.managedHooksPresent(in: nil, managedCommand: openIslandCommand) == false)
        #expect(AntigravityHookInstaller.managedHooksPresent(in: Data("{bad".utf8), managedCommand: openIslandCommand) == false)
    }

    @Test("uninstallHooksJSON removes only open-island and preserves sibling keys")
    func uninstallHooksJSONPreservesSiblingKeys() throws {
        let existingJSON = Data("""
        {
          "orca-status": {
            "Stop": [
              {
                "type": "command",
                "command": "/usr/local/bin/orca-status --done",
                "timeout": 10
              }
            ]
          }
        }
        """.utf8)
        let installed = try AntigravityHookInstaller.installHooksJSON(
            existingData: existingJSON,
            hookCommand: openIslandCommand
        )
        let uninstalled = try AntigravityHookInstaller.uninstallHooksJSON(
            existingData: installed.contents,
            managedCommand: openIslandCommand
        )

        #expect(uninstalled.changed)
        #expect(uninstalled.managedHooksPresent == false)
        let remainingData = try #require(uninstalled.contents)
        let remainingRoot = try #require(try JSONSerialization.jsonObject(with: remainingData) as? [String: Any])
        #expect(Set(remainingRoot.keys) == ["orca-status"])
        #expect(remainingRoot["open-island"] == nil)
    }

    @Test("uninstallHooksJSON returns contents nil when open-island was the sole key")
    func uninstallHooksJSONReturnsNilContentsWhenSoleKey() throws {
        let installed = try AntigravityHookInstaller.installHooksJSON(
            existingData: nil,
            hookCommand: openIslandCommand
        )
        let uninstalled = try AntigravityHookInstaller.uninstallHooksJSON(
            existingData: installed.contents,
            managedCommand: openIslandCommand
        )

        #expect(uninstalled.changed)
        #expect(uninstalled.contents == nil)
        #expect(uninstalled.managedHooksPresent == false)
    }

    @Test("uninstallHooksJSON is a no-op when file or open-island key is absent")
    func uninstallHooksJSONNoOpWhenAbsent() throws {
        let nilResult = try AntigravityHookInstaller.uninstallHooksJSON(
            existingData: nil,
            managedCommand: openIslandCommand
        )
        #expect(nilResult.changed == false)
        #expect(nilResult.contents == nil)

        let siblingOnly = Data("{\"orca-status\":{\"Stop\":[]}}".utf8)
        let siblingResult = try AntigravityHookInstaller.uninstallHooksJSON(
            existingData: siblingOnly,
            managedCommand: openIslandCommand
        )
        #expect(siblingResult.changed == false)
        #expect(siblingResult.contents == siblingOnly)
    }

    @Test("uninstallHooksJSON throws managedEntryNotOwnedByOpenIsland for user-authored or Vibe Island open-island entry")
    func uninstallHooksJSONRefusesForeignOpenIslandEntry() throws {
        let foreignEntries: [Data] = [
            Data("""
            {
              "open-island": {
                "Stop": [
                  {
                    "type": "command",
                    "command": "echo my custom hook"
                  }
                ]
              }
            }
            """.utf8),
            Data("""
            {
              "open-island": {
                "Stop": [
                  {
                    "type": "command",
                    "command": "'/Users/me/.vibe-island/bin/vibe-island-bridge' --source antigravity"
                  }
                ]
              }
            }
            """.utf8),
            Data("{\"open-island\": {}}".utf8),
        ]

        for data in foreignEntries {
            #expect(throws: AntigravityHookInstallerError.managedEntryNotOwnedByOpenIsland) {
                try AntigravityHookInstaller.uninstallHooksJSON(
                    existingData: data,
                    managedCommand: openIslandCommand
                )
            }
        }

        #expect(throws: AntigravityHookInstallerError.invalidHooksJSON) {
            try AntigravityHookInstaller.uninstallHooksJSON(
                existingData: Data("{broken".utf8),
                managedCommand: openIslandCommand
            )
        }
    }

    // MARK: - AC-7: AntigravityHookInstallationManager (Filesystem Seam)

    @Test("AntigravityHookInstallationManager default paths match ~/.gemini/config contract")
    func managerDefaultPaths() {
        let manager = AntigravityHookInstallationManager()
        let expectedDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)

        #expect(manager.antigravityDirectory.standardizedFileURL.path == expectedDir.standardizedFileURL.path)
        #expect(manager.hooksURL.standardizedFileURL.path == expectedDir.appendingPathComponent("hooks.json").standardizedFileURL.path)
        #expect(
            manager.manifestURL.standardizedFileURL.path
                == expectedDir.appendingPathComponent("open-island-antigravity-hooks-install.json").standardizedFileURL.path
        )
    }

    @Test("Manager install, backup, sibling preservation, sole-key delete with backup, and foreign entry protection")
    func managerLifecycleBackupsAndForeignProtection() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-island-agy-manager-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let binDir = tmp.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)

        let sourceBinary = binDir.appendingPathComponent("OpenIslandHooks")
        try Data("#!/bin/sh\n".utf8).write(to: sourceBinary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sourceBinary.path)

        let managedBinary = binDir.appendingPathComponent("managed-OpenIslandHooks")
        let configDir = tmp.appendingPathComponent("config", isDirectory: true)
        let manager = AntigravityHookInstallationManager(
            antigravityDirectory: configDir,
            managedHooksBinaryURL: managedBinary
        )

        // 1. Seed existing hooks.json with sibling "orca-status"
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let siblingSeed = Data("""
        {
          "orca-status": {
            "Stop": [
              {
                "type": "command",
                "command": "/usr/local/bin/orca-status"
              }
            ]
          }
        }
        """.utf8)
        try siblingSeed.write(to: manager.hooksURL)

        // Install should create backup before modifying hooks.json
        let installed = try manager.install(hooksBinaryURL: sourceBinary)
        #expect(installed.managedHooksPresent)
        #expect(!installed.managedCommandIsStale)
        #expect(installed.manifest?.hookCommand == AntigravityHookInstaller.hookCommand(for: managedBinary.path))
        #expect(FileManager.default.isExecutableFile(atPath: managedBinary.path))

        let backupsAfterInstall = try FileManager.default.contentsOfDirectory(atPath: configDir.path)
            .filter { $0.hasPrefix("hooks.json.backup.") }
        #expect(backupsAfterInstall.count == 1)

        // Uninstall with sibling key preserves hooks.json with orca-status only
        let uninstalledWithSibling = try manager.uninstall()
        #expect(!uninstalledWithSibling.managedHooksPresent)
        #expect(!uninstalledWithSibling.managedCommandIsStale)
        #expect(FileManager.default.fileExists(atPath: manager.hooksURL.path))
        #expect(!FileManager.default.fileExists(atPath: manager.manifestURL.path))
        let remainingRoot = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: manager.hooksURL)) as? [String: Any]
        )
        #expect(Set(remainingRoot.keys) == ["orca-status"])

        // 2. Sole-key install + uninstall backs up and deletes hooks.json
        try FileManager.default.removeItem(at: manager.hooksURL)
        for backup in try FileManager.default.contentsOfDirectory(atPath: configDir.path)
            where backup.hasPrefix("hooks.json.backup.") {
            try FileManager.default.removeItem(at: configDir.appendingPathComponent(backup))
        }

        let soleInstall = try manager.install(hooksBinaryURL: sourceBinary)
        #expect(soleInstall.managedHooksPresent)
        let backupsBeforeSoleUninstall = try FileManager.default.contentsOfDirectory(atPath: configDir.path)
            .filter { $0.hasPrefix("hooks.json.backup.") }
        #expect(backupsBeforeSoleUninstall.isEmpty)

        let soleUninstall = try manager.uninstall()
        #expect(!soleUninstall.managedHooksPresent)
        #expect(!FileManager.default.fileExists(atPath: manager.hooksURL.path))
        let backupsAfterSoleUninstall = try FileManager.default.contentsOfDirectory(atPath: configDir.path)
            .filter { $0.hasPrefix("hooks.json.backup.") }
        #expect(backupsAfterSoleUninstall.count == 1)

        // 3. Foreign user-authored "open-island" entry must throw and remain untouched
        let foreignContent = Data("""
        {
          "open-island": {
            "Stop": [
              {
                "type": "command",
                "command": "echo user-owned"
              }
            ]
          }
        }
        """.utf8)
        try foreignContent.write(to: manager.hooksURL)
        #expect(throws: AntigravityHookInstallerError.managedEntryNotOwnedByOpenIsland) {
            try manager.uninstall()
        }
        #expect(try Data(contentsOf: manager.hooksURL) == foreignContent)

        // 4. Malformed hooks.json must throw on install and remain untouched
        let malformedContent = Data("{not-valid-json".utf8)
        try malformedContent.write(to: manager.hooksURL)
        #expect(throws: AntigravityHookInstallerError.invalidHooksJSON) {
            try manager.install(hooksBinaryURL: sourceBinary)
        }
        #expect(try Data(contentsOf: manager.hooksURL) == malformedContent)
    }

    @Test("Manager detects stale legacy command and refreshes it via install")
    func managerDetectsStaleLegacyCommandAndRefreshes() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-island-agy-stale-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let configDir = tmp.appendingPathComponent("config", isDirectory: true)
        let currentBinaryURL = tmp
            .appendingPathComponent("OpenIsland2", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("OpenIslandHooks")
        let legacyBinaryURL = tmp
            .appendingPathComponent("OpenIsland", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("OpenIslandHooks")
        let sourceBinaryURL = tmp
            .appendingPathComponent("build", isDirectory: true)
            .appendingPathComponent("OpenIslandHooks")

        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyBinaryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sourceBinaryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("legacy-hooks".utf8).write(to: legacyBinaryURL)
        try Data("current-hooks".utf8).write(to: sourceBinaryURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sourceBinaryURL.path)

        let legacyCommand = AntigravityHookInstaller.hookCommand(for: legacyBinaryURL.path)
        let seeded = try AntigravityHookInstaller.installHooksJSON(existingData: nil, hookCommand: legacyCommand)
        let hooksURL = configDir.appendingPathComponent("hooks.json")
        try #require(seeded.contents).write(to: hooksURL)

        let manifestJSON = """
        {"hookCommand":\(String(data: try JSONEncoder().encode(legacyCommand), encoding: .utf8)!),"installedAt":"2026-07-08T00:00:00Z"}
        """
        let manifestURL = configDir.appendingPathComponent(AntigravityHookInstallerManifest.fileName)
        try manifestJSON.write(to: manifestURL, atomically: true, encoding: .utf8)

        let manager = AntigravityHookInstallationManager(
            antigravityDirectory: configDir,
            managedHooksBinaryURL: currentBinaryURL
        )

        let stale = try manager.status()
        #expect(stale.managedHooksPresent)
        #expect(stale.managedCommandIsStale)

        // Even with a missing manifest, stale hooks.json command is still detected
        try FileManager.default.removeItem(at: manifestURL)
        let staleWithoutManifest = try manager.status()
        #expect(staleWithoutManifest.managedHooksPresent)
        #expect(staleWithoutManifest.managedCommandIsStale)

        // Reinstall refreshes binary, hooks.json, and manifest
        let refreshed = try manager.install(hooksBinaryURL: sourceBinaryURL)
        #expect(refreshed.managedHooksPresent)
        #expect(!refreshed.managedCommandIsStale)
        #expect(refreshed.manifest?.hookCommand == AntigravityHookInstaller.hookCommand(for: currentBinaryURL.path))
        #expect(try Data(contentsOf: currentBinaryURL) == Data("current-hooks".utf8))
    }

    @Test("Manager recovers cleanly from corrupt manifest on status, reinstall, and uninstall")
    func managerToleratesCorruptManifest() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-island-agy-corrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let binDir = tmp.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let sourceBinary = binDir.appendingPathComponent("OpenIslandHooks")
        try Data("#!/bin/sh\n".utf8).write(to: sourceBinary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sourceBinary.path)

        let managedBinary = binDir.appendingPathComponent("managed-OpenIslandHooks")
        let configDir = tmp.appendingPathComponent("config", isDirectory: true)
        let manager = AntigravityHookInstallationManager(
            antigravityDirectory: configDir,
            managedHooksBinaryURL: managedBinary
        )

        try manager.install(hooksBinaryURL: sourceBinary)
        try Data("{corrupt-manifest".utf8).write(to: manager.manifestURL)

        let statusWithCorruptManifest = try manager.status(hooksBinaryURL: sourceBinary)
        #expect(statusWithCorruptManifest.managedHooksPresent)
        #expect(!statusWithCorruptManifest.managedCommandIsStale)
        #expect(statusWithCorruptManifest.manifest == nil)

        let repaired = try manager.install(hooksBinaryURL: sourceBinary)
        #expect(repaired.managedHooksPresent)
        #expect(repaired.manifest?.hookCommand == AntigravityHookInstaller.hookCommand(for: managedBinary.path))

        try Data("{corrupt-again".utf8).write(to: manager.manifestURL)
        let uninstalled = try manager.uninstall()
        #expect(!uninstalled.managedHooksPresent)
        #expect(!FileManager.default.fileExists(atPath: manager.manifestURL.path))
    }

    // MARK: - AC-8: OpenIslandSetup CLI Support

    @Test("OpenIslandSetupCommand usage lists all three Antigravity commands and --antigravity-dir")
    func setupCommandUsageListsAntigravityCommands() {
        #expect(throws: OpenIslandSetupError.usage) {
            _ = try OpenIslandSetupCommand(arguments: [])
        }
        #expect(throws: OpenIslandSetupError.usage) {
            _ = try OpenIslandSetupCommand(arguments: ["unknownAction"])
        }
        #expect(throws: OpenIslandSetupError.missingValue("--antigravity-dir")) {
            _ = try OpenIslandSetupCommand(arguments: ["statusAntigravity", "--antigravity-dir"])
        }

        let usage = OpenIslandSetupError.usage.errorDescription ?? ""
        #expect(usage.contains("installAntigravity"))
        #expect(usage.contains("uninstallAntigravity"))
        #expect(usage.contains("statusAntigravity"))
        #expect(usage.contains("--antigravity-dir"))
    }

    @Test("OpenIslandSetupCommand runs installAntigravity, statusAntigravity (fresh & stale), and uninstallAntigravity")
    func setupCommandRunsAntigravityLifecycle() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-island-agy-setup-cli-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let binDir = tmp.appendingPathComponent("bin", isDirectory: true)
        let configDir = tmp.appendingPathComponent("gemini-config", isDirectory: true)
        let managedBinary = tmp.appendingPathComponent("OpenIsland2/bin/OpenIslandHooks")
        let legacyBinary = tmp.appendingPathComponent("OpenIsland/bin/OpenIslandHooks")
        let sourceBinary = binDir.appendingPathComponent("OpenIslandHooks")

        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyBinary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: sourceBinary)
        try Data("#!/bin/sh\n".utf8).write(to: legacyBinary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sourceBinary.path)

        // Missing binary locator on installAntigravity fails with usage
        let missingBinaryCommand = try OpenIslandSetupCommand(
            arguments: ["installAntigravity", "--antigravity-dir", configDir.path],
            managedHooksBinaryURL: managedBinary,
            hooksBinaryLocator: { nil }
        )
        #expect(throws: OpenIslandSetupError.usage) {
            _ = try missingBinaryCommand.run()
        }

        // 1. statusAntigravity before install
        let initialStatus = try OpenIslandSetupCommand(
            arguments: ["statusAntigravity", "--antigravity-dir", configDir.path],
            managedHooksBinaryURL: managedBinary
        ).run()
        #expect(initialStatus.contains("Managed hooks present: no"))
        #expect(initialStatus.contains("Managed command stale: no"))
        #expect(initialStatus.contains("Manifest: missing"))

        // 2. Seed sibling orca-status, then installAntigravity
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        try Data("{\"orca-status\":{\"Stop\":[]}}".utf8)
            .write(to: configDir.appendingPathComponent("hooks.json"))

        let installOutput = try OpenIslandSetupCommand(
            arguments: [
                "installAntigravity",
                "--hooks-binary", sourceBinary.path,
                "--antigravity-dir", configDir.path,
            ],
            managedHooksBinaryURL: managedBinary
        ).run()
        #expect(installOutput.contains("Installed Open Island 2 Antigravity hooks."))
        #expect(installOutput.contains("Antigravity dir: \(configDir.standardizedFileURL.path)"))
        #expect(installOutput.contains("Hooks binary: \(sourceBinary.standardizedFileURL.path)"))

        // 3. statusAntigravity after install -> present: yes, stale: no
        let installedStatus = try OpenIslandSetupCommand(
            arguments: [
                "statusAntigravity",
                "--hooks-binary", sourceBinary.path,
                "--antigravity-dir", configDir.path,
            ],
            managedHooksBinaryURL: managedBinary
        ).run()
        #expect(installedStatus.contains("Managed hooks present: yes"))
        #expect(installedStatus.contains("Managed command stale: no"))
        #expect(installedStatus.contains("Manifest: present"))

        // 4. statusAntigravity with stale legacy binary -> present: yes, stale: yes
        let legacyCommand = AntigravityHookInstaller.hookCommand(for: legacyBinary.path)
        let staleHooks = try AntigravityHookInstaller.installHooksJSON(
            existingData: Data(contentsOf: configDir.appendingPathComponent("hooks.json")),
            hookCommand: legacyCommand
        )
        try #require(staleHooks.contents).write(to: configDir.appendingPathComponent("hooks.json"))
        let staleStatus = try OpenIslandSetupCommand(
            arguments: ["statusAntigravity", "--antigravity-dir", configDir.path],
            managedHooksBinaryURL: managedBinary
        ).run()
        #expect(staleStatus.contains("Managed hooks present: yes"))
        #expect(staleStatus.contains("Managed command stale: yes"))

        // 5. uninstallAntigravity preserves sibling hooks.json entry
        let uninstallOutput = try OpenIslandSetupCommand(
            arguments: ["uninstallAntigravity", "--antigravity-dir", configDir.path],
            managedHooksBinaryURL: managedBinary
        ).run()
        #expect(uninstallOutput.contains("Removed Open Island 2 Antigravity hooks."))
        #expect(uninstallOutput.contains("Preserved unrelated hooks.json entries."))

        let afterUninstallStatus = try OpenIslandSetupCommand(
            arguments: ["statusAntigravity", "--antigravity-dir", configDir.path],
            managedHooksBinaryURL: managedBinary
        ).run()
        #expect(afterUninstallStatus.contains("Managed hooks present: no"))
        #expect(afterUninstallStatus.contains("Managed command stale: no"))
    }
}
