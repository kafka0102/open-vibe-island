import Foundation

public struct CodexUsageWindow: Equatable, Codable, Sendable, Identifiable {
    public var key: String
    public var label: String
    public var usedPercentage: Double
    public var leftPercentage: Double
    public var windowMinutes: Int
    public var resetsAt: Date?

    public init(
        key: String,
        label: String,
        usedPercentage: Double,
        leftPercentage: Double,
        windowMinutes: Int,
        resetsAt: Date?
    ) {
        self.key = key
        self.label = label
        self.usedPercentage = usedPercentage
        self.leftPercentage = leftPercentage
        self.windowMinutes = windowMinutes
        self.resetsAt = resetsAt
    }

    public var id: String {
        key
    }

    public var roundedUsedPercentage: Int {
        Int(usedPercentage.rounded())
    }
}

public struct CodexUsageSnapshot: Equatable, Codable, Sendable {
    public var sourceFilePath: String
    public var capturedAt: Date?
    public var planType: String?
    public var limitID: String?
    public var windows: [CodexUsageWindow]

    public init(
        sourceFilePath: String,
        capturedAt: Date?,
        planType: String? = nil,
        limitID: String? = nil,
        windows: [CodexUsageWindow]
    ) {
        self.sourceFilePath = sourceFilePath
        self.capturedAt = capturedAt
        self.planType = planType
        self.limitID = limitID
        self.windows = windows
    }

    public var isEmpty: Bool {
        windows.isEmpty
    }
}

public enum CodexUsageLoader {
    public static let defaultRootURL = CodexRolloutDiscovery.defaultRootURL

    private static let readChunkSize = 64 * 1_024
    private static let maxCacheEntries = 256
    private static let tokenCountNeedle = Data("\"token_count\"".utf8)
    private static let usedPercentNeedle = Data("\"used_percent\"".utf8)

    private struct Candidate {
        var fileURL: URL
        var modifiedAt: Date
        var fileSize: UInt64
    }

    private struct CacheKey: Hashable {
        var path: String
        var fileSize: UInt64
        var modifiedAtTimeInterval: TimeInterval
    }

    private enum CachedResult {
        case hit(CodexUsageSnapshot)
        case miss
    }

    private final class CacheBox: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [CacheKey: CachedResult] = [:]

        func get(_ key: CacheKey) -> CachedResult? {
            lock.withLock { entries[key] }
        }

        func set(_ result: CachedResult, for key: CacheKey) {
            lock.withLock {
                if entries.count >= maxCacheEntries {
                    entries.removeAll(keepingCapacity: true)
                }
                entries[key] = result
            }
        }

        func reset() {
            lock.withLock { entries.removeAll() }
        }
    }

    private final class DateFormatterBox: @unchecked Sendable {
        private let lock = NSLock()
        private let fractionalFormatter: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()
        private let standardFormatter: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            return formatter
        }()

        func parse(_ string: String) -> Date? {
            lock.withLock {
                fractionalFormatter.date(from: string) ?? standardFormatter.date(from: string)
            }
        }
    }

    private static let cache = CacheBox()
    private static let dateFormatter = DateFormatterBox()

    static func resetCacheForTesting() {
        cache.reset()
    }

    public static func load(
        fromRootURL rootURL: URL = defaultRootURL,
        fileManager: FileManager = .default,
        maxCandidateFiles: Int = 20,
        maxTailBytesPerFile: UInt64 = 4 * 1_024 * 1_024
    ) throws -> CodexUsageSnapshot? {
        guard maxCandidateFiles > 0,
              fileManager.fileExists(atPath: rootURL.path) else {
            return nil
        }

        let candidates = collectCandidates(
            fromRootURL: rootURL,
            fileManager: fileManager,
            maxCandidateFiles: maxCandidateFiles
        )

        let sortedCandidates = candidates.sorted { lhs, rhs in
            if lhs.modifiedAt == rhs.modifiedAt {
                return lhs.fileURL.path.localizedStandardCompare(rhs.fileURL.path) == .orderedDescending
            }

            return lhs.modifiedAt > rhs.modifiedAt
        }

        for candidate in sortedCandidates.prefix(maxCandidateFiles) {
            let cacheKey = CacheKey(
                path: candidate.fileURL.path,
                fileSize: candidate.fileSize,
                modifiedAtTimeInterval: candidate.modifiedAt.timeIntervalSinceReferenceDate
            )
            if let cached = cache.get(cacheKey) {
                switch cached {
                case let .hit(snapshot):
                    return snapshot
                case .miss:
                    continue
                }
            }

            if let snapshot = loadLatestSnapshot(
                from: candidate.fileURL,
                modifiedAt: candidate.modifiedAt,
                maxTailBytes: maxTailBytesPerFile
            ) {
                cache.set(.hit(snapshot), for: cacheKey)
                return snapshot
            } else {
                cache.set(.miss, for: cacheKey)
            }
        }

        return nil
    }

    private static func collectCandidates(
        fromRootURL rootURL: URL,
        fileManager: FileManager,
        maxCandidateFiles: Int
    ) -> [Candidate] {
        let topEntries = (try? fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let yearDirectories = topEntries.filter { url in
            isFixedDigitsDirectory(url, count: 4)
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }

        if !yearDirectories.isEmpty {
            return collectCandidatesFromDateTree(
                yearDirectories: yearDirectories,
                fileManager: fileManager,
                maxCandidateFiles: maxCandidateFiles
            )
        }

        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var candidates: [Candidate] = []
        for case let fileURL as URL in enumerator {
            if let candidate = makeCandidate(from: fileURL) {
                candidates.append(candidate)
            }
        }
        return candidates
    }

    private static func collectCandidatesFromDateTree(
        yearDirectories: [URL],
        fileManager: FileManager,
        maxCandidateFiles: Int
    ) -> [Candidate] {
        var candidates: [Candidate] = []

        for yearURL in yearDirectories {
            let monthDirectories = ((try? fileManager.contentsOfDirectory(
                at: yearURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []).filter { isFixedDigitsDirectory($0, count: 2) }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }

            for monthURL in monthDirectories {
                let dayDirectories = ((try? fileManager.contentsOfDirectory(
                    at: monthURL,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )) ?? []).filter { isFixedDigitsDirectory($0, count: 2) }
                    .sorted { $0.lastPathComponent > $1.lastPathComponent }

                for dayURL in dayDirectories {
                    let dayFiles = (try? fileManager.contentsOfDirectory(
                        at: dayURL,
                        includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
                        options: [.skipsHiddenFiles]
                    )) ?? []

                    for fileURL in dayFiles {
                        if let candidate = makeCandidate(from: fileURL) {
                            candidates.append(candidate)
                        }
                    }

                    if candidates.count >= maxCandidateFiles {
                        return candidates
                    }
                }
            }
        }

        return candidates
    }

    private static func isFixedDigitsDirectory(_ url: URL, count: Int) -> Bool {
        let name = url.lastPathComponent
        guard name.count == count, name.allSatisfy(\.isASCII), name.allSatisfy(\.isNumber) else {
            return false
        }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private static func makeCandidate(from fileURL: URL) -> Candidate? {
        guard fileURL.lastPathComponent.hasPrefix("rollout-"),
              fileURL.pathExtension == "jsonl",
              let resourceValues = try? fileURL.resourceValues(
                forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]
              ),
              resourceValues.isRegularFile == true else {
            return nil
        }

        return Candidate(
            fileURL: fileURL,
            modifiedAt: resourceValues.contentModificationDate ?? .distantPast,
            fileSize: UInt64(max(0, resourceValues.fileSize ?? 0))
        )
    }

    private static func loadLatestSnapshot(
        from fileURL: URL,
        modifiedAt: Date,
        maxTailBytes: UInt64
    ) -> CodexUsageSnapshot? {
        guard let fileHandle = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer {
            try? fileHandle.close()
        }

        let fileSize = (try? fileHandle.seekToEnd()) ?? 0
        guard fileSize > 0 else {
            return nil
        }

        let minOffset = fileSize > maxTailBytes ? fileSize - maxTailBytes : 0
        var cursor = fileSize
        var trailingFragment = Data()
        let newline = UInt8(ascii: "\n")

        while cursor > minOffset {
            let chunkLength = Int(min(UInt64(readChunkSize), cursor - minOffset))
            cursor -= UInt64(chunkLength)

            do {
                try fileHandle.seek(toOffset: cursor)
                guard let chunk = try fileHandle.read(upToCount: chunkLength), !chunk.isEmpty else {
                    break
                }

                let combined = trailingFragment.isEmpty ? chunk : (chunk + trailingFragment)
                var searchEnd = combined.endIndex

                while let newlineIndex = combined[..<searchEnd].lastIndex(of: newline) {
                    let lineStart = combined.index(after: newlineIndex)
                    if lineStart < searchEnd {
                        let lineSlice = combined[lineStart..<searchEnd]
                        if let snapshot = snapshot(
                            fromLineData: lineSlice,
                            filePath: fileURL.path,
                            fallbackTimestamp: modifiedAt
                        ) {
                            return snapshot
                        }
                    }
                    searchEnd = newlineIndex
                }

                if cursor == minOffset {
                    if combined.startIndex < searchEnd {
                        let lineSlice = combined[combined.startIndex..<searchEnd]
                        if let snapshot = snapshot(
                            fromLineData: lineSlice,
                            filePath: fileURL.path,
                            fallbackTimestamp: modifiedAt
                        ) {
                            return snapshot
                        }
                    }
                    trailingFragment.removeAll(keepingCapacity: false)
                } else {
                    trailingFragment = Data(combined[combined.startIndex..<searchEnd])
                }
            } catch {
                return nil
            }
        }

        return nil
    }

    private static func snapshot(
        fromLineData lineData: Data,
        filePath: String,
        fallbackTimestamp: Date
    ) -> CodexUsageSnapshot? {
        guard lineData.range(of: tokenCountNeedle) != nil,
              lineData.range(of: usedPercentNeedle) != nil,
              let object = jsonObject(for: Data(lineData)),
              object["type"] as? String == "event_msg" else {
            return nil
        }

        let payload = object["payload"] as? [String: Any] ?? [:]
        guard payload["type"] as? String == "token_count",
              let rateLimits = payload["rate_limits"] as? [String: Any] else {
            return nil
        }

        let windows = ["primary", "secondary"].compactMap { key in
            usageWindow(for: key, in: rateLimits)
        }
        guard !windows.isEmpty else {
            return nil
        }

        return CodexUsageSnapshot(
            sourceFilePath: filePath,
            capturedAt: timestamp(from: object["timestamp"]) ?? fallbackTimestamp,
            planType: string(from: rateLimits["plan_type"]),
            limitID: string(from: rateLimits["limit_id"]),
            windows: windows
        )
    }

    private static func usageWindow(for key: String, in rateLimits: [String: Any]) -> CodexUsageWindow? {
        guard let payload = rateLimits[key] as? [String: Any],
              let usedPercentage = number(from: payload["used_percent"]),
              let windowMinutes = integer(from: payload["window_minutes"]) else {
            return nil
        }

        return CodexUsageWindow(
            key: key,
            label: windowLabel(forMinutes: windowMinutes),
            usedPercentage: usedPercentage,
            leftPercentage: max(0, 100 - usedPercentage),
            windowMinutes: windowMinutes,
            resetsAt: date(from: payload["resets_at"])
        )
    }

    private static func windowLabel(forMinutes minutes: Int) -> String {
        let days = minutes / 1_440
        let remainingMinutesAfterDays = minutes % 1_440
        let hours = remainingMinutesAfterDays / 60
        let remainingMinutes = remainingMinutesAfterDays % 60

        if days > 0, hours == 0, remainingMinutes == 0 {
            return "\(days)d"
        }

        if days > 0, hours > 0 {
            return "\(days)d \(hours)h"
        }

        if hours > 0, remainingMinutes == 0 {
            return "\(hours)h"
        }

        if hours > 0 {
            return "\(hours)h \(remainingMinutes)m"
        }

        return "\(minutes)m"
    }

    private static func jsonObject(for data: Data) -> [String: Any]? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else {
            return nil
        }

        return dictionary
    }

    private static func timestamp(from value: Any?) -> Date? {
        guard let string = value as? String else {
            return nil
        }

        return dateFormatter.parse(string)
    }

    private static func number(from value: Any?) -> Double? {
        switch value {
        case let number as NSNumber:
            number.doubleValue
        case let string as String:
            Double(string)
        default:
            nil
        }
    }

    private static func integer(from value: Any?) -> Int? {
        switch value {
        case let number as NSNumber:
            number.intValue
        case let string as String:
            Int(string)
        default:
            nil
        }
    }

    private static func date(from value: Any?) -> Date? {
        switch value {
        case let number as NSNumber:
            return Date(timeIntervalSince1970: number.doubleValue)
        case let string as String:
            guard let seconds = Double(string) else {
                return nil
            }

            return Date(timeIntervalSince1970: seconds)
        default:
            return nil
        }
    }

    private static func string(from value: Any?) -> String? {
        switch value {
        case let string as String:
            return string.isEmpty ? nil : string
        case let number as NSNumber:
            return number.stringValue
        default:
            return nil
        }
    }
}
