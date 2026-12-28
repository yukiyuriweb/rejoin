import Darwin
import Foundation

struct UsageWindow: Codable, Sendable {
    let remainingPercent: Double
    let resetsAt: Date?

    init?(usedPercent: Double?, resetEpoch: Double?) {
        guard let usedPercent, usedPercent.isFinite, (0...100).contains(usedPercent) else { return nil }
        remainingPercent = 100 - usedPercent
        resetsAt = resetEpoch.flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
    }

    init?(remainingFraction: Double?, resetsAt: Date?) {
        guard let remainingFraction, remainingFraction.isFinite, (0...1).contains(remainingFraction) else { return nil }
        remainingPercent = remainingFraction * 100
        self.resetsAt = resetsAt.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
    }

    func isCurrent(at date: Date) -> Bool {
        resetsAt.map { $0 > date } ?? true
    }
}

struct UsageSnapshot: Codable, Sendable {
    let fiveHour: UsageWindow?
    let weekly: UsageWindow?
    let receivedAt: Date

    init?(fiveHour: UsageWindow?, weekly: UsageWindow?, receivedAt: Date = .now) {
        guard fiveHour != nil || weekly != nil else { return nil }
        self.fiveHour = fiveHour
        self.weekly = weekly
        self.receivedAt = receivedAt
    }
}

enum ClaudeUsage {
    private struct StatusLine: Decodable {
        struct Limits: Decodable {
            struct Window: Decodable {
                let used_percentage: Double?
                let resets_at: Double?

                var usage: UsageWindow? { UsageWindow(usedPercent: used_percentage, resetEpoch: resets_at) }
            }

            let five_hour: Window?
            let seven_day: Window?
        }

        let rate_limits: Limits?
    }

    static let cache = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Caches/local.rejoin/claude-usage.json")

    static func load(from file: URL = cache) -> UsageSnapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(UsageSnapshot.self, from: data)
    }

    static func record(_ input: Data, to file: URL = cache) throws {
        let limits = try JSONDecoder().decode(StatusLine.self, from: input).rate_limits
        guard let snapshot = UsageSnapshot(fiveHour: limits?.five_hour?.usage, weekly: limits?.seven_day?.usage) else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
    }
}

struct AntigravityUsageSnapshot: Sendable {
    let gemini: UsageSnapshot?
    let claude: UsageSnapshot?
    let receivedAt: Date

    init?(gemini: UsageSnapshot?, claude: UsageSnapshot?, receivedAt: Date = .now) {
        guard gemini != nil || claude != nil else { return nil }
        self.gemini = gemini
        self.claude = claude
        self.receivedAt = receivedAt
    }
}

enum AntigravityUsage {
    private struct Response: Decodable {
        struct Command: Decodable {
            struct Payload: Decodable {
                struct Group: Decodable {
                    struct Bucket: Decodable {
                        let id: String?
                        let window: String?
                        let remaining_fraction: Double?
                        let reset_time: String?

                        var usage: UsageWindow? {
                            UsageWindow(remainingFraction: remaining_fraction, resetsAt: parseResetTime(reset_time))
                        }
                    }

                    let name: String?
                    let buckets: [Bucket]?

                    var isGemini: Bool {
                        if buckets?.contains(where: { $0.id?.hasPrefix("gemini-") == true }) == true {
                            return true
                        }
                        return name?.localizedCaseInsensitiveContains("gemini") == true
                    }

                    var isClaude: Bool {
                        if buckets?.contains(where: { $0.id?.hasPrefix("3p-") == true }) == true {
                            return true
                        }
                        return name?.localizedCaseInsensitiveContains("claude") == true
                    }

                    func snapshot(fiveHourID: String, weeklyID: String) -> UsageSnapshot? {
                        UsageSnapshot(
                            fiveHour: usage(window: "5h", id: fiveHourID),
                            weekly: usage(window: "weekly", id: weeklyID)
                        )
                    }

                    func usage(window target: String, id targetID: String) -> UsageWindow? {
                        buckets?.first { $0.window == target || $0.id == targetID }?.usage
                    }
                }

                let groups: [Group]?
            }

            let data: Payload?
        }

        let status: String?
        let command: Command?

        var snapshot: AntigravityUsageSnapshot? {
            if let status, status != "SUCCESS" { return nil }
            let groups = command?.data?.groups ?? []
            let gemini = groups.first(where: \.isGemini)?.snapshot(fiveHourID: "gemini-5h", weeklyID: "gemini-weekly")
            let claude = groups.first(where: \.isClaude)?.snapshot(fiveHourID: "3p-5h", weeklyID: "3p-weekly")
            return AntigravityUsageSnapshot(gemini: gemini, claude: claude)
        }
    }

    static func parse(_ data: Data) -> AntigravityUsageSnapshot? {
        let decoder = JSONDecoder()
        if let snapshot = try? decoder.decode(Response.self, from: data).snapshot {
            return snapshot
        }
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() where !line.isEmpty {
            if let snapshot = try? decoder.decode(Response.self, from: Data(line)).snapshot {
                return snapshot
            }
        }
        return nil
    }

    static func load(timeout: TimeInterval = 15) -> AntigravityUsageSnapshot? {
        let process = agyProcess(["usage", "--json"])
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let reader = output.fileHandleForReading

        do {
            try process.run()
            defer {
                try? reader.close()
                if process.isRunning { process.terminate() }
            }
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            guard let data = readOutput(reader: reader, deadline: deadline) else { return nil }
            while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                usleep(10_000)
            }
            if !process.isRunning, process.terminationStatus != 0 { return nil }
            return parse(data)
        } catch {
            return nil
        }
    }

    private static func readOutput(reader: FileHandle, deadline: TimeInterval) -> Data? {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return nil }
            var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, Int32(ceil(remaining * 1000)))
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { return nil }
            let count = chunk.withUnsafeMutableBytes { read(reader.fileDescriptor, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            if count == 0 { return data }
            guard count > 0 else { return nil }
            data.append(contentsOf: chunk.prefix(count))
            guard data.count <= 1_048_576 else { return nil }
        }
    }

    private static func parseResetTime(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let date = (try? Date(value, strategy: .iso8601))
            ?? (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        guard let date, date.timeIntervalSince1970 > 0 else { return nil }
        return date
    }
}
