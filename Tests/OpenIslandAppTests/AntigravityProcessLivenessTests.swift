import Foundation
import Testing
@testable import OpenIslandApp
@testable import OpenIslandCore

struct AntigravityProcessLivenessTests {
    // MARK: - AC-9: Process Discovery & lsof UUID Extraction

    @Test
    func discoverAntigravityProcessExtractsPresenceLockSessionID() {
        let discovery = ActiveAgentProcessDiscovery { executablePath, arguments in
            if executablePath == "/bin/ps" {
                return """
                  501 401 ttys003 /Users/test/.local/bin/agy --model gemini-2.5-pro
                  401 900 ttys003 -/bin/zsh
                  900 1 ?? /Applications/Ghostty.app/Contents/MacOS/ghostty
                """
            }

            guard executablePath == "/usr/sbin/lsof",
                  let pid = arguments.dropFirst(2).first else {
                return nil
            }

            guard pid == "501" else {
                Issue.record("unexpected lsof lookup for pid \(pid)")
                return nil
            }

            return """
            fcwd
            n/tmp/open-island
            f12
            n/Users/test/.gemini/antigravity-cli/presence/11111111-2222-3333-4444-555555555555.lock
            """
        }

        let snapshots = discovery.discover()

        #expect(snapshots == [
            .init(
                tool: .antigravity,
                sessionID: "11111111-2222-3333-4444-555555555555",
                workingDirectory: "/tmp/open-island",
                terminalTTY: "/dev/ttys003",
                terminalApp: "Ghostty"
            ),
        ])
    }

    @Test
    func discoverMatchesBareAgyAndIgnoresNonAgyAndTTYLessProcesses() {
        let discovery = ActiveAgentProcessDiscovery { executablePath, arguments in
            if executablePath == "/bin/ps" {
                return """
                  501 401 ttys001 agy
                  502 402 ttys002 /Users/test/.local/bin/agy --model gemini-2.5-pro
                  503 403 ttys003 /usr/local/bin/agy-helper --serve
                  504 404 ttys004 my-agy --watch
                  505 405 ttys005 grep agy
                  506 1 ?? /Users/test/.local/bin/agy --headless
                  401 900 ttys001 -/bin/zsh
                  402 900 ttys002 -/bin/zsh
                  900 1 ?? /Applications/Ghostty.app/Contents/MacOS/ghostty
                """
            }

            guard executablePath == "/usr/sbin/lsof",
                  let pid = arguments.dropFirst(2).first else {
                return nil
            }

            switch pid {
            case "501":
                return """
                fcwd
                n/tmp/repo-a
                f10
                n/Users/test/.gemini/antigravity-cli/presence/11111111-1111-1111-1111-111111111111.lock
                """
            case "502":
                return """
                fcwd
                n/tmp/repo-b
                f10
                n/Users/test/.gemini/antigravity-cli/presence/22222222-2222-2222-2222-222222222222.lock
                """
            default:
                Issue.record("unexpected lsof lookup for pid \(pid)")
                return nil
            }
        }

        let snapshots = discovery.discover()

        #expect(snapshots == [
            .init(
                tool: .antigravity,
                sessionID: "11111111-1111-1111-1111-111111111111",
                workingDirectory: "/tmp/repo-a",
                terminalTTY: "/dev/ttys001",
                terminalApp: "Ghostty"
            ),
            .init(
                tool: .antigravity,
                sessionID: "22222222-2222-2222-2222-222222222222",
                workingDirectory: "/tmp/repo-b",
                terminalTTY: "/dev/ttys002",
                terminalApp: "Ghostty"
            ),
        ])
    }

    @Test
    func discoverPrefersPresenceLockOverConversationDB() {
        let discovery = ActiveAgentProcessDiscovery { executablePath, _ in
            if executablePath == "/bin/ps" {
                return """
                  501 401 ttys003 agy
                  401 900 ttys003 -/bin/zsh
                  900 1 ?? /Applications/Ghostty.app/Contents/MacOS/ghostty
                """
            }

            guard executablePath == "/usr/sbin/lsof" else {
                return nil
            }

            return """
            fcwd
            n/tmp/open-island
            f11
            n/Users/test/.gemini/antigravity-cli/conversations/AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE.db
            f12
            n/Users/test/.gemini/antigravity-cli/presence/11111111-2222-3333-4444-555555555555.lock
            """
        }

        let snapshots = discovery.discover()

        #expect(snapshots.count == 1)
        #expect(snapshots.first?.sessionID == "11111111-2222-3333-4444-555555555555")
    }

    @Test
    func discoverFallsBackToConversationDBWithLowercasedUUID() {
        let discovery = ActiveAgentProcessDiscovery { executablePath, _ in
            if executablePath == "/bin/ps" {
                return """
                  501 401 ttys003 agy
                  401 900 ttys003 -/bin/zsh
                  900 1 ?? /Applications/Ghostty.app/Contents/MacOS/ghostty
                """
            }

            guard executablePath == "/usr/sbin/lsof" else {
                return nil
            }

            return """
            fcwd
            n/tmp/open-island
            f11
            n/Users/test/.gemini/antigravity-cli/conversations/AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE.db
            """
        }

        let snapshots = discovery.discover()

        #expect(snapshots == [
            .init(
                tool: .antigravity,
                sessionID: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
                workingDirectory: "/tmp/open-island",
                terminalTTY: "/dev/ttys003",
                terminalApp: "Ghostty"
            ),
        ])
    }

    @Test
    func discoverLeavesSessionIDNilWhenNeitherPresenceNorConversationDBOpen() {
        let discovery = ActiveAgentProcessDiscovery { executablePath, _ in
            if executablePath == "/bin/ps" {
                return """
                  501 401 ttys003 agy
                  401 900 ttys003 -/bin/zsh
                  900 1 ?? /Applications/Ghostty.app/Contents/MacOS/ghostty
                """
            }

            guard executablePath == "/usr/sbin/lsof" else {
                return nil
            }

            return """
            fcwd
            n/tmp/open-island
            f9
            n/Users/test/.gemini/config/hooks.json
            """
        }

        let snapshots = discovery.discover()

        #expect(snapshots == [
            .init(
                tool: .antigravity,
                sessionID: nil,
                workingDirectory: "/tmp/open-island",
                terminalTTY: "/dev/ttys003",
                terminalApp: "Ghostty"
            ),
        ])
    }

    @Test
    func discoverResolvesTmuxHostTerminalWhenDirectTerminalAppIsNil() {
        let discovery = ActiveAgentProcessDiscovery { executablePath, arguments in
            if executablePath == "/bin/ps" {
                return """
                  501 401 ttys010 /Users/test/.local/bin/agy
                  401 600 ttys010 -/bin/zsh
                  600 1 ?? /opt/homebrew/bin/tmux -S /tmp/tmux-501/default new-session -d
                  701 800 ttys002 tmux attach
                  800 900 ttys002 -/bin/zsh
                  900 1 ?? /Applications/Ghostty.app/Contents/MacOS/ghostty
                """
            }

            if executablePath == "/usr/sbin/lsof" {
                return """
                fcwd
                n/tmp/tmux-repo
                f12
                n/Users/test/.gemini/antigravity-cli/presence/33333333-4444-5555-6666-777777777777.lock
                """
            }

            if executablePath == "/usr/bin/which", arguments == ["tmux"] {
                return "/opt/homebrew/bin/tmux"
            }

            if executablePath.hasSuffix("/tmux") {
                if arguments.contains("list-panes") {
                    return "/dev/ttys010\tdev:1.0"
                }
                if arguments.contains("list-clients") {
                    return "/dev/ttys002"
                }
            }

            return nil
        }

        let snapshots = discovery.discover()

        #expect(snapshots == [
            .init(
                tool: .antigravity,
                sessionID: "33333333-4444-5555-6666-777777777777",
                workingDirectory: "/tmp/tmux-repo",
                terminalTTY: "/dev/ttys010",
                terminalApp: "Ghostty",
                tmuxTarget: "dev:1.0",
                tmuxSocketPath: "/tmp/tmux-501/default"
            ),
        ])
    }

    // MARK: - AC-10: Process Liveness Reconciliation

    @MainActor
    @Test
    func exactSessionIDMatchKeepsOnlyRunningSessionInSameWorkspace() {
        let coordinator = ProcessMonitoringCoordinator()
        let sessionA = makeAntigravitySession(
            id: "11111111-1111-1111-1111-111111111111",
            workingDirectory: "/tmp/shared-workspace",
            terminalTTY: "/dev/ttys001"
        )
        let sessionB = makeAntigravitySession(
            id: "22222222-2222-2222-2222-222222222222",
            workingDirectory: "/tmp/shared-workspace",
            terminalTTY: "/dev/ttys002"
        )

        coordinator.stateAccessor = { SessionState(sessions: [sessionA, sessionB]) }

        let alive = coordinator.sessionIDsWithAliveProcesses(
            activeProcesses: [
                .init(
                    tool: .antigravity,
                    sessionID: "11111111-1111-1111-1111-111111111111",
                    workingDirectory: "/tmp/shared-workspace",
                    terminalTTY: "/dev/ttys001",
                    terminalApp: "Ghostty"
                ),
            ],
            isCodexAppRunning: false
        )

        #expect(alive == ["11111111-1111-1111-1111-111111111111"])
    }

    @MainActor
    @Test
    func nilSessionIDProcessClaimsUniqueTTYMatch() {
        let coordinator = ProcessMonitoringCoordinator()
        let sessionA = makeAntigravitySession(
            id: "agy-tty-a",
            workingDirectory: "/tmp/repo-a",
            terminalTTY: "/dev/ttys010"
        )
        let sessionB = makeAntigravitySession(
            id: "agy-tty-b",
            workingDirectory: "/tmp/repo-b",
            terminalTTY: "/dev/ttys011"
        )

        coordinator.stateAccessor = { SessionState(sessions: [sessionA, sessionB]) }

        let alive = coordinator.sessionIDsWithAliveProcesses(
            activeProcesses: [
                .init(
                    tool: .antigravity,
                    sessionID: nil,
                    workingDirectory: "/tmp/repo-a",
                    terminalTTY: "/dev/ttys010"
                ),
            ],
            isCodexAppRunning: false
        )

        #expect(alive == ["agy-tty-a"])
    }

    @MainActor
    @Test
    func nilSessionIDProcessRejectsTTYMatchWhenCWDConflicts() {
        let coordinator = ProcessMonitoringCoordinator()
        let session = makeAntigravitySession(
            id: "agy-tty-conflict",
            workingDirectory: "/tmp/repo-old",
            terminalTTY: "/dev/ttys010"
        )

        coordinator.stateAccessor = { SessionState(sessions: [session]) }

        let alive = coordinator.sessionIDsWithAliveProcesses(
            activeProcesses: [
                .init(
                    tool: .antigravity,
                    sessionID: nil,
                    workingDirectory: "/tmp/repo-new",
                    terminalTTY: "/dev/ttys010"
                ),
            ],
            isCodexAppRunning: false
        )

        #expect(!alive.contains("agy-tty-conflict"))
    }

    @MainActor
    @Test
    func nilSessionIDProcessClaimsUniqueCWDMatch() {
        let coordinator = ProcessMonitoringCoordinator()
        let sessionA = makeAntigravitySession(
            id: "agy-cwd-a",
            workingDirectory: "/tmp/repo-a",
            terminalTTY: nil
        )
        let sessionB = makeAntigravitySession(
            id: "agy-cwd-b",
            workingDirectory: "/tmp/repo-b",
            terminalTTY: nil
        )

        coordinator.stateAccessor = { SessionState(sessions: [sessionA, sessionB]) }

        let alive = coordinator.sessionIDsWithAliveProcesses(
            activeProcesses: [
                .init(
                    tool: .antigravity,
                    sessionID: nil,
                    workingDirectory: "/tmp/repo-a",
                    terminalTTY: "/dev/ttys099"
                ),
            ],
            isCodexAppRunning: false
        )

        #expect(alive == ["agy-cwd-a"])
    }

    @MainActor
    @Test
    func ambiguousNilSessionIDProcessPreservesRemainingUnclaimedNonEndedSessions() {
        let coordinator = ProcessMonitoringCoordinator()
        let sessionA = makeAntigravitySession(
            id: "agy-ambig-a",
            workingDirectory: "/tmp/shared-repo",
            terminalTTY: nil
        )
        let sessionB = makeAntigravitySession(
            id: "agy-ambig-b",
            workingDirectory: "/tmp/shared-repo",
            terminalTTY: nil
        )

        coordinator.stateAccessor = { SessionState(sessions: [sessionA, sessionB]) }

        let alive = coordinator.sessionIDsWithAliveProcesses(
            activeProcesses: [
                .init(
                    tool: .antigravity,
                    sessionID: nil,
                    workingDirectory: "/tmp/shared-repo",
                    terminalTTY: "/dev/ttys050"
                ),
            ],
            isCodexAppRunning: false
        )

        #expect(alive == ["agy-ambig-a", "agy-ambig-b"])
    }

    @MainActor
    @Test
    func endedAntigravitySessionIsNeverKeptAlive() {
        let coordinator = ProcessMonitoringCoordinator()
        let endedExact = makeAntigravitySession(
            id: "33333333-3333-3333-3333-333333333333",
            workingDirectory: "/tmp/repo-ended",
            terminalTTY: "/dev/ttys020",
            isSessionEnded: true
        )
        let endedFallback = makeAntigravitySession(
            id: "44444444-4444-4444-4444-444444444444",
            workingDirectory: "/tmp/repo-other",
            terminalTTY: "/dev/ttys021",
            isSessionEnded: true
        )

        coordinator.stateAccessor = { SessionState(sessions: [endedExact, endedFallback]) }

        let alive = coordinator.sessionIDsWithAliveProcesses(
            activeProcesses: [
                .init(
                    tool: .antigravity,
                    sessionID: "33333333-3333-3333-3333-333333333333",
                    workingDirectory: "/tmp/repo-ended",
                    terminalTTY: "/dev/ttys020"
                ),
                .init(
                    tool: .antigravity,
                    sessionID: nil,
                    workingDirectory: "/tmp/unrelated",
                    terminalTTY: "/dev/ttys099"
                ),
            ],
            isCodexAppRunning: false
        )

        #expect(!alive.contains("33333333-3333-3333-3333-333333333333"))
        #expect(!alive.contains("44444444-4444-4444-4444-444444444444"))
    }

    @MainActor
    @Test
    func zeroAntigravityProcessesLeavesAllSessionsOutOfAliveSet() {
        let coordinator = ProcessMonitoringCoordinator()
        let session = makeAntigravitySession(
            id: "55555555-5555-5555-5555-555555555555",
            workingDirectory: "/tmp/repo-orphan",
            terminalTTY: "/dev/ttys030"
        )

        coordinator.stateAccessor = { SessionState(sessions: [session]) }

        let alive = coordinator.sessionIDsWithAliveProcesses(
            activeProcesses: [],
            isCodexAppRunning: false
        )

        #expect(alive.isEmpty)
    }

    // MARK: - Helpers

    private func makeAntigravitySession(
        id: String,
        workingDirectory: String?,
        terminalTTY: String?,
        isSessionEnded: Bool = false
    ) -> AgentSession {
        var session = AgentSession(
            id: id,
            title: "Antigravity · repo",
            tool: .antigravity,
            phase: isSessionEnded ? .completed : .running,
            summary: isSessionEnded ? "Done" : "Working",
            updatedAt: .now,
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "repo",
                paneTitle: "Antigravity",
                workingDirectory: workingDirectory,
                terminalTTY: terminalTTY
            )
        )
        session.isHookManaged = true
        session.isSessionEnded = isSessionEnded
        return session
    }
}
