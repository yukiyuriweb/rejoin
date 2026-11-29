import Foundation

struct MobileSnapshot: Codable, Sendable {
    let version: Int
    let exportedAt: Date
    let sessions: [Entry]

    struct Entry: Codable, Sendable {
        let id: String
        let tool: String
        let title: String
        let updated: Date
        let isArchived: Bool
        let transcriptUnavailable: Bool?
        let messages: [EntryMessage]
    }

    struct EntryMessage: Codable, Sendable {
        let role: String
        let text: String?
        let count: Int?
    }

    static let maximumBytes = 16 * 1024 * 1024

    static func encode(_ sessions: [Session], onProgress: (Int, Int) -> Void,
                       beforeEncoding: () -> Void) throws -> (data: Data, unavailableCount: Int) {
        var unavailableCount = 0
        onProgress(0, sessions.count)
        let entries = sessions.enumerated().map { index, session in
            defer { onProgress(index + 1, sessions.count) }
            let transcript = try? loadTranscript(session)
            if transcript == nil { unavailableCount += 1 }
            let messages = (transcript ?? []).map { message in
                switch message.role {
                case .user: EntryMessage(role: "user", text: message.text, count: nil)
                case .assistant: EntryMessage(role: "assistant", text: message.text, count: nil)
                case .tools: EntryMessage(role: "tools", text: nil, count: message.toolCount)
                }
            }
            return Entry(
                id: session.id, tool: session.tool.rawValue, title: session.title,
                updated: session.updated, isArchived: session.isArchived,
                transcriptUnavailable: transcript == nil ? true : nil, messages: messages
            )
        }
        beforeEncoding()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(MobileSnapshot(version: 1, exportedAt: .now, sessions: entries))
        guard data.count <= maximumBytes else {
            throw fail(String(localized: "The all-session snapshot exceeds 16 MB. The previous upload is still available."))
        }
        return (data, unavailableCount)
    }
}
