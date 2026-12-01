import Foundation
import Testing
@testable import OpenIslandCore

struct CodexUsageTests {
    @Test
    func codexUsageLoaderParsesLastTokenCountRateLimits() throws {
        let rootURL = temporaryRootURL(named: "codex-usage")
        let rolloutURL = rootURL
            .appendingPathComponent("2026/04/03", isDirectory: true)
            .appendingPathComponent("rollout-latest.jsonl")

        defer {
            try? FileManager.default.removeItem(at: rootURL)
        }

        try writeRollout(
            [
                rolloutLine(
                    timestamp: "2026-04-03T01:49:35.000Z",
                    type: "event_msg",
                    payload: [
                        "type": "token_count",
                        "info": [
                            "total_token_usage": [
                                "total_tokens": 999_999,
                            ],
                        ],
                        "rate_limits": [
                            "limit_id": "codex",
                            "plan_type": "pro",
                            "primary": [
                                "used_percent": 12.0,
                                "window_minutes": 300,
                                "resets_at": 1_775_158_295,
                            ],
                            "secondary": [
                                "used_percent": 24.0,
                                "window_minutes": 10_080,
                                "resets_at": 1_775_635_184,
                            ],
                        ],
                    ]
                ),
                rolloutLine(
                    timestamp: "2026-04-03T01:50:35.000Z",
                    type: "event_msg",
                    payload: [
                        "type": "token_count",
                        "info": [
                            "total_token_usage": [
                                "total_tokens": 1_234_567,
                            ],
                        ],
                        "rate_limits": [
                            "limit_id": "codex",
                            "plan_type": "pro",
                            "primary": [
                                "used_percent": 13.0,
                                "window_minutes": 300,
                                "resets_at": 1_775_158_295,
                            ],
                            "secondary": [
                                "used_percent": 25.0,
                                "window_minutes": 10_080,
                                "resets_at": 1_775_635_184,
                            ],
                        ],
                    ]
                ),
            ],
            to: rolloutURL
        )
        try setModificationDate(
            Date(timeIntervalSince1970: 2_000),
            for: rolloutURL
        )

        let snapshot = try CodexUsageLoader.load(fromRootURL: rootURL)

        #expect(resolvedPath(snapshot?.sourceFilePath) == rolloutURL.resolvingSymlinksInPath().path)
        #expect(snapshot?.limitID == "codex")
        #expect(snapshot?.planType == "pro")
        #expect(snapshot?.windows.map(\.label) == ["5h", "7d"])
        #expect(snapshot?.windows.map(\.roundedUsedPercentage) == [13, 25])
        #expect(snapshot?.windows.first?.leftPercentage == 87)
        #expect(snapshot?.windows.first?.resetsAt == Date(timeIntervalSince1970: 1_775_158_295))
        #expect(snapshot?.capturedAt == isoDate("2026-04-03T01:50:35.000Z"))
    }

    @Test
    func codexUsageLoaderFallsBackWhenNewestRolloutHasNoRateLimits() throws {
        let rootURL = temporaryRootURL(named: "codex-usage-fallback")
        let oldRolloutURL = rootURL
            .appendingPathComponent("2026/04/02", isDirectory: true)
            .appendingPathComponent("rollout-has-rate-limits.jsonl")
        let newRolloutURL = rootURL
            .appendingPathComponent("2026/04/03", isDirectory: true)
            .appendingPathComponent("rollout-no-rate-limits.jsonl")

        defer {
            try? FileManager.default.removeItem(at: rootURL)
        }

        try writeRollout(
            [
                rolloutLine(
                    timestamp: "2026-04-02T17:54:17.621Z",
                    type: "event_msg",
                    payload: [
                        "type": "token_count",
                        "rate_limits": [
                            "limit_id": "codex",
                            "plan_type": "pro",
                            "primary": [
                                "used_percent": 13.0,
                                "window_minutes": 300,
                                "resets_at": 1_775_158_295,
                            ],
                        ],
                    ]
                ),
            ],
            to: oldRolloutURL
        )
        try writeRollout(
            [
                rolloutLine(
                    timestamp: "2026-04-03T03:00:00.000Z",
                    type: "event_msg",
                    payload: [
                        "type": "user_message",
                        "message": "Start a fresh session.",
                    ]
                ),
            ],
            to: newRolloutURL
        )

        try setModificationDate(Date(timeIntervalSince1970: 1_000), for: oldRolloutURL)
        try setModificationDate(Date(timeIntervalSince1970: 2_000), for: newRolloutURL)

        let snapshot = try CodexUsageLoader.load(fromRootURL: rootURL)

        #expect(resolvedPath(snapshot?.sourceFilePath) == oldRolloutURL.resolvingSymlinksInPath().path)
        #expect(snapshot?.windows.map(\.label) == ["5h"])
        #expect(snapshot?.windows.first?.roundedUsedPercentage == 13)
    }

    @Test
    func codexUsageLoaderFormatsNonStandardWindowLengths() throws {
        let rootURL = temporaryRootURL(named: "codex-usage-labels")
        let rolloutURL = rootURL
            .appendingPathComponent("2026/04/03", isDirectory: true)
            .appendingPathComponent("rollout-custom-window.jsonl")

        defer {
            try? FileManager.default.removeItem(at: rootURL)
        }

        try writeRollout(
            [
                rolloutLine(
                    timestamp: "2026-04-03T05:30:00.000Z",
                    type: "event_msg",
                    payload: [
                        "type": "token_count",
                        "rate_limits": [
                            "primary": [
                                "used_percent": 8.0,
                                "window_minutes": 90,
                                "resets_at": 1_775_200_000,
                            ],
                            "secondary": [
                                "used_percent": 11.0,
                                "window_minutes": 1_500,
                                "resets_at": 1_775_260_000,
                            ],
                        ],
                    ]
                ),
            ],
            to: rolloutURL
        )

        let snapshot = try CodexUsageLoader.load(fromRootURL: rootURL)

        #expect(snapshot?.windows.map(\.label) == ["1h 30m", "1d 1h"])
    }

    @Test
    func codexUsageLoaderReadsLargeRolloutTailAcrossChunkBoundaries() throws {
        CodexUsageLoader.resetCacheForTesting()
        let rootURL = temporaryRootURL(named: "codex-usage-large-tail")
        let rolloutURL = rootURL
            .appendingPathComponent("2026/12/01", isDirectory: true)
            .appendingPathComponent("rollout-large.jsonl")

        defer {
            try? FileManager.default.removeItem(at: rootURL)
        }

        var lines: [String] = []
        lines.append(
            rolloutLine(
                timestamp: "2026-12-01T01:00:00.000Z",
                type: "event_msg",
                payload: [
                    "type": "token_count",
                    "rate_limits": [
                        "limit_id": "codex",
                        "primary": [
                            "used_percent": 11.0,
                            "window_minutes": 300,
                            "resets_at": 1_775_158_295,
                        ],
                    ],
                ]
            )
        )

        let padding = String(repeating: "x", count: 4_096)
        for index in 0..<70 {
            lines.append(
                rolloutLine(
                    timestamp: "2026-12-01T01:01:00.000Z",
                    type: "event_msg",
                    payload: [
                        "type": "agent_message",
                        "message": "chunk-\(index)-\(padding)",
                    ]
                )
            )
        }

        lines.append(
            rolloutLine(
                timestamp: "2026-12-01T01:05:00.000Z",
                type: "event_msg",
                payload: [
                    "type": "token_count",
                    "rate_limits": [
                        "limit_id": "codex",
                        "primary": [
                            "used_percent": 42.0,
                            "window_minutes": 300,
                            "resets_at": 1_775_158_999,
                        ],
                    ],
                ]
            )
        )

        try writeRollout(lines, to: rolloutURL)

        let snapshot = try CodexUsageLoader.load(fromRootURL: rootURL)
        #expect(snapshot?.windows.first?.roundedUsedPercentage == 42)
        #expect(snapshot?.capturedAt == isoDate("2026-12-01T01:05:00.000Z"))
    }

    @Test
    func codexUsageLoaderRespectsCandidateLimitWhenRecentFilesHaveNullRateLimits() throws {
        CodexUsageLoader.resetCacheForTesting()
        let rootURL = temporaryRootURL(named: "codex-usage-null-limit")
        let oldHasUsage = rootURL
            .appendingPathComponent("2026/11/01", isDirectory: true)
            .appendingPathComponent("rollout-old-usage.jsonl")
        let newNullLimit1 = rootURL
            .appendingPathComponent("2026/12/01", isDirectory: true)
            .appendingPathComponent("rollout-null-1.jsonl")
        let newNullLimit2 = rootURL
            .appendingPathComponent("2026/12/01", isDirectory: true)
            .appendingPathComponent("rollout-null-2.jsonl")

        defer {
            try? FileManager.default.removeItem(at: rootURL)
        }

        try writeRollout(
            [
                rolloutLine(
                    timestamp: "2026-11-01T01:00:00.000Z",
                    type: "event_msg",
                    payload: [
                        "type": "token_count",
                        "rate_limits": [
                            "primary": [
                                "used_percent": 55.0,
                                "window_minutes": 300,
                            ],
                        ],
                    ]
                ),
            ],
            to: oldHasUsage
        )
        let nullLine = rolloutLine(
            timestamp: "2026-12-01T02:00:00.000Z",
            type: "event_msg",
            payload: [
                "type": "token_count",
                "rate_limits": [
                    "limit_id": "codex",
                    "primary": NSNull(),
                    "secondary": NSNull(),
                ],
            ]
        )
        try writeRollout([nullLine], to: newNullLimit1)
        try writeRollout([nullLine], to: newNullLimit2)

        try setModificationDate(Date(timeIntervalSince1970: 1_000), for: oldHasUsage)
        try setModificationDate(Date(timeIntervalSince1970: 2_000), for: newNullLimit1)
        try setModificationDate(Date(timeIntervalSince1970: 3_000), for: newNullLimit2)

        let bounded = try CodexUsageLoader.load(fromRootURL: rootURL, maxCandidateFiles: 2)
        #expect(bounded == nil)

        // Second call hits negative cache cleanly without failing.
        let cachedMiss = try CodexUsageLoader.load(fromRootURL: rootURL, maxCandidateFiles: 2)
        #expect(cachedMiss == nil)
    }

    @Test
    func codexUsageLoaderInvalidatesCacheWhenFileGrows() throws {
        CodexUsageLoader.resetCacheForTesting()
        let rootURL = temporaryRootURL(named: "codex-usage-cache-invalidation")
        let rolloutURL = rootURL
            .appendingPathComponent("2026/12/01", isDirectory: true)
            .appendingPathComponent("rollout-growing.jsonl")

        defer {
            try? FileManager.default.removeItem(at: rootURL)
        }

        let firstLine = rolloutLine(
            timestamp: "2026-12-01T02:00:00.000Z",
            type: "event_msg",
            payload: [
                "type": "token_count",
                "rate_limits": [
                    "primary": [
                        "used_percent": 10.0,
                        "window_minutes": 300,
                    ],
                ],
            ]
        )
        try writeRollout([firstLine], to: rolloutURL)
        try setModificationDate(Date(timeIntervalSince1970: 2_000), for: rolloutURL)

        let firstSnapshot = try CodexUsageLoader.load(fromRootURL: rootURL)
        #expect(firstSnapshot?.windows.first?.roundedUsedPercentage == 10)

        let secondLine = rolloutLine(
            timestamp: "2026-12-01T02:05:00.000Z",
            type: "event_msg",
            payload: [
                "type": "token_count",
                "rate_limits": [
                    "primary": [
                        "used_percent": 27.0,
                        "window_minutes": 300,
                    ],
                ],
            ]
        )
        try writeRollout([firstLine, secondLine], to: rolloutURL)
        try setModificationDate(Date(timeIntervalSince1970: 2_005), for: rolloutURL)

        let updatedSnapshot = try CodexUsageLoader.load(fromRootURL: rootURL)
        #expect(updatedSnapshot?.windows.first?.roundedUsedPercentage == 27)
    }
}

private func temporaryRootURL(named name: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("open-island-\(name)-\(UUID().uuidString)", isDirectory: true)
}

private func writeRollout(_ lines: [String], to url: URL) throws {
    let directoryURL = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    try lines.joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
}

private func setModificationDate(_ date: Date, for url: URL) throws {
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
}

private func isoDate(_ value: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: value)
}

private func resolvedPath(_ value: String?) -> String? {
    guard let value else {
        return nil
    }

    return URL(fileURLWithPath: value).resolvingSymlinksInPath().path
}

private func rolloutLine(
    timestamp: String,
    type: String,
    payload: [String: Any]
) -> String {
    let object: [String: Any] = [
        "timestamp": timestamp,
        "type": type,
        "payload": payload,
    ]
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    return String(decoding: data, as: UTF8.self)
}
