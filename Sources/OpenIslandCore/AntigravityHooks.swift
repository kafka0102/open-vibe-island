import Foundation

/// Google Antigravity CLI (`agy`) hook event names.
///
/// Antigravity registers hooks with PascalCase names (`SessionStart`) and may
/// emit either PascalCase or snake_case/lowercase names on stdin. Decoding
/// normalizes both forms.
public enum AntigravityHookEventName: String, Codable, Sendable, CaseIterable {
    case sessionStart = "SessionStart"
    case preInvocation = "PreInvocation"
    case postInvocation = "PostInvocation"
    case preToolUse = "PreToolUse"
    case postToolUse = "PostToolUse"
    case stop = "Stop"

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        try self.init(rawName: raw)
    }

    init(rawName: String) throws {
        if let exact = Self(rawValue: rawName) {
            self = exact
            return
        }

        let normalized = rawName
            .replacingOccurrences(of: "_", with: "")
            .lowercased()

        switch normalized {
        case "sessionstart": self = .sessionStart
        case "preinvocation": self = .preInvocation
        case "postinvocation": self = .postInvocation
        case "pretooluse": self = .preToolUse
        case "posttooluse": self = .postToolUse
        case "stop": self = .stop
        default:
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "Unknown Antigravity hook event name: \(rawName)")
            )
        }
    }
}

public struct AntigravityToolCall: Equatable, Codable, Sendable {
    public var id: String?
    public var name: String?
    public var args: CodexHookJSONValue?

    public init(
        id: String? = nil,
        name: String? = nil,
        args: CodexHookJSONValue? = nil
    ) {
        self.id = id
        self.name = name
        self.args = args
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case args
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AntigravityHookJSONKey.self)
        id = try container.firstString("id")
        name = try container.firstString("name")
        args = try container.firstJSON("args")
    }
}

public struct AntigravityHookPayload: Equatable, Codable, Sendable {
    public var cwd: String
    public var hookEventName: AntigravityHookEventName
    public var sessionID: String
    public var workspacePaths: [String]
    public var transcriptPath: String?
    public var artifactDirectoryPath: String?
    public var modelName: String?
    public var lastUserInput: String?
    public var toolCall: AntigravityToolCall?
    public var stepIdx: Int?
    public var invocationNum: Int?
    public var initialNumSteps: Int?
    public var executionNum: Int?
    public var terminationReason: String?
    public var error: String?
    public var fullyIdle: Bool?
    public var continuationActive: Bool?
    public var lastAssistantMessage: String?
    public var terminalApp: String?
    public var terminalSessionID: String?
    public var terminalTTY: String?
    public var terminalTitle: String?

    private enum CodingKeys: String, CodingKey {
        case cwd
        case hookEventName
        case sessionID = "conversationId"
        case workspacePaths
        case transcriptPath
        case artifactDirectoryPath
        case modelName
        case lastUserInput
        case toolCall
        case stepIdx
        case invocationNum
        case initialNumSteps
        case executionNum
        case terminationReason
        case error
        case fullyIdle
        case continuationActive
        case lastAssistantMessage
        case terminalApp
        case terminalSessionID
        case terminalTTY
        case terminalTitle
    }

    public init(
        cwd: String,
        hookEventName: AntigravityHookEventName,
        sessionID: String,
        workspacePaths: [String] = [],
        transcriptPath: String? = nil,
        artifactDirectoryPath: String? = nil,
        modelName: String? = nil,
        lastUserInput: String? = nil,
        toolCall: AntigravityToolCall? = nil,
        stepIdx: Int? = nil,
        invocationNum: Int? = nil,
        initialNumSteps: Int? = nil,
        executionNum: Int? = nil,
        terminationReason: String? = nil,
        error: String? = nil,
        fullyIdle: Bool? = nil,
        continuationActive: Bool? = nil,
        lastAssistantMessage: String? = nil,
        terminalApp: String? = nil,
        terminalSessionID: String? = nil,
        terminalTTY: String? = nil,
        terminalTitle: String? = nil
    ) {
        self.cwd = cwd
        self.hookEventName = hookEventName
        self.sessionID = sessionID
        self.workspacePaths = workspacePaths
        self.transcriptPath = transcriptPath
        self.artifactDirectoryPath = artifactDirectoryPath
        self.modelName = modelName
        self.lastUserInput = lastUserInput
        self.toolCall = toolCall
        self.stepIdx = stepIdx
        self.invocationNum = invocationNum
        self.initialNumSteps = initialNumSteps
        self.executionNum = executionNum
        self.terminationReason = terminationReason
        self.error = error
        self.fullyIdle = fullyIdle
        self.continuationActive = continuationActive
        self.lastAssistantMessage = lastAssistantMessage
        self.terminalApp = terminalApp
        self.terminalSessionID = terminalSessionID
        self.terminalTTY = terminalTTY
        self.terminalTitle = terminalTitle
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AntigravityHookJSONKey.self)
        guard let eventName = try container.firstString("hookEventName", "hook_event_name") else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Missing Antigravity hookEventName")
            )
        }
        hookEventName = try AntigravityHookEventName(rawName: eventName)

        guard let conversationID = try container.firstString("conversationId", "conversation_id") else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Missing Antigravity conversationId")
            )
        }
        sessionID = conversationID

        let decodedWorkspacePaths = try container.firstStringArray("workspacePaths", "workspace_paths") ?? []
        workspacePaths = decodedWorkspacePaths

        let decodedCWD = try container.firstString("cwd")
        let fallbackWorkspace = decodedWorkspacePaths.first {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        cwd = decodedCWD ?? fallbackWorkspace ?? ""

        transcriptPath = try container.firstString("transcriptPath", "transcript_path")
        artifactDirectoryPath = try container.firstString("artifactDirectoryPath", "artifact_directory_path")
        modelName = try container.firstString("modelName", "model_name")
        lastUserInput = try container.firstString("lastUserInput", "last_user_input")
        toolCall = try container.firstToolCall("toolCall", "tool_call")
        stepIdx = try container.firstInt("stepIdx", "step_idx")
        invocationNum = try container.firstInt("invocationNum", "invocation_num")
        initialNumSteps = try container.firstInt("initialNumSteps", "initial_num_steps")
        executionNum = try container.firstInt("executionNum", "execution_num")
        terminationReason = try container.firstString("terminationReason", "termination_reason")
        error = try container.firstString("error")
        fullyIdle = try container.firstBool("fullyIdle", "fully_idle")
        continuationActive = try container.firstBool("continuationActive", "continuation_active")
        lastAssistantMessage = try container.firstString("lastAssistantMessage", "last_assistant_message")
        terminalApp = try container.firstString("terminalApp", "terminal_app")
        terminalSessionID = try container.firstString("terminalSessionID", "terminalSessionId", "terminal_session_id")
        terminalTTY = try container.firstString("terminalTTY", "terminalTty", "terminal_tty")
        terminalTitle = try container.firstString("terminalTitle", "terminal_title")
    }
}

public struct AntigravitySessionMetadata: Equatable, Codable, Sendable {
    public var transcriptPath: String?
    public var modelName: String?
    public var initialUserPrompt: String?
    public var lastUserPrompt: String?
    public var lastAssistantMessage: String?
    public var currentTool: String?
    public var currentToolInputPreview: String?

    public init(
        transcriptPath: String? = nil,
        modelName: String? = nil,
        initialUserPrompt: String? = nil,
        lastUserPrompt: String? = nil,
        lastAssistantMessage: String? = nil,
        currentTool: String? = nil,
        currentToolInputPreview: String? = nil
    ) {
        self.transcriptPath = transcriptPath
        self.modelName = modelName
        self.initialUserPrompt = initialUserPrompt
        self.lastUserPrompt = lastUserPrompt
        self.lastAssistantMessage = lastAssistantMessage
        self.currentTool = currentTool
        self.currentToolInputPreview = currentToolInputPreview
    }

    public var isEmpty: Bool {
        transcriptPath == nil
            && modelName == nil
            && initialUserPrompt == nil
            && lastUserPrompt == nil
            && lastAssistantMessage == nil
            && currentTool == nil
            && currentToolInputPreview == nil
    }
}

public enum AntigravityHookOutputEncoder {
    public static func standardOutput() -> Data {
        Data("{}\n".utf8)
    }
}

public struct AntigravityHookCLIResult: Equatable, Sendable {
    public var stdout: Data
    public var stderrMessage: String?

    public init(stdout: Data, stderrMessage: String? = nil) {
        self.stdout = stdout
        self.stderrMessage = stderrMessage
    }
}

public enum AntigravityHookCLIHandler {
    /// Client timeout slightly under the managed hook timeout (45s) so the
    /// hook exits fail-open before Antigravity kills it.
    public static let bridgeTimeout: TimeInterval = 40

    public static func run(
        inputProvider: () -> Data,
        environment: [String: String],
        runtimeContextTransform: (AntigravityHookPayload, [String: String]) -> AntigravityHookPayload = {
            $0.withRuntimeContext(environment: $1)
        },
        forward: (AntigravityHookPayload, TimeInterval) throws -> Void
    ) -> AntigravityHookCLIResult {
        let output = AntigravityHookOutputEncoder.standardOutput()

        if HookSkipConfiguration.shouldSkipHooks(environment: environment) {
            return AntigravityHookCLIResult(stdout: output)
        }

        let input = inputProvider()
        guard !input.isEmpty else {
            return AntigravityHookCLIResult(stdout: output)
        }

        let decodedPayload: AntigravityHookPayload
        do {
            decodedPayload = try JSONDecoder().decode(AntigravityHookPayload.self, from: input)
        } catch {
            return AntigravityHookCLIResult(
                stdout: output,
                stderrMessage: "hook failed: \(error)"
            )
        }

        guard decodedPayload.isCLISurface else {
            return AntigravityHookCLIResult(stdout: output)
        }

        let payload = runtimeContextTransform(decodedPayload, environment)
            .withResolvedAssistantReplyIfNeeded()

        do {
            try forward(payload, bridgeTimeout)
        } catch {
            return AntigravityHookCLIResult(
                stdout: output,
                stderrMessage: "bridge unavailable for antigravity hook (\(payload.hookEventName.rawValue))"
            )
        }

        return AntigravityHookCLIResult(stdout: output)
    }
}

public enum AntigravityTranscriptReader {
    public static let maxTailBytes = 256 * 1024

    /// Reads up to the trailing `maxBytes` (default 256 KB) of an Antigravity
    /// `transcript.jsonl` file and returns the trimmed `content` of the latest
    /// current-turn `PLANNER_RESPONSE` entry. Stops if a `USER_INPUT` boundary
    /// is encountered before finding a non-empty `PLANNER_RESPONSE`.
    public static func latestAssistantReply(at path: String, maxBytes: Int = maxTailBytes) -> String? {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty, maxBytes > 0 else {
            return nil
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: trimmedPath, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return nil
        }

        guard let handle = FileHandle(forReadingAtPath: trimmedPath) else {
            return nil
        }
        defer { try? handle.close() }

        let data: Data
        let offset: UInt64
        do {
            let fileSize = try handle.seekToEnd()
            guard fileSize > 0 else {
                return nil
            }
            let tailLimit = UInt64(maxBytes)
            offset = fileSize > tailLimit ? (fileSize - tailLimit) : 0
            try handle.seek(toOffset: offset)
            guard let readData = try handle.readToEnd(), !readData.isEmpty else {
                return nil
            }
            data = readData
        } catch {
            return nil
        }

        let newline = UInt8(ascii: "\n")
        let sliceToInspect: Data.SubSequence
        if offset > 0 {
            guard let firstNewline = data.firstIndex(of: newline) else {
                return nil
            }
            let nextIndex = data.index(after: firstNewline)
            guard nextIndex < data.endIndex else {
                return nil
            }
            sliceToInspect = data[nextIndex...]
        } else {
            sliceToInspect = data[...]
        }

        let lines = sliceToInspect.split(separator: newline, omittingEmptySubsequences: true)
        for line in lines.reversed() {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let type = entry["type"] as? String else {
                continue
            }

            if type == "USER_INPUT" {
                return nil
            }

            if type == "PLANNER_RESPONSE",
               let content = entry["content"] as? String {
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }

        return nil
    }

    public static let maxHeadBytes = 64 * 1024

    /// Inspects the first non-empty JSONL line of an Antigravity transcript to
    /// detect subagent conversations spawned via `invoke_subagent`.
    ///
    /// Main user conversations start with `type == "USER_INPUT"`, whereas
    /// subagent conversations start with `type == "SYSTEM_MESSAGE"` carrying a
    /// `[Message] ... sender=<parent-id>` header.
    public static func isSubagentTranscript(at path: String, maxHeadBytes: Int = maxHeadBytes) -> Bool {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty, maxHeadBytes > 0 else {
            return false
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: trimmedPath, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return false
        }

        guard let handle = FileHandle(forReadingAtPath: trimmedPath) else {
            return false
        }
        defer { try? handle.close() }

        guard let data = try? handle.read(upToCount: maxHeadBytes), !data.isEmpty else {
            return false
        }

        let newline = UInt8(ascii: "\n")
        let carriageReturn = UInt8(ascii: "\r")
        guard let start = data.firstIndex(where: { $0 != newline && $0 != carriageReturn }) else {
            return false
        }
        let lineEnd = data[start...].firstIndex(of: newline) ?? data.endIndex
        let firstLine = data[start..<lineEnd]

        if let entry = try? JSONSerialization.jsonObject(with: Data(firstLine)) as? [String: Any] {
            guard let type = entry["type"] as? String, type == "SYSTEM_MESSAGE",
                  let content = entry["content"] as? String else {
                return false
            }
            return content.contains("[Message]") && content.contains("sender=")
        }

        // If line 1 exceeded `maxHeadBytes` and got truncated before `\n`, check
        // the decoded prefix for the subagent SYSTEM_MESSAGE signature.
        guard data.count == maxHeadBytes else {
            return false
        }
        let prefix = String(decoding: firstLine, as: UTF8.self)
        let isSystemMessage = prefix.contains("\"type\":\"SYSTEM_MESSAGE\"")
            || prefix.contains("\"type\": \"SYSTEM_MESSAGE\"")
        let isUserInput = prefix.contains("\"type\":\"USER_INPUT\"")
            || prefix.contains("\"type\": \"USER_INPUT\"")
        return isSystemMessage
            && !isUserInput
            && prefix.contains("[Message]")
            && prefix.contains("sender=")
    }
}

public extension AntigravityHookPayload {
    /// True when the hook payload originates from the `agy` CLI surface (or a
    /// custom/unspecified transcript path). Rejects Antigravity 2.0 desktop
    /// (`.../antigravity/...`) and Antigravity IDE (`.../antigravity-ide/...`).
    var isCLISurface: Bool {
        guard let raw = transcriptPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return true
        }

        let normalized = raw.lowercased()
        if normalized.contains("/antigravity-cli/") {
            return true
        }
        if normalized.contains("/antigravity/") || normalized.contains("/antigravity-ide/") {
            return false
        }
        return true
    }

    var primaryWorkspacePath: String? {
        let trimmedCWD = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCWD.isEmpty {
            return trimmedCWD
        }
        return workspacePaths.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var workspaceName: String {
        WorkspaceNameResolver.workspaceName(for: primaryWorkspacePath ?? "")
    }

    var sessionTitle: String {
        "Antigravity · \(workspaceName)"
    }

    var toolName: String? {
        guard let raw = toolCall?.name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    var toolInputPreview: String? {
        guard let args = toolCall?.args else {
            return nil
        }

        if case let .object(obj) = args {
            let keyPriority = [
                "CommandLine", "command", "Path", "file_path", "target_file",
                "Query", "query", "pattern", "prompt", "description", "url",
            ]
            for key in keyPriority {
                if case let .string(val)? = obj[key],
                   let preview = clipped(val) {
                    return preview
                }
            }
        }

        return clipped(stringValue(for: args))
    }

    var promptPreview: String? {
        clipped(lastUserInput)
    }

    var lastAssistantMessagePreview: String? {
        clipped(lastAssistantMessage)
    }

    var isUserCancelledStop: Bool {
        guard hookEventName == .stop else { return false }
        return normalizedTerminationReason == "USER_CANCELED"
    }

    /// True when a normal `Stop` (`NO_TOOL_CALL` or omitted reason) fires while
    /// subagents or background tasks are still running (`fullyIdle == false`).
    ///
    /// Explicit/abnormal stops (`USER_CANCELED`, `ERROR`, runtime limits) still
    /// settle the turn, and omitted `fullyIdle` (`nil`) defaults to completed for
    /// backward compatibility.
    var isNonIdleIntermediateStop: Bool {
        guard hookEventName == .stop, fullyIdle == false else {
            return false
        }
        switch normalizedTerminationReason {
        case nil, "NO_TOOL_CALL":
            return true
        default:
            return false
        }
    }

    /// True when this hook payload belongs to an Antigravity subagent
    /// conversation rather than a top-level user conversation.
    ///
    /// Short-circuits with no disk I/O whenever `lastUserInput` is present.
    func isSubagentConversation(resolvedTranscriptPath: String? = nil) -> Bool {
        guard lastUserInput == nil else {
            return false
        }
        guard let path = trimmedNonEmpty(resolvedTranscriptPath ?? transcriptPath) else {
            return false
        }
        return AntigravityTranscriptReader.isSubagentTranscript(at: path)
    }

    var shouldClearCurrentTool: Bool {
        switch hookEventName {
        case .preInvocation, .postToolUse, .stop:
            return true
        case .sessionStart, .preToolUse, .postInvocation:
            return false
        }
    }

    var defaultJumpTarget: JumpTarget {
        JumpTarget(
            terminalApp: terminalApp ?? "Terminal",
            workspaceName: workspaceName,
            paneTitle: terminalTitle ?? "Antigravity \(sessionID.prefix(8))",
            workingDirectory: primaryWorkspacePath,
            terminalSessionID: terminalSessionID,
            terminalTTY: terminalTTY
        )
    }

    var defaultAntigravityMetadata: AntigravitySessionMetadata {
        AntigravitySessionMetadata(
            transcriptPath: trimmedNonEmpty(transcriptPath),
            modelName: trimmedNonEmpty(modelName),
            initialUserPrompt: preservedBody(lastUserInput, limit: 4_000),
            lastUserPrompt: preservedBody(lastUserInput, limit: 4_000),
            lastAssistantMessage: preservedBody(lastAssistantMessage, limit: 8_000),
            currentTool: shouldClearCurrentTool ? nil : toolName,
            currentToolInputPreview: shouldClearCurrentTool ? nil : toolInputPreview
        )
    }

    var implicitSummary: String {
        switch hookEventName {
        case .sessionStart:
            return "Started Antigravity session in \(workspaceName)."
        case .preInvocation:
            return promptPreview.map { "Prompt: \($0)" }
                ?? "Antigravity is thinking in \(workspaceName)."
        case .preToolUse:
            return "Antigravity is running \(toolName ?? "a tool") in \(workspaceName)."
        case .postToolUse:
            if let errorText = clipped(error) {
                return "Antigravity tool failed: \(errorText)"
            }
            return "Antigravity finished \(toolName ?? "a tool") in \(workspaceName)."
        case .postInvocation:
            return "Antigravity finished tool step in \(workspaceName)."
        case .stop:
            return stopSummary
        }
    }

    func withResolvedAssistantReplyIfNeeded() -> AntigravityHookPayload {
        guard hookEventName == .stop else {
            return self
        }
        if let existing = lastAssistantMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty {
            return self
        }
        guard let transcriptPath = trimmedNonEmpty(transcriptPath),
              let reply = AntigravityTranscriptReader.latestAssistantReply(at: transcriptPath) else {
            return self
        }
        var updated = self
        updated.lastAssistantMessage = reply
        return updated
    }

    func withRuntimeContext(environment: [String: String]) -> AntigravityHookPayload {
        withRuntimeContext(
            environment: environment,
            currentTTYProvider: { currentTTY() },
            terminalLocatorProvider: { terminalLocator(for: $0) }
        )
    }

    func withRuntimeContext(
        environment: [String: String],
        currentTTYProvider: () -> String?,
        terminalLocatorProvider: (String) -> (sessionID: String?, tty: String?, title: String?)
    ) -> AntigravityHookPayload {
        var payload = self

        if payload.cwd.isEmpty, let fallback = payload.primaryWorkspacePath {
            payload.cwd = fallback
        }

        if payload.terminalApp == nil {
            payload.terminalApp = inferTerminalApp(from: environment)
        }

        if isCmuxTerminalApp(payload.terminalApp), payload.terminalSessionID == nil {
            payload.terminalSessionID = environment["CMUX_SURFACE_ID"]
        }

        if isZellijTerminalApp(payload.terminalApp), payload.terminalSessionID == nil {
            let paneID = environment["ZELLIJ_PANE_ID"] ?? ""
            let sessionName = environment["ZELLIJ_SESSION_NAME"] ?? ""
            if !paneID.isEmpty {
                payload.terminalSessionID = "\(paneID):\(sessionName)"
            }
        }

        if payload.terminalTTY == nil {
            payload.terminalTTY = currentTTYProvider()
        }

        let useLocator: Bool
        if isCmuxTerminalApp(payload.terminalApp) || isZellijTerminalApp(payload.terminalApp) {
            useLocator = false
        } else if let terminalApp = payload.terminalApp, isGhosttyTerminalApp(terminalApp) {
            switch payload.hookEventName {
            case .sessionStart, .preInvocation:
                useLocator = true
            default:
                payload.terminalSessionID = nil
                payload.terminalTitle = nil
                useLocator = false
            }
        } else {
            useLocator = shouldUseFocusedTerminalLocator(for: payload.terminalApp ?? "")
        }

        if useLocator, let terminalApp = payload.terminalApp {
            let locator = terminalLocatorProvider(terminalApp)
            if payload.terminalSessionID == nil {
                payload.terminalSessionID = locator.sessionID
            }
            if payload.terminalTTY == nil {
                payload.terminalTTY = locator.tty
            }
            if payload.terminalTitle == nil {
                payload.terminalTitle = locator.title
            }
        }

        return payload
    }

    private var normalizedTerminationReason: String? {
        trimmedNonEmpty(terminationReason)?.uppercased()
    }

    private var stopSummary: String {
        switch normalizedTerminationReason {
        case nil, "NO_TOOL_CALL":
            if isNonIdleIntermediateStop {
                return lastAssistantMessagePreview
                    ?? "Antigravity is waiting on background tasks in \(workspaceName)."
            }
            return lastAssistantMessagePreview
                ?? "Antigravity completed a turn in \(workspaceName)."
        case "USER_CANCELED":
            return lastAssistantMessagePreview
                ?? "Antigravity turn cancelled in \(workspaceName)."
        case "ERROR":
            if let errorText = clipped(error) {
                return "Antigravity turn failed: \(errorText)"
            }
            return lastAssistantMessagePreview
                ?? "Antigravity failed to finish a turn in \(workspaceName)."
        case "MAX_INVOCATIONS":
            return lastAssistantMessagePreview
                ?? "Antigravity turn stopped: max invocations reached in \(workspaceName)."
        case "MAX_FORCED_INVOCATIONS":
            return lastAssistantMessagePreview
                ?? "Antigravity turn stopped: max forced invocations reached in \(workspaceName)."
        case "MAX_TOKEN_BUDGET_EXCEEDED":
            return lastAssistantMessagePreview
                ?? "Antigravity turn stopped: token budget exceeded in \(workspaceName)."
        case "TERMINAL_STEP_TYPE":
            return lastAssistantMessagePreview
                ?? "Antigravity turn stopped: terminal step reached in \(workspaceName)."
        case "TERMINAL_CUSTOM_HOOK":
            return lastAssistantMessagePreview
                ?? "Antigravity turn stopped: custom hook halted turn in \(workspaceName)."
        case "INJECTED_RESPONSE":
            return lastAssistantMessagePreview
                ?? "Antigravity turn stopped: injected response in \(workspaceName)."
        default:
            return lastAssistantMessagePreview
                ?? "Antigravity completed a turn in \(workspaceName)."
        }
    }

    private static let noLocatorTerminalApps: Set<String> = [
        "cmux", "kaku", "wezterm", "zellij",
        "vs code", "vs code insiders", "cursor", "windsurf", "trae",
        "intellij idea", "webstorm", "pycharm", "goland", "clion",
        "rubymine", "phpstorm", "rider", "rustrover",
    ]

    private func trimmedNonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func clipped(_ value: String?, limit: Int = 110) -> String? {
        guard let value else { return nil }

        let collapsed = value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")

        guard !collapsed.isEmpty else { return nil }
        guard collapsed.count > limit else { return collapsed }

        let endIndex = collapsed.index(collapsed.startIndex, offsetBy: limit - 1)
        return "\(collapsed[..<endIndex])…"
    }

    private func preservedBody(_ value: String?, limit: Int) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count > limit else { return trimmed }
        let endIndex = trimmed.index(trimmed.startIndex, offsetBy: limit - 1)
        return "\(trimmed[..<endIndex])…"
    }

    private func stringValue(for value: CodexHookJSONValue?) -> String? {
        guard let value else { return nil }
        switch value {
        case let .string(text): return text
        case let .number(number): return String(number)
        case let .boolean(flag): return flag ? "true" : "false"
        case .null: return "null"
        case let .array(items):
            return "[\(items.compactMap { stringValue(for: $0) }.joined(separator: ", "))]"
        case let .object(object):
            let rendered = object.keys.sorted().map { key in
                "\(key): \(stringValue(for: object[key]) ?? "null")"
            }.joined(separator: ", ")
            return "{\(rendered)}"
        }
    }

    private func shouldUseFocusedTerminalLocator(for terminalApp: String) -> Bool {
        let lower = terminalApp.lowercased()
        if lower.contains("ghostty") || lower.contains("jetbrains") {
            return false
        }
        return !Self.noLocatorTerminalApps.contains(lower)
    }

    private func isGhosttyTerminalApp(_ terminalApp: String?) -> Bool {
        terminalApp?.lowercased().contains("ghostty") == true
    }

    private func isCmuxTerminalApp(_ terminalApp: String?) -> Bool {
        terminalApp?.lowercased() == "cmux"
    }

    private func isZellijTerminalApp(_ terminalApp: String?) -> Bool {
        terminalApp?.lowercased() == "zellij"
    }

    private func inferTerminalApp(from environment: [String: String]) -> String? {
        if environment["CMUX_WORKSPACE_ID"] != nil || environment["CMUX_SOCKET_PATH"] != nil {
            return "cmux"
        }
        if environment["ZELLIJ"] != nil {
            return "Zellij"
        }

        if let termProgram = environment["TERM_PROGRAM"]?.lowercased(), !termProgram.isEmpty {
            switch termProgram {
            case "apple_terminal": return "Terminal"
            case "iterm.app", "iterm2": return "iTerm"
            case let value where value.contains("warp"): return "Warp"
            case let value where value.contains("ghostty"): return "Ghostty"
            case "kaku": return "Kaku"
            case "wezterm": return "WezTerm"
            case "vscode":
                if environment["CURSOR_TRACE_ID"] != nil { return "Cursor" }
                return "VS Code"
            case "vscode-insiders": return "VS Code Insiders"
            case "windsurf": return "Windsurf"
            case "trae": return "Trae"
            default: break
            }
        }

        if environment["ITERM_SESSION_ID"] != nil || environment["LC_TERMINAL"] == "iTerm2" {
            return "iTerm"
        }
        if environment["WARP_IS_LOCAL_SHELL_SESSION"] != nil {
            return "Warp"
        }
        if environment["GHOSTTY_RESOURCES_DIR"] != nil {
            return "Ghostty"
        }

        if let terminalEmulator = environment["TERMINAL_EMULATOR"]?.lowercased(),
           terminalEmulator.contains("jetbrains") {
            if let bundleID = environment["__CFBundleIdentifier"]?.lowercased() {
                if bundleID.contains("webstorm") { return "WebStorm" }
                if bundleID.contains("pycharm") { return "PyCharm" }
                if bundleID.contains("goland") { return "GoLand" }
                if bundleID.contains("clion") { return "CLion" }
                if bundleID.contains("rubymine") { return "RubyMine" }
                if bundleID.contains("phpstorm") { return "PhpStorm" }
                if bundleID.contains("rider") { return "Rider" }
                if bundleID.contains("rustrover") { return "RustRover" }
                if bundleID.contains("intellij") { return "IntelliJ IDEA" }
            }
            return "IntelliJ IDEA"
        }

        return nil
    }

    private func currentTTY() -> String? {
        if let tty = commandOutput(executablePath: "/usr/bin/tty", arguments: []),
           !tty.contains("not a tty") {
            return tty
        }
        return parentProcessTTY()
    }

    private func parentProcessTTY() -> String? {
        let ppid = getppid()
        guard let raw = commandOutput(executablePath: "/bin/ps", arguments: ["-p", "\(ppid)", "-o", "tty="]) else {
            return nil
        }

        let tty = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tty.isEmpty, tty != "??", tty != "-" else {
            return nil
        }

        return tty.hasPrefix("/dev/") ? tty : "/dev/\(tty)"
    }

    private func terminalLocator(for terminalApp: String) -> (sessionID: String?, tty: String?, title: String?) {
        let normalized = terminalApp.lowercased()

        if normalized.contains("iterm") {
            let values = osascriptValues(script: """
            tell application "iTerm"
                if not (it is running) then return ""
                tell current session of current window
                    return (id as text) & (ASCII character 31) & (tty as text) & (ASCII character 31) & (name as text)
                end tell
            end tell
            """)
            return (sessionID: values[safe: 0], tty: values[safe: 1], title: values[safe: 2])
        }

        if normalized == "cmux" {
            return (sessionID: nil, tty: nil, title: nil)
        }

        if normalized.contains("ghostty") {
            let values = osascriptValues(script: """
            tell application "Ghostty"
                if not (it is running) then return ""
                tell focused terminal of selected tab of front window
                    return (id as text) & (ASCII character 31) & (working directory as text) & (ASCII character 31) & (name as text)
                end tell
            end tell
            """)
            return (sessionID: values[safe: 0], tty: nil, title: values[safe: 2])
        }

        if normalized.contains("terminal") {
            let values = osascriptValues(script: """
            tell application "Terminal"
                if not (it is running) then return ""
                tell selected tab of front window
                    return (tty as text) & (ASCII character 31) & (custom title as text)
                end tell
            end tell
            """)
            return (sessionID: nil, tty: values[safe: 0], title: values[safe: 1])
        }

        return (nil, nil, nil)
    }

    private func osascriptValues(script: String) -> [String] {
        guard let raw = commandOutput(executablePath: "/usr/bin/osascript", arguments: ["-e", script]) else {
            return []
        }

        let separator = String(UnicodeScalar(31)!)
        return raw
            .components(separatedBy: separator)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func commandOutput(executablePath: String, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        guard process.terminationStatus == 0 else {
            return nil
        }

        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !output.isEmpty else {
            return nil
        }

        return output
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private struct AntigravityHookJSONKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init(_ string: String) {
        stringValue = string
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        nil
    }
}

private extension KeyedDecodingContainer where K == AntigravityHookJSONKey {
    func firstString(_ keys: String...) throws -> String? {
        for key in keys {
            if let value = try decodeIfPresent(String.self, forKey: AntigravityHookJSONKey(key)),
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }
        return nil
    }

    func firstStringArray(_ keys: String...) throws -> [String]? {
        for key in keys {
            if let value = try decodeIfPresent([String].self, forKey: AntigravityHookJSONKey(key)) {
                return value
            }
        }
        return nil
    }

    func firstInt(_ keys: String...) throws -> Int? {
        for key in keys {
            if let value = try decodeIfPresent(Int.self, forKey: AntigravityHookJSONKey(key)) {
                return value
            }
        }
        return nil
    }

    func firstBool(_ keys: String...) throws -> Bool? {
        for key in keys {
            if let value = try decodeIfPresent(Bool.self, forKey: AntigravityHookJSONKey(key)) {
                return value
            }
        }
        return nil
    }

    func firstJSON(_ keys: String...) throws -> CodexHookJSONValue? {
        for key in keys {
            if let value = try decodeIfPresent(CodexHookJSONValue.self, forKey: AntigravityHookJSONKey(key)) {
                return value
            }
        }
        return nil
    }

    func firstToolCall(_ keys: String...) throws -> AntigravityToolCall? {
        for key in keys {
            if let value = try decodeIfPresent(AntigravityToolCall.self, forKey: AntigravityHookJSONKey(key)) {
                return value
            }
        }
        return nil
    }
}
