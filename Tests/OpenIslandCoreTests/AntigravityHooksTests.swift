import Dispatch
import Foundation
import Testing
@testable import OpenIslandCore

@Suite("Antigravity Hooks")
struct AntigravityHooksTests {
    // MARK: - AC-1: Payload Decoding, Normalization & Tool Call Preview

    @Test("Decodes all 6 Antigravity hook event names in PascalCase and snake_case/lowercase")
    func decodesAllEventNamesInPascalCaseAndSnakeCase() throws {
        let cases: [(String, AntigravityHookEventName)] = [
            ("SessionStart", .sessionStart),
            ("session_start", .sessionStart),
            ("sessionstart", .sessionStart),
            ("PreInvocation", .preInvocation),
            ("pre_invocation", .preInvocation),
            ("preinvocation", .preInvocation),
            ("PostInvocation", .postInvocation),
            ("post_invocation", .postInvocation),
            ("postinvocation", .postInvocation),
            ("PreToolUse", .preToolUse),
            ("pre_tool_use", .preToolUse),
            ("pretooluse", .preToolUse),
            ("PostToolUse", .postToolUse),
            ("post_tool_use", .postToolUse),
            ("posttooluse", .postToolUse),
            ("Stop", .stop),
            ("stop", .stop),
        ]

        for (raw, expected) in cases {
            let decoded = try JSONDecoder().decode(
                AntigravityHookEventName.self,
                from: Data("\"\(raw)\"".utf8)
            )
            #expect(decoded == expected, "raw \(raw)")
        }
    }

    @Test("Decodes camelCase Antigravity payload with full metadata and toolCall")
    func decodesCamelCasePayload() throws {
        let json = """
        {
          "hookEventName": "PostToolUse",
          "conversationId": "conv-1234-abcd",
          "cwd": "/tmp/demo-project",
          "workspacePaths": ["/tmp/demo-project", "/tmp/extra"],
          "transcriptPath": "/Users/u/.gemini/antigravity-cli/brain/conv-1234-abcd/.system_generated/logs/transcript.jsonl",
          "artifactDirectoryPath": "/Users/u/.gemini/antigravity-cli/brain/conv-1234-abcd",
          "modelName": "gemini-3.1-pro",
          "lastUserInput": "Fix the failing unit test",
          "toolCall": {
            "id": "call-42",
            "name": "run_command",
            "args": {
              "CommandLine": "swift test --filter AntigravityHooksTests",
              "Cwd": "/tmp/demo-project"
            }
          },
          "stepIdx": 7,
          "invocationNum": 2,
          "initialNumSteps": 1,
          "executionNum": 3,
          "terminationReason": "NO_TOOL_CALL",
          "error": "exit status 1",
          "fullyIdle": true,
          "continuationActive": false
        }
        """

        let payload = try JSONDecoder().decode(AntigravityHookPayload.self, from: Data(json.utf8))
        #expect(payload.hookEventName == .postToolUse)
        #expect(payload.sessionID == "conv-1234-abcd")
        #expect(payload.cwd == "/tmp/demo-project")
        #expect(payload.workspacePaths == ["/tmp/demo-project", "/tmp/extra"])
        #expect(payload.transcriptPath == "/Users/u/.gemini/antigravity-cli/brain/conv-1234-abcd/.system_generated/logs/transcript.jsonl")
        #expect(payload.artifactDirectoryPath == "/Users/u/.gemini/antigravity-cli/brain/conv-1234-abcd")
        #expect(payload.modelName == "gemini-3.1-pro")
        #expect(payload.lastUserInput == "Fix the failing unit test")
        #expect(payload.toolCall?.id == "call-42")
        #expect(payload.toolCall?.name == "run_command")
        #expect(payload.toolName == "run_command")
        #expect(payload.toolInputPreview == "swift test --filter AntigravityHooksTests")
        #expect(payload.stepIdx == 7)
        #expect(payload.invocationNum == 2)
        #expect(payload.initialNumSteps == 1)
        #expect(payload.executionNum == 3)
        #expect(payload.terminationReason == "NO_TOOL_CALL")
        #expect(payload.error == "exit status 1")
        #expect(payload.fullyIdle == true)
        #expect(payload.continuationActive == false)
        #expect(payload.workspaceName == "demo-project")
        #expect(payload.sessionTitle == "Antigravity · demo-project")
    }

    @Test("cwd falls back to workspacePaths.first when missing or blank, and empty string when both absent")
    func cwdFallbackBehavior() throws {
        let missingCwdJSON = """
        {
          "hookEventName": "SessionStart",
          "conversationId": "conv-cwd-1",
          "workspacePaths": ["/tmp/from-workspace", "/tmp/second"]
        }
        """
        let missingCwd = try JSONDecoder().decode(AntigravityHookPayload.self, from: Data(missingCwdJSON.utf8))
        #expect(missingCwd.cwd == "/tmp/from-workspace")
        #expect(missingCwd.workspaceName == "from-workspace")

        let blankCwdJSON = """
        {
          "hookEventName": "SessionStart",
          "conversationId": "conv-cwd-2",
          "cwd": "   ",
          "workspacePaths": ["  ", "/tmp/from-second-workspace"]
        }
        """
        let blankCwd = try JSONDecoder().decode(AntigravityHookPayload.self, from: Data(blankCwdJSON.utf8))
        #expect(blankCwd.cwd == "/tmp/from-second-workspace")

        let neitherJSON = """
        {
          "hookEventName": "SessionStart",
          "conversationId": "conv-cwd-3"
        }
        """
        let neither = try JSONDecoder().decode(AntigravityHookPayload.self, from: Data(neitherJSON.utf8))
        #expect(neither.cwd == "")
    }

    @Test("toolInputPreview prioritizes expected keys and clips at 110 characters")
    func toolInputPreviewPriorityAndClipping() throws {
        let priorityOrder = [
            "CommandLine", "command", "Path", "file_path", "target_file",
            "Query", "query", "pattern", "prompt", "description", "url",
        ]

        // CommandLine wins over lower-priority keys.
        let commandWins = AntigravityHookPayload(
            cwd: "/tmp/demo",
            hookEventName: .preToolUse,
            sessionID: "s-1",
            toolCall: AntigravityToolCall(
                id: "1",
                name: "run_command",
                args: .object([
                    "url": .string("https://example.com"),
                    "command": .string("echo fallback"),
                    "CommandLine": .string("git diff --stat"),
                ])
            )
        )
        #expect(commandWins.toolInputPreview == "git diff --stat")

        // Each key in the priority list wins over the key immediately after it.
        for index in 0..<(priorityOrder.count - 1) {
            let higher = priorityOrder[index]
            let lower = priorityOrder[index + 1]
            let payload = AntigravityHookPayload(
                cwd: "/tmp/demo",
                hookEventName: .preToolUse,
                sessionID: "s-prio",
                toolCall: AntigravityToolCall(
                    name: "tool",
                    args: .object([
                        higher: .string("picked-\(higher)"),
                        lower: .string("ignored-\(lower)"),
                    ])
                )
            )
            #expect(payload.toolInputPreview == "picked-\(higher)")
        }

        // Lowest-priority key ("url") still wins over non-priority keys instead of falling back to "{...}".
        let urlBeatsCustomPayload = AntigravityHookPayload(
            cwd: "/tmp/demo",
            hookEventName: .preToolUse,
            sessionID: "s-url-prio",
            toolCall: AntigravityToolCall(
                name: "fetch_url",
                args: .object([
                    "url": .string("https://example.com/docs"),
                    "customKey": .string("ignored"),
                ])
            )
        )
        #expect(urlBeatsCustomPayload.toolInputPreview == "https://example.com/docs")

        // Long preview is clipped to 110 chars with trailing ellipsis.
        let longCommand = String(repeating: "a", count: 140)
        let clippedPayload = AntigravityHookPayload(
            cwd: "/tmp/demo",
            hookEventName: .preToolUse,
            sessionID: "s-clip",
            toolCall: AntigravityToolCall(
                name: "run_command",
                args: .object(["CommandLine": .string(longCommand)])
            )
        )
        let preview = try #require(clippedPayload.toolInputPreview)
        #expect(preview.count == 110)
        #expect(preview.hasSuffix("…"))
        #expect(preview == String(repeating: "a", count: 109) + "…")

        // Falls back to rendered args when no prioritized key exists.
        let fallbackPayload = AntigravityHookPayload(
            cwd: "/tmp/demo",
            hookEventName: .preToolUse,
            sessionID: "s-fallback",
            toolCall: AntigravityToolCall(
                name: "custom_tool",
                args: .object(["customKey": .string("customValue")])
            )
        )
        #expect(fallbackPayload.toolInputPreview == "{customKey: customValue}")
    }

    @Test("Throws DecodingError for missing/unknown hookEventName or missing/blank conversationId")
    func throwsDecodingErrorOnInvalidPayloads() {
        let missingEvent = """
        { "conversationId": "conv-1", "cwd": "/tmp" }
        """
        let unknownEvent = """
        { "hookEventName": "UnknownEvent", "conversationId": "conv-1", "cwd": "/tmp" }
        """
        let missingConversationID = """
        { "hookEventName": "SessionStart", "cwd": "/tmp" }
        """
        let blankConversationID = """
        { "hookEventName": "SessionStart", "conversationId": "   ", "cwd": "/tmp" }
        """

        for raw in [missingEvent, unknownEvent, missingConversationID, blankConversationID] {
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(AntigravityHookPayload.self, from: Data(raw.utf8))
            }
        }
    }

    @Test("AgentTool.antigravity exposes expected display metadata")
    func agentToolAntigravityMetadata() {
        #expect(AgentTool.antigravity.displayName == "Antigravity")
        #expect(AgentTool.antigravity.shortName == "AGY")
        #expect(AgentTool.antigravity.brandColorHex == "#2dd4bf")
        #expect(AgentTool.antigravity.isClaudeCodeFork == false)
    }

    // MARK: - AC-2: CLI-Only Surface Filter

    @Test("isCLISurface accepts antigravity-cli, nil, empty, and custom paths while rejecting desktop and IDE")
    func cliSurfaceFilterMatchesSpec() {
        let acceptedPaths: [String?] = [
            "/Users/u/.gemini/antigravity-cli/brain/id/.system_generated/logs/transcript.jsonl",
            nil,
            "",
            "   ",
            "/tmp/transcript.jsonl",
        ]
        for path in acceptedPaths {
            let payload = AntigravityHookPayload(
                cwd: "/tmp/demo",
                hookEventName: .sessionStart,
                sessionID: "s-cli",
                transcriptPath: path
            )
            #expect(payload.isCLISurface == true, "Expected CLI surface for \(String(describing: path))")
        }

        let rejectedPaths = [
            "/Users/u/.gemini/antigravity/brain/id/transcript.jsonl",
            "/Users/u/.gemini/antigravity-ide/brain/id/transcript.jsonl",
        ]
        for path in rejectedPaths {
            let payload = AntigravityHookPayload(
                cwd: "/tmp/demo",
                hookEventName: .sessionStart,
                sessionID: "s-non-cli",
                transcriptPath: path
            )
            #expect(payload.isCLISurface == false, "Expected non-CLI surface for \(path)")
        }
    }

    // MARK: - AC-3: Transcript Reply Reader on Stop

    @Test("AntigravityTranscriptReader extracts trimmed content from latest PLANNER_RESPONSE")
    func transcriptReaderExtractsLatestPlannerResponse() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let transcript = dir.appendingPathComponent("transcript.jsonl")
        let lines = [
            #"{"type":"USER_INPUT","content":"First prompt"}"#,
            #"{"type":"PLANNER_RESPONSE","content":"Older answer"}"#,
            #"{"type":"USER_INPUT","content":"Second prompt"}"#,
            #"{"type":"PLANNER_RESPONSE","content":"Intermediate reply"}"#,
            #"{"type":"PLANNER_RESPONSE","content":"  Final trimmed reply.\n  "}"#,
        ]
        try Data(lines.joined(separator: "\n").utf8).write(to: transcript)

        let reply = AntigravityTranscriptReader.latestAssistantReply(at: transcript.path)
        #expect(reply == "Final trimmed reply.")
    }

    @Test("AntigravityTranscriptReader stops at USER_INPUT turn boundary and does not leak prior turn reply")
    func transcriptReaderRespectsUserInputTurnBoundary() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let transcript = dir.appendingPathComponent("transcript.jsonl")
        let lines = [
            #"{"type":"USER_INPUT","content":"Turn 1"}"#,
            #"{"type":"PLANNER_RESPONSE","content":"Turn 1 answer"}"#,
            #"{"type":"USER_INPUT","content":"Turn 2 (cancelled before answer)"}"#,
            #"{"type":"PLANNER_RESPONSE","thinking":"Still thinking","tool_calls":[{"name":"run_command"}]}"#,
        ]
        try Data(lines.joined(separator: "\n").utf8).write(to: transcript)

        let reply = AntigravityTranscriptReader.latestAssistantReply(at: transcript.path)
        #expect(reply == nil)
    }

    @Test("AntigravityTranscriptReader skips tool-only PLANNER_RESPONSE and malformed JSON lines")
    func transcriptReaderSkipsToolOnlyAndMalformedLines() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let transcript = dir.appendingPathComponent("transcript.jsonl")
        let lines = [
            #"{"type":"USER_INPUT","content":"Run checks"}"#,
            #"{"type":"PLANNER_RESPONSE","content":"Valid reply in current turn"}"#,
            #"{"type":"PLANNER_RESPONSE","content":"   \n\t  "}"#,
            #"{"type":"PLANNER_RESPONSE","thinking":"hmm","tool_calls":[{"name":"read_file"}]}"#,
            #"{not valid json"#,
            #"   "#,
        ]
        try Data(lines.joined(separator: "\n").utf8).write(to: transcript)

        let reply = AntigravityTranscriptReader.latestAssistantReply(at: transcript.path)
        #expect(reply == "Valid reply in current turn")
    }

    @Test("AntigravityTranscriptReader reads trailing 256 KB window safely")
    func transcriptReaderReadsTrailing256KBWindow() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // File > 256 KB with reply at tail (preceded by multi-byte UTF-8 padding so tail offset splits a line).
        let withTailReply = dir.appendingPathComponent("large-tail-reply.jsonl")
        let paddingChunk = #"{"type":"TOOL_OUTPUT","content":""# + String(repeating: "日志", count: 1_000) + "\"}\n"
        var largeContent = #"{"type":"USER_INPUT","content":"start"}"# + "\n"
        while largeContent.utf8.count < 300_000 {
            largeContent += paddingChunk
        }
        largeContent += #"{"type":"PLANNER_RESPONSE","content":"Tail window reply"}"# + "\n"
        try Data(largeContent.utf8).write(to: withTailReply)

        #expect(AntigravityTranscriptReader.latestAssistantReply(at: withTailReply.path) == "Tail window reply")

        // File > 256 KB where the only PLANNER_RESPONSE sits before the trailing 256 KB window.
        let outsideTail = dir.appendingPathComponent("outside-tail.jsonl")
        var oldReplyContent = #"{"type":"PLANNER_RESPONSE","content":"Too old"}"# + "\n"
        while oldReplyContent.utf8.count < 300_000 {
            oldReplyContent += paddingChunk
        }
        try Data(oldReplyContent.utf8).write(to: outsideTail)

        #expect(AntigravityTranscriptReader.latestAssistantReply(at: outsideTail.path) == nil)
    }

    @Test("AntigravityTranscriptReader returns nil for missing, empty, or unreadable paths")
    func transcriptReaderHandlesMissingEmptyAndDirectoryPaths() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let missing = dir.appendingPathComponent("does-not-exist.jsonl")
        #expect(AntigravityTranscriptReader.latestAssistantReply(at: missing.path) == nil)

        let empty = dir.appendingPathComponent("empty.jsonl")
        try Data().write(to: empty)
        #expect(AntigravityTranscriptReader.latestAssistantReply(at: empty.path) == nil)

        // Passing a directory path must return nil without crashing.
        #expect(AntigravityTranscriptReader.latestAssistantReply(at: dir.path) == nil)
    }

    @Test("AntigravityTranscriptReader.isSubagentTranscript detects subagent transcripts including >64KB line 1 and rejects others")
    func transcriptReaderDetectsSubagentTranscripts() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Standard subagent transcript starting with SYSTEM_MESSAGE carrying [Message] and sender=
        let subagent = dir.appendingPathComponent("subagent.jsonl")
        try Data(
            [
                #"{"step_index":0,"source":"SYSTEM","type":"SYSTEM_MESSAGE","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-02T03:14:49Z sender=conv-main priority=MESSAGE_PRIORITY_HIGH content=Do work\n</SYSTEM_MESSAGE>"}"#,
                #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","content":"subagent done"}"#,
            ].joined(separator: "\n").utf8
        ).write(to: subagent)
        #expect(AntigravityTranscriptReader.isSubagentTranscript(at: subagent.path) == true)

        // Subagent transcript whose line 1 exceeds 64 KB (triggers truncated prefix fallback)
        let hugeSubagent = dir.appendingPathComponent("huge-subagent.jsonl")
        let hugePrompt = String(repeating: "a", count: 70 * 1024)
        let hugeLine = #"{"step_index":0,"source":"SYSTEM","type":"SYSTEM_MESSAGE","content":"[Message] sender=conv-main content="# + hugePrompt + #""}"# + "\n"
        try Data(hugeLine.utf8).write(to: hugeSubagent)
        #expect(AntigravityTranscriptReader.isSubagentTranscript(at: hugeSubagent.path) == true)

        // Main USER_INPUT transcript -> false
        let mainTranscript = dir.appendingPathComponent("main.jsonl")
        try Data(#"{"type":"USER_INPUT","content":"[Message] sender=fake"}"#.utf8).write(to: mainTranscript)
        #expect(AntigravityTranscriptReader.isSubagentTranscript(at: mainTranscript.path) == false)

        // PLANNER_RESPONSE-only transcript -> false
        let plannerOnly = dir.appendingPathComponent("planner-only.jsonl")
        try Data(#"{"type":"PLANNER_RESPONSE","content":"[Message] sender=fake"}"#.utf8).write(to: plannerOnly)
        #expect(AntigravityTranscriptReader.isSubagentTranscript(at: plannerOnly.path) == false)

        // SYSTEM_MESSAGE without [Message]/sender= (e.g. custom hook injectSteps) -> false
        let customSystem = dir.appendingPathComponent("custom-system.jsonl")
        try Data(#"{"type":"SYSTEM_MESSAGE","content":"Remember to check lint errors."}"#.utf8).write(to: customSystem)
        #expect(AntigravityTranscriptReader.isSubagentTranscript(at: customSystem.path) == false)

        // Empty, missing, and directory paths -> false
        let empty = dir.appendingPathComponent("empty.jsonl")
        try Data().write(to: empty)
        #expect(AntigravityTranscriptReader.isSubagentTranscript(at: empty.path) == false)
        #expect(AntigravityTranscriptReader.isSubagentTranscript(at: dir.appendingPathComponent("missing.jsonl").path) == false)
        #expect(AntigravityTranscriptReader.isSubagentTranscript(at: dir.path) == false)
    }

    @Test("Preserved assistant body clips at 8,000 chars and summary preview clips at 110 chars")
    func assistantReplyBodyAndSummaryClipping() throws {
        let veryLongReply = String(repeating: "x", count: 8_500)
        let payload = AntigravityHookPayload(
            cwd: "/tmp/demo",
            hookEventName: .stop,
            sessionID: "conv-clip",
            terminationReason: "NO_TOOL_CALL",
            lastAssistantMessage: veryLongReply
        )

        let storedBody = try #require(payload.defaultAntigravityMetadata.lastAssistantMessage)
        #expect(storedBody.count == 8_000)
        #expect(storedBody.hasSuffix("…"))
        #expect(storedBody == String(repeating: "x", count: 7_999) + "…")

        let summaryPreview = try #require(payload.lastAssistantMessagePreview)
        #expect(summaryPreview.count == 110)
        #expect(summaryPreview.hasSuffix("…"))
        #expect(summaryPreview == String(repeating: "x", count: 109) + "…")
    }

    // MARK: - AC-2 & AC-4: Bridge Lifecycle, Surface Filter & BridgeCodec

    @Test("BridgeServer ignores non-CLI surface payloads without creating or mutating sessions")
    func bridgeIgnoresNonCLISurfacePayloads() throws {
        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let client = BridgeCommandClient(socketURL: socketURL)

        // Desktop 2.0 event must not create a session.
        let desktopResponse = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .sessionStart,
                    sessionID: "desktop-session",
                    transcriptPath: "/Users/u/.gemini/antigravity/brain/desktop-session/transcript.jsonl"
                )
            )
        )
        #expect(desktopResponse == .acknowledged)
        #expect(server.sessionStateSnapshotForTests().session(id: "desktop-session") == nil)

        // IDE event must not create a session.
        let ideResponse = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preInvocation,
                    sessionID: "ide-session",
                    transcriptPath: "/Users/u/.gemini/antigravity-ide/brain/ide-session/transcript.jsonl",
                    lastUserInput: "Do not track"
                )
            )
        )
        #expect(ideResponse == .acknowledged)
        #expect(server.sessionStateSnapshotForTests().session(id: "ide-session") == nil)

        // Start a real CLI session, then send a non-CLI event with the same ID — must NOT mutate it.
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .sessionStart,
                    sessionID: "cli-session-guard",
                    transcriptPath: "/Users/u/.gemini/antigravity-cli/brain/cli-session-guard/.system_generated/logs/transcript.jsonl"
                )
            )
        )
        let before = try #require(server.sessionStateSnapshotForTests().session(id: "cli-session-guard"))

        let nonCLIMutation = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preInvocation,
                    sessionID: "cli-session-guard",
                    transcriptPath: "/Users/u/.gemini/antigravity/brain/cli-session-guard/transcript.jsonl",
                    lastUserInput: "Should be ignored"
                )
            )
        )
        #expect(nonCLIMutation == .acknowledged)
        let after = try #require(server.sessionStateSnapshotForTests().session(id: "cli-session-guard"))
        #expect(after.phase == before.phase)
        #expect(after.summary == before.summary)
        #expect(after.latestUserPromptText == nil)
    }

    @Test("SessionStart creates live Antigravity session with metadata and jump target")
    func bridgeSessionStartCreatesLiveSession() throws {
        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let transcriptPath = "/Users/u/.gemini/antigravity-cli/brain/conv-start/.system_generated/logs/transcript.jsonl"
        let response = try BridgeCommandClient(socketURL: socketURL).send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .sessionStart,
                    sessionID: "conv-start",
                    transcriptPath: transcriptPath,
                    modelName: "gemini-3.1-pro",
                    terminalApp: "Ghostty",
                    terminalTTY: "/dev/ttys010"
                )
            )
        )

        #expect(response == .acknowledged)
        let session = try #require(server.sessionStateSnapshotForTests().session(id: "conv-start"))
        #expect(session.tool == .antigravity)
        #expect(session.origin == .live)
        #expect(session.title == "Antigravity · demo-project")
        #expect(session.phase == .completed)
        #expect(session.summary == "Started Antigravity session in demo-project.")
        #expect(session.jumpTarget?.terminalApp == "Ghostty")
        #expect(session.jumpTarget?.terminalTTY == "/dev/ttys010")
        #expect(session.jumpTarget?.workspaceName == "demo-project")
        #expect(session.antigravityMetadata?.transcriptPath == transcriptPath)
        #expect(session.antigravityMetadata?.modelName == "gemini-3.1-pro")
        #expect(session.trackingTranscriptPath == transcriptPath)
    }

    @Test("PreInvocation ensures session, preserves initialUserPrompt, clears stale currentTool, and formats summary")
    func bridgePreInvocationLifecycleAndPromptPreservation() throws {
        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let client = BridgeCommandClient(socketURL: socketURL)

        // First PreInvocation without prior SessionStart ensures session exists.
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preInvocation,
                    sessionID: "conv-pre-inv",
                    lastUserInput: "Fix the failing unit test"
                )
            )
        )
        let afterFirst = try #require(server.sessionStateSnapshotForTests().session(id: "conv-pre-inv"))
        #expect(afterFirst.tool == .antigravity)
        #expect(afterFirst.phase == .running)
        #expect(afterFirst.summary == "Prompt: Fix the failing unit test")
        #expect(afterFirst.initialUserPromptText == "Fix the failing unit test")
        #expect(afterFirst.latestUserPromptText == "Fix the failing unit test")

        // Set a tool via PreToolUse, then fire a second PreInvocation with a new prompt.
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preToolUse,
                    sessionID: "conv-pre-inv",
                    toolCall: AntigravityToolCall(
                        id: "t-1",
                        name: "run_command",
                        args: .object(["CommandLine": .string("swift test")])
                    )
                )
            )
        )
        let duringTool = try #require(server.sessionStateSnapshotForTests().session(id: "conv-pre-inv"))
        #expect(duringTool.currentToolName == "run_command")
        #expect(duringTool.currentCommandPreviewText == "swift test")

        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preInvocation,
                    sessionID: "conv-pre-inv",
                    lastUserInput: "Now refactor the helper"
                )
            )
        )
        let afterSecond = try #require(server.sessionStateSnapshotForTests().session(id: "conv-pre-inv"))
        #expect(afterSecond.phase == .running)
        #expect(afterSecond.summary == "Prompt: Now refactor the helper")
        #expect(afterSecond.initialUserPromptText == "Fix the failing unit test")
        #expect(afterSecond.latestUserPromptText == "Now refactor the helper")
        #expect(afterSecond.currentToolName == nil)
        #expect(afterSecond.currentCommandPreviewText == nil)

        // PreInvocation without lastUserInput uses thinking summary.
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preInvocation,
                    sessionID: "conv-pre-inv"
                )
            )
        )
        let thinking = try #require(server.sessionStateSnapshotForTests().session(id: "conv-pre-inv"))
        #expect(thinking.phase == .running)
        #expect(thinking.summary == "Antigravity is thinking in demo-project.")
    }

    @Test("PreToolUse, PostToolUse, and PostInvocation update tool state and summaries while staying running")
    func bridgeToolLifecycleEvents() throws {
        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let client = BridgeCommandClient(socketURL: socketURL)

        // PreToolUse with named tool
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preToolUse,
                    sessionID: "conv-tools",
                    toolCall: AntigravityToolCall(
                        id: "c1",
                        name: "read_file",
                        args: .object(["Path": .string("/tmp/demo-project/README.md")])
                    )
                )
            )
        )
        let afterPreNamed = try #require(server.sessionStateSnapshotForTests().session(id: "conv-tools"))
        #expect(afterPreNamed.phase == .running)
        #expect(afterPreNamed.currentToolName == "read_file")
        #expect(afterPreNamed.currentCommandPreviewText == "/tmp/demo-project/README.md")
        #expect(afterPreNamed.summary == "Antigravity is running read_file in demo-project.")

        // PreToolUse with nil toolCall uses "a tool"
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preToolUse,
                    sessionID: "conv-tools-nil"
                )
            )
        )
        let afterPreNil = try #require(server.sessionStateSnapshotForTests().session(id: "conv-tools-nil"))
        #expect(afterPreNil.phase == .running)
        #expect(afterPreNil.summary == "Antigravity is running a tool in demo-project.")

        // PostToolUse without error clears currentTool and stays running
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .postToolUse,
                    sessionID: "conv-tools",
                    toolCall: AntigravityToolCall(id: "c1", name: "read_file")
                )
            )
        )
        let afterPostOK = try #require(server.sessionStateSnapshotForTests().session(id: "conv-tools"))
        #expect(afterPostOK.phase == .running)
        #expect(afterPostOK.currentToolName == nil)
        #expect(afterPostOK.currentCommandPreviewText == nil)
        #expect(afterPostOK.summary == "Antigravity finished read_file in demo-project.")

        // PostToolUse with nil toolCall uses "a tool"
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .postToolUse,
                    sessionID: "conv-tools-nil"
                )
            )
        )
        let afterPostNil = try #require(server.sessionStateSnapshotForTests().session(id: "conv-tools-nil"))
        #expect(afterPostNil.phase == .running)
        #expect(afterPostNil.summary == "Antigravity finished a tool in demo-project.")

        // PostToolUse with error clears currentTool, keeps running, reports error
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preToolUse,
                    sessionID: "conv-tools",
                    toolCall: AntigravityToolCall(
                        id: "c2",
                        name: "run_command",
                        args: .object(["CommandLine": .string("false")])
                    )
                )
            )
        )
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .postToolUse,
                    sessionID: "conv-tools",
                    toolCall: AntigravityToolCall(id: "c2", name: "run_command"),
                    error: "exit status 1"
                )
            )
        )
        let afterPostErr = try #require(server.sessionStateSnapshotForTests().session(id: "conv-tools"))
        #expect(afterPostErr.phase == .running)
        #expect(afterPostErr.currentToolName == nil)
        #expect(afterPostErr.currentCommandPreviewText == nil)
        #expect(afterPostErr.summary == "Antigravity tool failed: exit status 1")

        // PostInvocation keeps running and updates summary
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .postInvocation,
                    sessionID: "conv-tools"
                )
            )
        )
        let afterPostInv = try #require(server.sessionStateSnapshotForTests().session(id: "conv-tools"))
        #expect(afterPostInv.phase == .running)
        #expect(afterPostInv.summary == "Antigravity finished tool step in demo-project.")
    }

    @Test("Stop extracts transcript reply, clears current tool, and maps NO_TOOL_CALL and omitted reasons")
    func bridgeStopExtractsTranscriptAndHandlesNormalCompletion() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let transcript = dir.appendingPathComponent("transcript.jsonl")
        let longReply = "Fixed the flaky test in AntigravityHooksTests. " + String(repeating: "Details here. ", count: 12)
        let transcriptLine = try JSONSerialization.data(
            withJSONObject: ["type": "PLANNER_RESPONSE", "content": longReply]
        )
        try transcriptLine.write(to: transcript)

        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let observer = LocalBridgeClient(socketURL: socketURL)
        let stream = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))

        let client = BridgeCommandClient(socketURL: socketURL)
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preToolUse,
                    sessionID: "conv-stop-ok",
                    transcriptPath: transcript.path,
                    toolCall: AntigravityToolCall(
                        id: "c1",
                        name: "run_command",
                        args: .object(["CommandLine": .string("swift test")])
                    )
                )
            )
        )
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-stop-ok",
                    transcriptPath: transcript.path,
                    terminationReason: "NO_TOOL_CALL"
                )
            )
        )

        var iterator = stream.makeAsyncIterator()
        let completedEvent = try await nextMatchingAntigravityEvent(from: &iterator, maxEvents: 10) { event in
            if case .sessionCompleted = event { return true }
            return false
        }
        guard case let .sessionCompleted(completed) = completedEvent else {
            Issue.record("Expected sessionCompleted event")
            return
        }

        #expect(completed.sessionID == "conv-stop-ok")
        #expect(completed.isInterrupt == false)
        #expect(completed.summary.count == 110)
        #expect(completed.summary.hasSuffix("…"))

        let session = try #require(server.sessionStateSnapshotForTests().session(id: "conv-stop-ok"))
        #expect(session.phase == .completed)
        #expect(session.currentToolName == nil)
        #expect(session.currentCommandPreviewText == nil)
        #expect(session.completionAssistantMessageText == longReply.trimmingCharacters(in: .whitespacesAndNewlines))

        // Omitted terminationReason without transcript reply uses fallback summary and isInterrupt == false.
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-stop-omitted"
                )
            )
        )
        let omittedEvent = try await nextMatchingAntigravityEvent(from: &iterator, maxEvents: 10) { event in
            if case let .sessionCompleted(p) = event, p.sessionID == "conv-stop-omitted" { return true }
            return false
        }
        guard case let .sessionCompleted(omitted) = omittedEvent else {
            Issue.record("Expected omitted sessionCompleted event")
            return
        }
        #expect(omitted.isInterrupt == false)
        #expect(omitted.summary == "Antigravity completed a turn in demo-project.")
    }

    @Test("Stop falls back to stored antigravityMetadata.transcriptPath when payload omits transcriptPath")
    func bridgeStopFallsBackToStoredTranscriptPath() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let transcript = dir.appendingPathComponent("transcript.jsonl")
        try Data(
            [
                #"{"type":"USER_INPUT","content":"Summarize the diff"}"#,
                #"{"type":"PLANNER_RESPONSE","content":"Fallback transcript reply from stored metadata."}"#,
            ].joined(separator: "\n").utf8
        ).write(to: transcript)

        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let observer = LocalBridgeClient(socketURL: socketURL)
        let stream = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))

        let client = BridgeCommandClient(socketURL: socketURL)
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .sessionStart,
                    sessionID: "conv-stop-stored-transcript",
                    transcriptPath: transcript.path
                )
            )
        )

        let beforeStop = try #require(
            server.sessionStateSnapshotForTests().session(id: "conv-stop-stored-transcript")
        )
        #expect(beforeStop.antigravityMetadata?.transcriptPath == transcript.path)

        // Stop payload intentionally omits transcriptPath and lastAssistantMessage.
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-stop-stored-transcript",
                    terminationReason: "NO_TOOL_CALL"
                )
            )
        )

        var iterator = stream.makeAsyncIterator()
        let completed = try await nextCompletedEvent(for: "conv-stop-stored-transcript", from: &iterator)
        #expect(completed.isInterrupt == false)
        #expect(completed.summary == "Fallback transcript reply from stored metadata.")

        let session = try #require(
            server.sessionStateSnapshotForTests().session(id: "conv-stop-stored-transcript")
        )
        #expect(session.phase == .completed)
        #expect(session.completionAssistantMessageText == "Fallback transcript reply from stored metadata.")
        #expect(session.antigravityMetadata?.transcriptPath == transcript.path)
    }

    @Test("Stop handles USER_CANCELED with isInterrupt == true and no prior-turn reply leak")
    func bridgeStopUserCanceledHandling() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let transcript = dir.appendingPathComponent("transcript.jsonl")
        try Data(
            [
                #"{"type":"USER_INPUT","content":"Turn 1"}"#,
                #"{"type":"PLANNER_RESPONSE","content":"Turn 1 reply"}"#,
            ].joined(separator: "\n").utf8
        ).write(to: transcript)

        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let observer = LocalBridgeClient(socketURL: socketURL)
        let stream = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))

        let client = BridgeCommandClient(socketURL: socketURL)
        // Turn 1 completes with reply
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-cancel",
                    transcriptPath: transcript.path,
                    terminationReason: "NO_TOOL_CALL"
                )
            )
        )
        #expect(server.sessionStateSnapshotForTests().session(id: "conv-cancel")?.completionAssistantMessageText == "Turn 1 reply")

        // Turn 2 starts and is cancelled before any reply — append USER_INPUT only
        try Data(
            [
                #"{"type":"USER_INPUT","content":"Turn 1"}"#,
                #"{"type":"PLANNER_RESPONSE","content":"Turn 1 reply"}"#,
                #"{"type":"USER_INPUT","content":"Turn 2"}"#,
            ].joined(separator: "\n").utf8
        ).write(to: transcript)

        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-cancel",
                    transcriptPath: transcript.path,
                    terminationReason: "USER_CANCELED"
                )
            )
        )

        var iterator = stream.makeAsyncIterator()
        let cancelEvent = try await nextMatchingAntigravityEvent(from: &iterator, maxEvents: 12) { event in
            if case let .sessionCompleted(p) = event, p.sessionID == "conv-cancel", p.isInterrupt == true {
                return true
            }
            return false
        }
        guard case let .sessionCompleted(cancelled) = cancelEvent else {
            Issue.record("Expected cancelled completion event")
            return
        }
        #expect(cancelled.isInterrupt == true)
        #expect(cancelled.summary == "Antigravity turn cancelled in demo-project.")
        #expect(server.sessionStateSnapshotForTests().session(id: "conv-cancel")?.completionAssistantMessageText == nil)

        // USER_CANCELED when current turn DID produce a partial reply uses clipped reply and keeps isInterrupt == true.
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-cancel-with-reply",
                    terminationReason: "USER_CANCELED",
                    lastAssistantMessage: "Partial progress before cancel."
                )
            )
        )
        let cancelWithReplyEvent = try await nextMatchingAntigravityEvent(from: &iterator, maxEvents: 10) { event in
            if case let .sessionCompleted(p) = event, p.sessionID == "conv-cancel-with-reply" {
                return true
            }
            return false
        }
        guard case let .sessionCompleted(cancelWithReply) = cancelWithReplyEvent else {
            Issue.record("Expected cancelWithReply completion event")
            return
        }
        #expect(cancelWithReply.isInterrupt == true)
        #expect(cancelWithReply.summary == "Partial progress before cancel.")
    }

    @Test("Stop handles ERROR and all runtime termination reasons with isInterrupt == false")
    func bridgeStopErrorAndRuntimeTerminationReasons() async throws {
        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let observer = LocalBridgeClient(socketURL: socketURL)
        let stream = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))

        let client = BridgeCommandClient(socketURL: socketURL)
        var iterator = stream.makeAsyncIterator()

        // 1. ERROR with error text
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "stop-err-1",
                    terminationReason: "ERROR",
                    error: "rate limit exceeded",
                    lastAssistantMessage: "Should not beat explicit error"
                )
            )
        )
        let err1 = try await nextCompletedEvent(for: "stop-err-1", from: &iterator)
        #expect(err1.isInterrupt == false)
        #expect(err1.summary == "Antigravity turn failed: rate limit exceeded")

        // 2. ERROR without error text, with reply
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "stop-err-2",
                    terminationReason: "ERROR",
                    lastAssistantMessage: "Partial explanation of failure."
                )
            )
        )
        let err2 = try await nextCompletedEvent(for: "stop-err-2", from: &iterator)
        #expect(err2.isInterrupt == false)
        #expect(err2.summary == "Partial explanation of failure.")

        // 3. ERROR without error text and without reply
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "stop-err-3",
                    terminationReason: "ERROR"
                )
            )
        )
        let err3 = try await nextCompletedEvent(for: "stop-err-3", from: &iterator)
        #expect(err3.isInterrupt == false)
        #expect(err3.summary == "Antigravity failed to finish a turn in demo-project.")

        // 4. All 6 runtime stop reasons without reply -> descriptive fallback; with reply -> clipped reply
        let runtimeReasons: [(String, String)] = [
            ("MAX_INVOCATIONS", "Antigravity turn stopped: max invocations reached in demo-project."),
            ("MAX_FORCED_INVOCATIONS", "Antigravity turn stopped: max forced invocations reached in demo-project."),
            ("MAX_TOKEN_BUDGET_EXCEEDED", "Antigravity turn stopped: token budget exceeded in demo-project."),
            ("TERMINAL_STEP_TYPE", "Antigravity turn stopped: terminal step reached in demo-project."),
            ("TERMINAL_CUSTOM_HOOK", "Antigravity turn stopped: custom hook halted turn in demo-project."),
            ("INJECTED_RESPONSE", "Antigravity turn stopped: injected response in demo-project."),
        ]

        for (reason, expectedFallback) in runtimeReasons {
            let bareID = "runtime-bare-\(reason)"
            _ = try client.send(
                .processAntigravityHook(
                    AntigravityHookPayload(
                        cwd: "/tmp/demo-project",
                        hookEventName: .stop,
                        sessionID: bareID,
                        terminationReason: reason
                    )
                )
            )
            let bareCompleted = try await nextCompletedEvent(for: bareID, from: &iterator)
            #expect(bareCompleted.isInterrupt == false, "reason \(reason)")
            #expect(bareCompleted.summary == expectedFallback, "reason \(reason)")

            let replyID = "runtime-reply-\(reason)"
            _ = try client.send(
                .processAntigravityHook(
                    AntigravityHookPayload(
                        cwd: "/tmp/demo-project",
                        hookEventName: .stop,
                        sessionID: replyID,
                        terminationReason: reason,
                        lastAssistantMessage: "Summary for \(reason)"
                    )
                )
            )
            let replyCompleted = try await nextCompletedEvent(for: replyID, from: &iterator)
            #expect(replyCompleted.isInterrupt == false, "reason \(reason)")
            #expect(replyCompleted.summary == "Summary for \(reason)", "reason \(reason)")
        }
    }

    @Test("Stop defers completion until fullyIdle == true and suppresses subagent hooks")
    func bridgeStopDefersCompletionUntilFullyIdleAndSuppressesSubagent() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let mainDir = dir.appendingPathComponent(".gemini/antigravity-cli/brain/conv-main/.system_generated/logs", isDirectory: true)
        let subDir = dir.appendingPathComponent(".gemini/antigravity-cli/brain/conv-subagent/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: mainDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let mainTranscript = mainDir.appendingPathComponent("transcript_full.jsonl")
        let subTranscript = subDir.appendingPathComponent("transcript_full.jsonl")

        var mainLines = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","content":"Run task"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","content":"I started the Progress Tester subagent."}"#,
        ]
        try Data((mainLines.joined(separator: "\n") + "\n").utf8).write(to: mainTranscript)

        let subLines = [
            #"{"step_index":0,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","content":"The following is a <SYSTEM_MESSAGE> not actually sent by the user.\n\n<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-02T03:14:49Z sender=conv-main priority=MESSAGE_PRIORITY_HIGH content=Do work\n</SYSTEM_MESSAGE>"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","content":"subagent done"}"#,
        ]
        try Data((subLines.joined(separator: "\n") + "\n").utf8).write(to: subTranscript)

        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let observer = LocalBridgeClient(socketURL: socketURL)
        let stream = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))

        let client = BridgeCommandClient(socketURL: socketURL)

        // 1. Main SessionStart & PreInvocation
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .sessionStart,
                    sessionID: "conv-main",
                    transcriptPath: mainTranscript.path,
                    lastUserInput: "Run task"
                )
            )
        )
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preInvocation,
                    sessionID: "conv-main",
                    transcriptPath: mainTranscript.path,
                    lastUserInput: "Run task"
                )
            )
        )

        // 2. Main PreToolUse & PostToolUse (invoke_subagent)
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preToolUse,
                    sessionID: "conv-main",
                    transcriptPath: mainTranscript.path,
                    lastUserInput: "Run task",
                    toolCall: AntigravityToolCall(id: "t1", name: "invoke_subagent")
                )
            )
        )
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .postToolUse,
                    sessionID: "conv-main",
                    transcriptPath: mainTranscript.path,
                    lastUserInput: "Run task",
                    toolCall: AntigravityToolCall(id: "t1", name: "invoke_subagent")
                )
            )
        )

        // 3. Subagent SessionStart (with empty lastUserInput decoded as nil)
        let subSessionStartJSON = """
        {
          "hookEventName": "SessionStart",
          "conversationId": "conv-subagent",
          "cwd": "/tmp/demo-project",
          "lastUserInput": "",
          "transcriptPath": "\(subTranscript.path)"
        }
        """
        let subStartPayload = try JSONDecoder().decode(AntigravityHookPayload.self, from: Data(subSessionStartJSON.utf8))
        _ = try client.send(.processAntigravityHook(subStartPayload))

        // 4. Main Stop #1 with fullyIdle: false (yielded after launching subagent)
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-main",
                    transcriptPath: mainTranscript.path,
                    lastUserInput: "Run task",
                    terminationReason: "NO_TOOL_CALL",
                    fullyIdle: false
                )
            )
        )
        let afterStop1 = try #require(server.sessionStateSnapshotForTests().session(id: "conv-main"))
        #expect(afterStop1.phase == .running)
        #expect(afterStop1.currentToolName == nil)
        #expect(afterStop1.summary == "I started the Progress Tester subagent.")

        // 5. Main wakes on subagent progress, then Stop #2 with fullyIdle: false
        mainLines.append(#"{"step_index":2,"source":"SYSTEM","type":"SYSTEM_MESSAGE","content":"[Message] sender=conv-subagent content=progress step 1"}"#)
        mainLines.append(#"{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","content":"Received progress update from the subagent: progress step 1."}"#)
        try Data((mainLines.joined(separator: "\n") + "\n").utf8).write(to: mainTranscript)

        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preInvocation,
                    sessionID: "conv-main",
                    transcriptPath: mainTranscript.path,
                    lastUserInput: "Run task"
                )
            )
        )
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-main",
                    transcriptPath: mainTranscript.path,
                    lastUserInput: "Run task",
                    terminationReason: "NO_TOOL_CALL",
                    fullyIdle: false
                )
            )
        )
        let afterStop2 = try #require(server.sessionStateSnapshotForTests().session(id: "conv-main"))
        #expect(afterStop2.phase == .running)
        #expect(afterStop2.summary == "Received progress update from the subagent: progress step 1.")

        // 6. Subagent PreInvocation & Stop (fullyIdle: true) must be suppressed
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preInvocation,
                    sessionID: "conv-subagent",
                    transcriptPath: subTranscript.path
                )
            )
        )
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-subagent",
                    transcriptPath: subTranscript.path,
                    terminationReason: "NO_TOOL_CALL",
                    fullyIdle: true
                )
            )
        )
        #expect(server.sessionStateSnapshotForTests().session(id: "conv-subagent") == nil)

        // 7. Subagent finishes -> Main wakes and emits Stop #3 with fullyIdle: true
        mainLines.append(#"{"step_index":4,"source":"SYSTEM","type":"SYSTEM_MESSAGE","content":"Subagent conv-subagent has gone idle."}"#)
        mainLines.append(#"{"step_index":5,"source":"MODEL","type":"PLANNER_RESPONSE","content":"ALL DONE"}"#)
        try Data((mainLines.joined(separator: "\n") + "\n").utf8).write(to: mainTranscript)

        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preInvocation,
                    sessionID: "conv-main",
                    transcriptPath: mainTranscript.path,
                    lastUserInput: "Run task"
                )
            )
        )
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-main",
                    transcriptPath: mainTranscript.path,
                    lastUserInput: "Run task",
                    terminationReason: "NO_TOOL_CALL",
                    fullyIdle: true
                )
            )
        )

        let afterStop3 = try #require(server.sessionStateSnapshotForTests().session(id: "conv-main"))
        #expect(afterStop3.phase == .completed)
        #expect(afterStop3.summary == "ALL DONE")
        #expect(afterStop3.completionAssistantMessageText == "ALL DONE")

        var iterator = stream.makeAsyncIterator()
        var completedEvents: [SessionCompleted] = []
        for _ in 0..<32 {
            guard let event = try await iterator.next() else { break }
            if case let .sessionCompleted(completed) = event {
                completedEvents.append(completed)
                if completed.sessionID == "conv-main" {
                    break
                }
            }
        }

        #expect(completedEvents.count == 1)
        let finalCompleted = try #require(completedEvents.first)
        #expect(finalCompleted.sessionID == "conv-main")
        #expect(finalCompleted.summary == "ALL DONE")
        #expect(finalCompleted.isInterrupt == false)
    }

    @Test("Stop with fullyIdle == false uses waiting fallback when reply absent, while USER_CANCELED and ERROR still complete")
    func bridgeStopNonIdleFallbackAndAbnormalReasons() async throws {
        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let observer = LocalBridgeClient(socketURL: socketURL)
        let stream = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))

        let client = BridgeCommandClient(socketURL: socketURL)

        // 1. Normal Stop with fullyIdle: false and no reply -> stays running with waiting fallback
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "non-idle-wait",
                    terminationReason: "NO_TOOL_CALL",
                    fullyIdle: false
                )
            )
        )
        let waitSession = try #require(server.sessionStateSnapshotForTests().session(id: "non-idle-wait"))
        #expect(waitSession.phase == .running)
        #expect(waitSession.summary == "Antigravity is waiting on background tasks in demo-project.")

        // 2. USER_CANCELED with fullyIdle: false -> completes with isInterrupt == true
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "non-idle-cancel",
                    terminationReason: "USER_CANCELED",
                    fullyIdle: false
                )
            )
        )
        // 3. ERROR with fullyIdle: false -> completes with isInterrupt == false
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "non-idle-error",
                    terminationReason: "ERROR",
                    error: "network failure",
                    fullyIdle: false
                )
            )
        )

        var iterator = stream.makeAsyncIterator()
        var completedByID: [String: SessionCompleted] = [:]
        for _ in 0..<20 {
            guard let event = try await iterator.next() else { break }
            if case let .sessionCompleted(completed) = event {
                completedByID[completed.sessionID] = completed
                if completedByID["non-idle-cancel"] != nil && completedByID["non-idle-error"] != nil {
                    break
                }
            }
        }

        #expect(completedByID["non-idle-wait"] == nil)
        let cancelled = try #require(completedByID["non-idle-cancel"])
        #expect(cancelled.isInterrupt == true)
        let errored = try #require(completedByID["non-idle-error"])
        #expect(errored.isInterrupt == false)
        #expect(errored.summary == "Antigravity turn failed: network failure")
    }

    @Test("BridgeServer retires ghost subagent session created before transcript exists")
    func bridgeRetiresGhostSubagentSessionCreatedBeforeTranscriptExists() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let subDir = dir.appendingPathComponent(".gemini/antigravity-cli/brain/conv-ghost-sub/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let subTranscript = subDir.appendingPathComponent("transcript_full.jsonl")

        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let observer = LocalBridgeClient(socketURL: socketURL)
        let stream = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))

        let client = BridgeCommandClient(socketURL: socketURL)

        // SessionStart arrives before transcript file exists on disk -> creates ghost session.
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .sessionStart,
                    sessionID: "conv-ghost-sub",
                    transcriptPath: subTranscript.path
                )
            )
        )
        #expect(server.sessionStateSnapshotForTests().session(id: "conv-ghost-sub") != nil)

        // Now subagent transcript flushes with SYSTEM_MESSAGE [Message] sender=...
        let subLines = [
            #"{"step_index":0,"source":"SYSTEM","type":"SYSTEM_MESSAGE","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-02T03:14:49Z sender=conv-main priority=MESSAGE_PRIORITY_HIGH content=Do work\n</SYSTEM_MESSAGE>"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","content":"subagent done"}"#,
        ]
        try Data((subLines.joined(separator: "\n") + "\n").utf8).write(to: subTranscript)

        // Next hook (PreInvocation, then Stop) detects subagent transcript and silently retires ghost session.
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .preInvocation,
                    sessionID: "conv-ghost-sub",
                    transcriptPath: subTranscript.path
                )
            )
        )
        let retired = try #require(server.sessionStateSnapshotForTests().session(id: "conv-ghost-sub"))
        #expect(retired.isSessionEnded == true)

        // Subsequent Stop must remain suppressed and not resurrect or un-end the session.
        _ = try client.send(
            .processAntigravityHook(
                AntigravityHookPayload(
                    cwd: "/tmp/demo-project",
                    hookEventName: .stop,
                    sessionID: "conv-ghost-sub",
                    transcriptPath: subTranscript.path,
                    terminationReason: "NO_TOOL_CALL",
                    fullyIdle: true
                )
            )
        )
        let afterStop = try #require(server.sessionStateSnapshotForTests().session(id: "conv-ghost-sub"))
        #expect(afterStop.isSessionEnded == true)

        var iterator = stream.makeAsyncIterator()
        let completed = try await nextCompletedEvent(for: "conv-ghost-sub", from: &iterator)
        #expect(completed.isInterrupt == true)
        #expect(completed.isSessionEnd == true)
    }

    @Test("BridgeCodec round-trips processAntigravityHook and antigravitySessionMetadataUpdated")
    func bridgeCodecRoundTripsAntigravityEnvelopes() throws {
        let hookPayload = AntigravityHookPayload(
            cwd: "/tmp/demo-project",
            hookEventName: .postToolUse,
            sessionID: "conv-codec",
            workspacePaths: ["/tmp/demo-project"],
            transcriptPath: "/Users/u/.gemini/antigravity-cli/brain/conv-codec/.system_generated/logs/transcript.jsonl",
            modelName: "gemini-3.1-pro",
            lastUserInput: "Run tests",
            toolCall: AntigravityToolCall(
                id: "call-1",
                name: "run_command",
                args: .object(["CommandLine": .string("swift test")])
            ),
            terminationReason: "NO_TOOL_CALL",
            error: nil,
            lastAssistantMessage: "All tests green."
        )
        let commandEnvelope = BridgeEnvelope.command(.processAntigravityHook(hookPayload))
        var commandBuffer = try BridgeCodec.encodeLine(commandEnvelope)
        let decodedCommands = try BridgeCodec.decodeLines(from: &commandBuffer)
        #expect(decodedCommands == [commandEnvelope])

        let metadataEvent = AgentEvent.antigravitySessionMetadataUpdated(
            AntigravitySessionMetadataUpdated(
                sessionID: "conv-codec",
                antigravityMetadata: AntigravitySessionMetadata(
                    transcriptPath: hookPayload.transcriptPath,
                    modelName: "gemini-3.1-pro",
                    initialUserPrompt: "Initial",
                    lastUserPrompt: "Run tests",
                    lastAssistantMessage: "All tests green.",
                    currentTool: "run_command",
                    currentToolInputPreview: "swift test"
                ),
                timestamp: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
        let eventEnvelope = BridgeEnvelope.event(metadataEvent)
        var eventBuffer = try BridgeCodec.encodeLine(eventEnvelope)
        let decodedEvents = try BridgeCodec.decodeLines(from: &eventBuffer)
        #expect(decodedEvents == [eventEnvelope])

        // AgentSession with .antigravity tool and antigravityMetadata round-trips through Codable.
        let session = AgentSession(
            id: "conv-codec",
            title: "Antigravity · demo-project",
            tool: .antigravity,
            origin: .live,
            attachmentState: .attached,
            phase: .completed,
            summary: "All tests green.",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            antigravityMetadata: AntigravitySessionMetadata(
                transcriptPath: hookPayload.transcriptPath,
                modelName: "gemini-3.1-pro",
                initialUserPrompt: "Initial",
                lastUserPrompt: "Run tests",
                lastAssistantMessage: "All tests green."
            )
        )
        let encodedSession = try JSONEncoder().encode(session)
        let decodedSession = try JSONDecoder().decode(AgentSession.self, from: encodedSession)
        #expect(decodedSession == session)
        #expect(decodedSession.trackingTranscriptPath == hookPayload.transcriptPath)
        #expect(decodedSession.initialUserPromptText == "Initial")
        #expect(decodedSession.latestUserPromptText == "Run tests")
        #expect(decodedSession.completionAssistantMessageText == "All tests green.")
    }

    // MARK: - AC-5: Hooks CLI Output & Fail-Open Contract

    @Test("AntigravityHookOutputEncoder returns newline-terminated empty JSON object")
    func hookOutputEncoderReturnsEmptyJSONObject() {
        #expect(AntigravityHookOutputEncoder.standardOutput() == Data("{}\n".utf8))
    }

    @Test("AntigravityHookCLIHandler populates Stop transcript reply, forwards with 40s timeout, and outputs {}")
    func cliHandlerForwardsStopWithTranscriptReplyAnd40sTimeout() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cliSubdir = dir.appendingPathComponent(".gemini/antigravity-cli/brain/conv-cli-stop", isDirectory: true)
        try FileManager.default.createDirectory(at: cliSubdir, withIntermediateDirectories: true)
        let transcript = cliSubdir.appendingPathComponent("transcript.jsonl")
        try Data(
            #"{"type":"PLANNER_RESPONSE","content":"CLI stop reply from transcript."}"#.utf8
        ).write(to: transcript)

        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let stdinJSON = """
        {
          "hookEventName": "Stop",
          "conversationId": "conv-cli-stop",
          "cwd": "/tmp/demo-project",
          "transcriptPath": "\(transcript.path)",
          "terminationReason": "NO_TOOL_CALL"
        }
        """

        var capturedTimeout: TimeInterval?
        var capturedPayload: AntigravityHookPayload?
        let client = BridgeCommandClient(socketURL: socketURL)

        let result = AntigravityHookCLIHandler.run(
            inputProvider: { Data(stdinJSON.utf8) },
            environment: ["TERM_PROGRAM": "ghostty"],
            runtimeContextTransform: { payload, env in
                payload.withRuntimeContext(
                    environment: env,
                    currentTTYProvider: { "/dev/ttys042" },
                    terminalLocatorProvider: { _ in (nil, nil, nil) }
                )
            }
        ) { payload, timeout in
            capturedPayload = payload
            capturedTimeout = timeout
            _ = try client.send(.processAntigravityHook(payload), timeout: timeout)
        }

        #expect(result.stdout == Data("{}\n".utf8))
        #expect(result.stderrMessage == nil)
        #expect(capturedTimeout == 40)
        #expect(capturedPayload?.lastAssistantMessage == "CLI stop reply from transcript.")

        let session = try #require(server.sessionStateSnapshotForTests().session(id: "conv-cli-stop"))
        #expect(session.phase == .completed)
        #expect(session.summary == "CLI stop reply from transcript.")
        #expect(session.completionAssistantMessageText == "CLI stop reply from transcript.")
    }

    @Test("AntigravityHookCLIHandler skips bridge forwarding for non-CLI surfaces and still outputs {}")
    func cliHandlerSkipsBridgeForNonCLISurfaces() {
        let nonCLIPaths = [
            "/Users/u/.gemini/antigravity/brain/conv-desktop/transcript.jsonl",
            "/Users/u/.gemini/antigravity-ide/brain/conv-ide/transcript.jsonl",
        ]

        for path in nonCLIPaths {
            let stdinJSON = """
            {
              "hookEventName": "Stop",
              "conversationId": "conv-non-cli",
              "cwd": "/tmp/demo-project",
              "transcriptPath": "\(path)"
            }
            """
            var forwardCalled = false

            let result = AntigravityHookCLIHandler.run(
                inputProvider: { Data(stdinJSON.utf8) },
                environment: [:]
            ) { _, _ in
                forwardCalled = true
            }

            #expect(forwardCalled == false, "Bridge should not be called for \(path)")
            #expect(result.stdout == Data("{}\n".utf8))
            #expect(result.stderrMessage == nil)
        }
    }

    @Test("AntigravityHookCLIHandler fails open with {} on skip-hooks, empty stdin, decode error, and bridge unavailable")
    func cliHandlerFailOpenPathsAlwaysWriteEmptyJSON() {
        // 1. OPEN_ISLAND_SKIP_HOOKS=1
        var skipInputRead = false
        var skipForwarded = false
        let skipResult = AntigravityHookCLIHandler.run(
            inputProvider: {
                skipInputRead = true
                return Data()
            },
            environment: ["OPEN_ISLAND_SKIP_HOOKS": "1"]
        ) { _, _ in
            skipForwarded = true
        }
        #expect(skipInputRead == false)
        #expect(skipForwarded == false)
        #expect(skipResult.stdout == Data("{}\n".utf8))

        // 2. Empty stdin
        var emptyForwarded = false
        let emptyResult = AntigravityHookCLIHandler.run(
            inputProvider: { Data() },
            environment: [:]
        ) { _, _ in
            emptyForwarded = true
        }
        #expect(emptyForwarded == false)
        #expect(emptyResult.stdout == Data("{}\n".utf8))

        // 3. Decode failure
        var decodeForwarded = false
        let decodeResult = AntigravityHookCLIHandler.run(
            inputProvider: { Data("{bad-json".utf8) },
            environment: [:]
        ) { _, _ in
            decodeForwarded = true
        }
        #expect(decodeForwarded == false)
        #expect(decodeResult.stdout == Data("{}\n".utf8))
        #expect(decodeResult.stderrMessage != nil)

        // 4. Bridge unavailable (unreachable socket)
        let unreachableSocket = BridgeSocketLocation.uniqueTestURL()
        let client = BridgeCommandClient(socketURL: unreachableSocket)
        let validJSON = """
        {
          "hookEventName": "SessionStart",
          "conversationId": "conv-offline",
          "cwd": "/tmp/demo-project"
        }
        """
        let offlineResult = AntigravityHookCLIHandler.run(
            inputProvider: { Data(validJSON.utf8) },
            environment: [:],
            runtimeContextTransform: { payload, _ in payload }
        ) { payload, timeout in
            _ = try client.send(.processAntigravityHook(payload), timeout: timeout)
        }
        #expect(offlineResult.stdout == Data("{}\n".utf8))
        #expect(offlineResult.stderrMessage?.contains("bridge unavailable") == true)
    }
}

private func makeTempDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("open-island-antigravity-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func nextMatchingAntigravityEvent(
    from iterator: inout AsyncThrowingStream<AgentEvent, Error>.AsyncIterator,
    maxEvents: Int,
    match: (AgentEvent) -> Bool
) async throws -> AgentEvent {
    for _ in 0..<maxEvents {
        guard let event = try await iterator.next() else {
            break
        }
        if match(event) {
            return event
        }
    }
    Issue.record("Timed out waiting for matching Antigravity bridge event")
    throw CancellationError()
}

private func nextCompletedEvent(
    for sessionID: String,
    from iterator: inout AsyncThrowingStream<AgentEvent, Error>.AsyncIterator
) async throws -> SessionCompleted {
    let event = try await nextMatchingAntigravityEvent(from: &iterator, maxEvents: 12) { event in
        if case let .sessionCompleted(payload) = event, payload.sessionID == sessionID {
            return true
        }
        return false
    }
    guard case let .sessionCompleted(payload) = event else {
        throw CancellationError()
    }
    return payload
}
