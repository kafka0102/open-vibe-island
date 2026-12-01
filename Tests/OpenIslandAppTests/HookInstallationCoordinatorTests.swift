import Foundation
import Testing
@testable import OpenIslandApp
@testable import OpenIslandCore

@MainActor
struct HookInstallationCoordinatorTests {
    @Test
    func loadPiExtensionStatusesIsolatesCorruptedPiManifest() throws {
        let roots = try makeIsolatedRoots()
        defer { roots.cleanup() }

        let piManager = PiExtensionInstallationManager(agent: .pi, agentDirectory: roots.pi)
        let ompManager = PiExtensionInstallationManager(agent: .ohMyPi, agentDirectory: roots.omp)
        try installValidExtension(on: ompManager)
        try writeCorruptedManifest(at: piManager.manifestURL)

        let messages = StatusMessageBox()
        let coordinator = HookInstallationCoordinator(
            piExtensionInstallationManager: piManager,
            ohMyPiExtensionInstallationManager: ompManager
        )
        coordinator.onStatusMessage = { messages.append($0) }

        coordinator.loadPiExtensionStatuses()

        #expect(coordinator.piExtensionStatus == nil)
        #expect(coordinator.ohMyPiExtensionStatus?.isInstalled == true)
        #expect(messages.values.count == 1)
        #expect(messages.values[0].contains("Failed to read Pi extension status:"))
        #expect(!messages.values[0].contains("Oh My Pi"))
    }

    @Test
    func loadPiExtensionStatusesIsolatesCorruptedOhMyPiManifest() throws {
        let roots = try makeIsolatedRoots()
        defer { roots.cleanup() }

        let piManager = PiExtensionInstallationManager(agent: .pi, agentDirectory: roots.pi)
        let ompManager = PiExtensionInstallationManager(agent: .ohMyPi, agentDirectory: roots.omp)
        try installValidExtension(on: piManager)
        try writeCorruptedManifest(at: ompManager.manifestURL)

        let messages = StatusMessageBox()
        let coordinator = HookInstallationCoordinator(
            piExtensionInstallationManager: piManager,
            ohMyPiExtensionInstallationManager: ompManager
        )
        coordinator.onStatusMessage = { messages.append($0) }

        coordinator.loadPiExtensionStatuses()

        #expect(coordinator.piExtensionStatus?.isInstalled == true)
        #expect(coordinator.ohMyPiExtensionStatus == nil)
        #expect(messages.values.count == 1)
        #expect(messages.values[0].contains("Failed to read Oh My Pi extension status:"))
        #expect(!messages.values[0].hasPrefix("Failed to read Pi extension status:"))
    }

    @Test
    func loadPiExtensionStatusesUpdatesBothWhenHealthy() throws {
        let roots = try makeIsolatedRoots()
        defer { roots.cleanup() }

        let piManager = PiExtensionInstallationManager(agent: .pi, agentDirectory: roots.pi)
        let ompManager = PiExtensionInstallationManager(agent: .ohMyPi, agentDirectory: roots.omp)
        try installValidExtension(on: piManager)
        try installValidExtension(on: ompManager)

        let messages = StatusMessageBox()
        let coordinator = HookInstallationCoordinator(
            piExtensionInstallationManager: piManager,
            ohMyPiExtensionInstallationManager: ompManager
        )
        coordinator.onStatusMessage = { messages.append($0) }

        coordinator.loadPiExtensionStatuses()

        #expect(coordinator.piExtensionStatus?.isInstalled == true)
        #expect(coordinator.ohMyPiExtensionStatus?.isInstalled == true)
        #expect(messages.values.isEmpty)
    }

    @Test
    func loadPiExtensionStatusesReportsBothFailuresIndependently() throws {
        let roots = try makeIsolatedRoots()
        defer { roots.cleanup() }

        let piManager = PiExtensionInstallationManager(agent: .pi, agentDirectory: roots.pi)
        let ompManager = PiExtensionInstallationManager(agent: .ohMyPi, agentDirectory: roots.omp)
        try writeCorruptedManifest(at: piManager.manifestURL)
        try writeCorruptedManifest(at: ompManager.manifestURL)

        let messages = StatusMessageBox()
        let coordinator = HookInstallationCoordinator(
            piExtensionInstallationManager: piManager,
            ohMyPiExtensionInstallationManager: ompManager
        )
        coordinator.onStatusMessage = { messages.append($0) }

        coordinator.loadPiExtensionStatuses()

        #expect(coordinator.piExtensionStatus == nil)
        #expect(coordinator.ohMyPiExtensionStatus == nil)
        #expect(messages.values.count == 2)
        #expect(messages.values.contains(where: { $0.contains("Failed to read Pi extension status:") }))
        #expect(messages.values.contains(where: { $0.contains("Failed to read Oh My Pi extension status:") }))
    }

    @Test
    func antigravityHooksInstalledReturnsFalseWhenManagedCommandIsStale() {
        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }

        let coordinator = HookInstallationCoordinator(intentStore: store)
        let dir = URL(fileURLWithPath: "/tmp/antigravity-config", isDirectory: true)

        coordinator.antigravityHookStatus = AntigravityHookInstallationStatus(
            antigravityDirectory: dir,
            hooksURL: dir.appendingPathComponent("hooks.json"),
            manifestURL: dir.appendingPathComponent(AntigravityHookInstallerManifest.fileName),
            hooksBinaryURL: URL(fileURLWithPath: "/tmp/OpenIslandHooks"),
            managedHooksPresent: true,
            managedCommandIsStale: false,
            manifest: nil
        )
        #expect(coordinator.antigravityHooksInstalled == true)

        coordinator.antigravityHookStatus = AntigravityHookInstallationStatus(
            antigravityDirectory: dir,
            hooksURL: dir.appendingPathComponent("hooks.json"),
            manifestURL: dir.appendingPathComponent(AntigravityHookInstallerManifest.fileName),
            hooksBinaryURL: URL(fileURLWithPath: "/tmp/OpenIslandHooks"),
            managedHooksPresent: true,
            managedCommandIsStale: true,
            manifest: nil
        )
        #expect(coordinator.antigravityHooksInstalled == false)

        coordinator.antigravityHookStatus = AntigravityHookInstallationStatus(
            antigravityDirectory: dir,
            hooksURL: dir.appendingPathComponent("hooks.json"),
            manifestURL: dir.appendingPathComponent(AntigravityHookInstallerManifest.fileName),
            hooksBinaryURL: URL(fileURLWithPath: "/tmp/OpenIslandHooks"),
            managedHooksPresent: false,
            managedCommandIsStale: false,
            manifest: nil
        )
        #expect(coordinator.antigravityHooksInstalled == false)
    }

    @Test
    func shouldAutoInstallAntigravityHonorsIntentAndInstalledState() {
        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }

        let coordinator = HookInstallationCoordinator(intentStore: store)
        let dir = URL(fileURLWithPath: "/tmp/antigravity-config", isDirectory: true)

        // Default `.untouched` never auto-installs even when absent.
        #expect(coordinator.shouldAutoInstall(.antigravity) == false)

        // `.uninstalled` never auto-installs even when absent.
        store.setIntent(.uninstalled, for: .antigravity)
        #expect(coordinator.shouldAutoInstall(.antigravity) == false)

        // `.installed` + absent -> auto-installs (repair).
        store.setIntent(.installed, for: .antigravity)
        #expect(coordinator.shouldAutoInstall(.antigravity) == true)

        // `.installed` + stale command -> auto-installs (refresh).
        coordinator.antigravityHookStatus = AntigravityHookInstallationStatus(
            antigravityDirectory: dir,
            hooksURL: dir.appendingPathComponent("hooks.json"),
            manifestURL: dir.appendingPathComponent(AntigravityHookInstallerManifest.fileName),
            hooksBinaryURL: URL(fileURLWithPath: "/tmp/OpenIslandHooks"),
            managedHooksPresent: true,
            managedCommandIsStale: true,
            manifest: nil
        )
        #expect(coordinator.shouldAutoInstall(.antigravity) == true)

        // `.installed` + current hooks present -> does not auto-install.
        coordinator.antigravityHookStatus = AntigravityHookInstallationStatus(
            antigravityDirectory: dir,
            hooksURL: dir.appendingPathComponent("hooks.json"),
            manifestURL: dir.appendingPathComponent(AntigravityHookInstallerManifest.fileName),
            hooksBinaryURL: URL(fileURLWithPath: "/tmp/OpenIslandHooks"),
            managedHooksPresent: true,
            managedCommandIsStale: false,
            manifest: nil
        )
        #expect(coordinator.shouldAutoInstall(.antigravity) == false)
    }

    @Test
    func migrateIntentStoreIfNeededRecordsAntigravityState() {
        let dir = URL(fileURLWithPath: "/tmp/antigravity-config", isDirectory: true)

        let (installedStore, cleanupInstalled) = makeIsolatedIntentStore()
        defer { cleanupInstalled() }
        let installedCoordinator = HookInstallationCoordinator(intentStore: installedStore)
        installedCoordinator.antigravityHookStatus = AntigravityHookInstallationStatus(
            antigravityDirectory: dir,
            hooksURL: dir.appendingPathComponent("hooks.json"),
            manifestURL: dir.appendingPathComponent(AntigravityHookInstallerManifest.fileName),
            hooksBinaryURL: URL(fileURLWithPath: "/tmp/OpenIslandHooks"),
            managedHooksPresent: true,
            managedCommandIsStale: false,
            manifest: nil
        )
        installedCoordinator.migrateIntentStoreIfNeeded()
        #expect(installedStore.intent(for: .antigravity) == .installed)
        #expect(installedStore.firstLaunchCompleted == true)

        let (staleStore, cleanupStale) = makeIsolatedIntentStore()
        defer { cleanupStale() }
        let staleCoordinator = HookInstallationCoordinator(intentStore: staleStore)
        staleCoordinator.antigravityHookStatus = AntigravityHookInstallationStatus(
            antigravityDirectory: dir,
            hooksURL: dir.appendingPathComponent("hooks.json"),
            manifestURL: dir.appendingPathComponent(AntigravityHookInstallerManifest.fileName),
            hooksBinaryURL: URL(fileURLWithPath: "/tmp/OpenIslandHooks"),
            managedHooksPresent: true,
            managedCommandIsStale: true,
            manifest: nil
        )
        staleCoordinator.migrateIntentStoreIfNeeded()
        #expect(staleStore.intent(for: .antigravity) == .untouched)
    }

    @Test
    func refreshAllHookStatusAndWaitPopulatesAntigravityStatusAndDisplayCopy() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-island-agy-coord-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let fakeBinary = root.appendingPathComponent("OpenIslandHooks")
        try Data("#!/bin/sh\necho '{}'\n".utf8).write(to: fakeBinary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBinary.path)

        let managedBinary = root.appendingPathComponent("managed/OpenIslandHooks")
        let manager = AntigravityHookInstallationManager(
            antigravityDirectory: root.appendingPathComponent("config", isDirectory: true),
            managedHooksBinaryURL: managedBinary
        )
        _ = try manager.install(hooksBinaryURL: fakeBinary)

        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }

        let coordinator = HookInstallationCoordinator(
            intentStore: store,
            antigravityHookInstallationManager: manager
        )
        coordinator.hooksBinaryURL = fakeBinary
        #expect(coordinator.antigravityHookStatusSummary == "Reading ~/.gemini/config/hooks.json.")

        await coordinator.refreshAllHookStatusAndWait()

        #expect(coordinator.antigravityHookStatus?.managedHooksPresent == true)
        #expect(coordinator.antigravityHookStatus?.managedCommandIsStale == false)
        #expect(coordinator.antigravityHooksInstalled == true)
        #expect(coordinator.antigravityHookStatusTitle == "Antigravity hooks installed")
        #expect(coordinator.antigravityHookStatusSummary == "managed hooks present")
    }

    @Test
    func antigravityHookStatusTitleAndSummaryCoverNotInstalledBranches() {
        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }

        let coordinator = HookInstallationCoordinator(intentStore: store)
        let dir = URL(fileURLWithPath: "/tmp/antigravity-config", isDirectory: true)
        coordinator.antigravityHookStatus = AntigravityHookInstallationStatus(
            antigravityDirectory: dir,
            hooksURL: dir.appendingPathComponent("hooks.json"),
            manifestURL: dir.appendingPathComponent(AntigravityHookInstallerManifest.fileName),
            hooksBinaryURL: nil,
            managedHooksPresent: false,
            managedCommandIsStale: false,
            manifest: nil
        )

        coordinator.hooksBinaryURL = nil
        #expect(coordinator.antigravityHookStatusTitle == "Hook binary not found")
        #expect(coordinator.antigravityHookStatusSummary == "Build OpenIslandHooks before installing.")

        coordinator.hooksBinaryURL = URL(fileURLWithPath: "/tmp/OpenIslandHooks")
        #expect(coordinator.antigravityHookStatusTitle == "Antigravity hooks not installed")
        #expect(coordinator.antigravityHookStatusSummary == "no managed Antigravity hooks")
    }

    @Test
    func refreshAntigravityHookStatusPopulatesStatusIndependently() async throws {
        let fixture = try makeAntigravityFixture()
        defer { fixture.cleanup() }
        _ = try fixture.manager.install(hooksBinaryURL: fixture.fakeBinary)

        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }

        let coordinator = HookInstallationCoordinator(
            intentStore: store,
            antigravityHookInstallationManager: fixture.manager
        )
        coordinator.hooksBinaryURL = fixture.fakeBinary
        #expect(coordinator.antigravityHookStatus == nil)

        coordinator.refreshAntigravityHookStatus()

        let loaded = await waitUntil { coordinator.antigravityHookStatus != nil }
        #expect(loaded)
        let status = try #require(coordinator.antigravityHookStatus)
        #expect(status.managedHooksPresent == true)
        #expect(status.managedCommandIsStale == false)
        #expect(status.antigravityDirectory == fixture.manager.antigravityDirectory)
        #expect(status.hooksURL == fixture.manager.hooksURL)
        #expect(status.manifestURL == fixture.manager.manifestURL)
    }

    @Test
    func installAntigravityHooksReportsMissingBinaryWhenHooksBinaryURLIsNil() throws {
        let fixture = try makeAntigravityFixture()
        defer { fixture.cleanup() }

        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }

        let messages = StatusMessageBox()
        let coordinator = HookInstallationCoordinator(
            intentStore: store,
            antigravityHookInstallationManager: fixture.manager
        )
        coordinator.hooksBinaryURL = nil
        coordinator.onStatusMessage = { messages.append($0) }

        coordinator.installAntigravityHooks()

        #expect(messages.values == ["Could not find a local OpenIslandHooks binary. Build the package first."])
        #expect(coordinator.isAntigravityHookSetupBusy == false)
        #expect(store.intent(for: .antigravity) != .installed)
        #expect(store.intent(for: .antigravity) == .untouched)
    }

    @Test
    func installAntigravityHooksInstallsManagedHooksAndUpdatesIntent() async throws {
        let fixture = try makeAntigravityFixture()
        defer { fixture.cleanup() }

        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }

        let messages = StatusMessageBox()
        let coordinator = HookInstallationCoordinator(
            intentStore: store,
            antigravityHookInstallationManager: fixture.manager
        )
        coordinator.hooksBinaryURL = fixture.fakeBinary
        coordinator.onStatusMessage = { messages.append($0) }

        coordinator.installAntigravityHooks()

        let finished = await waitUntil { !coordinator.isAntigravityHookSetupBusy }
        #expect(finished)
        #expect(coordinator.isAntigravityHookSetupBusy == false)

        let hooksData = try Data(contentsOf: fixture.manager.hooksURL)
        let root = try #require(try JSONSerialization.jsonObject(with: hooksData) as? [String: Any])
        #expect(root[AntigravityHookInstaller.managedHookName] != nil)
        #expect(coordinator.antigravityHookStatus?.managedHooksPresent == true)
        #expect(coordinator.antigravityHookStatus?.managedCommandIsStale == false)
        #expect(coordinator.antigravityHooksInstalled == true)
        #expect(store.intent(for: .antigravity) == .installed)
        #expect(messages.values.contains("Antigravity hooks are installed and ready."))
    }

    @Test
    func installAntigravityHooksReportsErrorWhenHooksJSONIsMalformed() async throws {
        let fixture = try makeAntigravityFixture()
        defer { fixture.cleanup() }

        try FileManager.default.createDirectory(
            at: fixture.manager.antigravityDirectory,
            withIntermediateDirectories: true
        )
        try Data("{ not-json".utf8).write(to: fixture.manager.hooksURL, options: .atomic)

        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }

        let messages = StatusMessageBox()
        let coordinator = HookInstallationCoordinator(
            intentStore: store,
            antigravityHookInstallationManager: fixture.manager
        )
        coordinator.hooksBinaryURL = fixture.fakeBinary
        coordinator.onStatusMessage = { messages.append($0) }

        coordinator.installAntigravityHooks()

        let finished = await waitUntil { !coordinator.isAntigravityHookSetupBusy }
        #expect(finished)
        #expect(coordinator.isAntigravityHookSetupBusy == false)
        #expect(messages.values.contains(where: { $0.contains("Antigravity hook update failed:") }))
        #expect(store.intent(for: .antigravity) != .installed)
        #expect(store.intent(for: .antigravity) == .untouched)
    }

    @Test
    func uninstallAntigravityHooksRemovesManagedHooksAndRecordsUninstalledIntent() async throws {
        let fixture = try makeAntigravityFixture()
        defer { fixture.cleanup() }

        try FileManager.default.createDirectory(
            at: fixture.manager.antigravityDirectory,
            withIntermediateDirectories: true
        )
        try Data(#"{"other-tool":{"Stop":[]}}"#.utf8).write(to: fixture.manager.hooksURL, options: .atomic)
        let installedStatus = try fixture.manager.install(hooksBinaryURL: fixture.fakeBinary)

        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }
        store.setIntent(.installed, for: .antigravity)

        let messages = StatusMessageBox()
        let coordinator = HookInstallationCoordinator(
            intentStore: store,
            antigravityHookInstallationManager: fixture.manager
        )
        coordinator.hooksBinaryURL = fixture.fakeBinary
        coordinator.antigravityHookStatus = installedStatus
        coordinator.onStatusMessage = { messages.append($0) }

        coordinator.uninstallAntigravityHooks()

        let finished = await waitUntil { !coordinator.isAntigravityHookSetupBusy }
        #expect(finished)
        #expect(coordinator.isAntigravityHookSetupBusy == false)

        let hooksData = try Data(contentsOf: fixture.manager.hooksURL)
        let root = try #require(try JSONSerialization.jsonObject(with: hooksData) as? [String: Any])
        #expect(root[AntigravityHookInstaller.managedHookName] == nil)
        #expect(root["other-tool"] != nil)
        #expect(coordinator.antigravityHookStatus?.managedHooksPresent == false)
        #expect(coordinator.antigravityHooksInstalled == false)
        #expect(store.intent(for: .antigravity) == .uninstalled)
        #expect(messages.values.contains("Antigravity hooks are not installed."))
    }

    @Test
    func uninstallAntigravityHooksReportsErrorWhenManagedEntryNotOwnedByOpenIsland() async throws {
        let fixture = try makeAntigravityFixture()
        defer { fixture.cleanup() }

        try FileManager.default.createDirectory(
            at: fixture.manager.antigravityDirectory,
            withIntermediateDirectories: true
        )
        let foreignHooksJSON = """
        {
          "open-island": {
            "Stop": [
              { "type": "command", "command": "/usr/local/bin/custom-user-hook" }
            ]
          }
        }
        """
        try Data(foreignHooksJSON.utf8).write(to: fixture.manager.hooksURL, options: .atomic)

        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }
        store.setIntent(.installed, for: .antigravity)

        let messages = StatusMessageBox()
        let coordinator = HookInstallationCoordinator(
            intentStore: store,
            antigravityHookInstallationManager: fixture.manager
        )
        coordinator.onStatusMessage = { messages.append($0) }

        coordinator.uninstallAntigravityHooks()

        let finished = await waitUntil { !coordinator.isAntigravityHookSetupBusy }
        #expect(finished)
        #expect(coordinator.isAntigravityHookSetupBusy == false)
        #expect(messages.values.contains(where: { $0.contains("Antigravity hook update failed:") }))
        #expect(store.intent(for: .antigravity) != .uninstalled)
        #expect(store.intent(for: .antigravity) == .installed)
    }

    @Test
    func stopCodexUsageMonitoringClearsSnapshot() {
        let (store, cleanupDefaults) = makeIsolatedIntentStore()
        defer { cleanupDefaults() }

        let coordinator = HookInstallationCoordinator(intentStore: store)
        coordinator.codexUsageSnapshot = CodexUsageSnapshot(
            sourceFilePath: "/tmp/rollout.jsonl",
            capturedAt: Date(timeIntervalSince1970: 1_000),
            windows: [
                CodexUsageWindow(
                    key: "primary",
                    label: "5h",
                    usedPercentage: 25,
                    leftPercentage: 75,
                    windowMinutes: 300,
                    resetsAt: nil
                ),
            ]
        )

        coordinator.stopCodexUsageMonitoring()

        #expect(coordinator.codexUsageSnapshot == nil)
    }

    private func makeAntigravityFixture() throws -> (
        manager: AntigravityHookInstallationManager,
        fakeBinary: URL,
        cleanup: () -> Void
    ) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-island-agy-coord-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let fakeBinary = root.appendingPathComponent("OpenIslandHooks")
        try Data("#!/bin/sh\necho '{}'\n".utf8).write(to: fakeBinary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBinary.path)

        let managedBinary = root.appendingPathComponent("managed/OpenIslandHooks")
        let manager = AntigravityHookInstallationManager(
            antigravityDirectory: root.appendingPathComponent("config", isDirectory: true),
            managedHooksBinaryURL: managedBinary
        )

        return (manager, fakeBinary, { try? FileManager.default.removeItem(at: root) })
    }

    private func waitUntil(
        timeout: Duration = .seconds(5),
        condition: () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                return false
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    private func makeIsolatedIntentStore() -> (AgentIntentStore, () -> Void) {
        let suiteName = "open-island-hook-coord-intent-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (AgentIntentStore(defaults: defaults), {
            defaults.removePersistentDomain(forName: suiteName)
        })
    }

    private func makeIsolatedRoots() throws -> (pi: URL, omp: URL, cleanup: () -> Void) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-island-hook-coord-\(UUID().uuidString)", isDirectory: true)
        let pi = root.appendingPathComponent("pi", isDirectory: true)
        let omp = root.appendingPathComponent("omp", isDirectory: true)
        try FileManager.default.createDirectory(at: pi, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: omp, withIntermediateDirectories: true)
        return (pi, omp, { try? FileManager.default.removeItem(at: root) })
    }

    private func installValidExtension(on manager: PiExtensionInstallationManager) throws {
        let source = "const source = \"__OPEN_ISLAND_PI_SOURCE__\";\n"
        _ = try manager.install(extensionSourceData: Data(source.utf8))
    }

    private func writeCorruptedManifest(at url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("{ not-json".utf8).write(to: url, options: .atomic)
    }
}

@MainActor
private final class StatusMessageBox {
    private(set) var values: [String] = []

    func append(_ message: String) {
        values.append(message)
    }
}
