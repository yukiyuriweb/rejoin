import CryptoKit
import Foundation

struct DriveSessionIndex: Codable, Sendable {
    static let name = "rejoin-session-index-v2.json"
    static let sessionPrefix = "rejoin-session-v2-"
    let version: Int
    let exportedAt: Date
    let sessions: [Entry]

    struct Entry: Codable, Equatable, Sendable {
        let id: String
        let fileId: String
        let source: String
        let transcriptUnavailable: Bool
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

struct MobileSession: Encodable {
    let id: String
    let tool: String
    let title: String
    let updated: Date
    let isArchived: Bool
    let isPinned: Bool
    let transcriptUnavailable: Bool
    let messages: [EntryMessage]

    struct EntryMessage: Encodable {
        let role: String
        let text: String?
        let count: Int?
    }

    init(_ session: Session) {
        let transcript = try? loadTranscript(session)
        id = session.id
        tool = session.tool.rawValue
        title = session.title
        updated = session.updated
        isArchived = session.isArchived
        isPinned = session.isPinned
        transcriptUnavailable = transcript == nil
        messages = (transcript ?? []).map { message in
            switch message.role {
            case .user: EntryMessage(role: "user", text: message.text, count: nil)
            case .assistant: EntryMessage(role: "assistant", text: message.text, count: nil)
            case .tools: EntryMessage(role: "tools", text: nil, count: message.toolCount)
            }
        }
    }

    /// Bump when loadTranscript reads a conversation differently, so the next Drive sync uploads it again
    /// even though the conversation itself has not changed
    static let readerVersion = 2

    static func source(for session: Session) throws -> String {
        struct Source: Encodable {
            let reader: Int
            let title: String
            let updated: Date
            let archived: Bool
            let pinned: Bool
            let path: String
            let modified: Date?
            let size: Int?
        }

        var path = session.transcriptPath
        var attributes: URLResourceValues?
        if !path.isEmpty {
            if !FileManager.default.fileExists(atPath: path),
               FileManager.default.fileExists(atPath: path + ".zst") {
                path += ".zst"
            }
            attributes = try? URL(fileURLWithPath: path).resourceValues(
                forKeys: [.fileSizeKey, .contentModificationDateKey]
            )
        }
        let source = Source(reader: readerVersion, title: session.title, updated: session.updated, archived: session.isArchived,
                            pinned: session.isPinned, path: path, modified: attributes?.contentModificationDate, size: attributes?.fileSize)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return DriveSessionIndex.digest(try encoder.encode(source))
    }
}
