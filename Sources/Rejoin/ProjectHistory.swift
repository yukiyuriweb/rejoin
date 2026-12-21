import Foundation

/// A Claude Code session per project directory that keeps the project's history: Rejoin hands it the conversations
/// of the sessions worked on since the last update, and its latest reply is the whole history, rewritten.
enum ProjectHistory {
    private static let sessionsKey = "projectHistorySessions"
    private static let updatedKey = "projectHistoryUpdated"

    /// The Claude session ID kept for each project directory
    static var sessionIDs: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: sessionsKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: sessionsKey) }
    }

    /// When Rejoin last handed each project's sessions to its history session
    static var updated: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: updatedKey) as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: updatedKey) }
    }

    /// The directory without a trailing slash, so it is the same key however it was given
    static func normalized(_ directory: String) -> String {
        var directory = directory
        while directory.count > 1 && directory.hasSuffix("/") { directory.removeLast() }
        return directory
    }

    /// The directory's name for file names and titles; the root directory has none of its own
    static func name(of directory: String) -> String {
        let name = URL(fileURLWithPath: directory).lastPathComponent
        return name.isEmpty || name == "/" ? "root" : name
    }

    static var folder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appending(path: Bundle.main.bundleIdentifier ?? "local.rejoin").appending(path: "history")
    }

    /// Sessions in the directory or below it, updated since the last update, oldest first.
    /// History sessions are left out. Until the history session exists, every session is new to it.
    static func pending(_ sessions: [Session], in directory: String, since: Date?) -> [Session] {
        let historyIDs = Set(sessionIDs.values.map { "\(Tool.claude.rawValue):\($0)" })
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        return sessions
            .filter { $0.cwd == directory || $0.cwd.hasPrefix(prefix) }
            .filter { session in !historyIDs.contains(session.id) && since.map { session.updated > $0 } ?? true }
            .sorted { $0.updated < $1.updated }
    }

    /// Writes the instructions and the conversations to one Markdown file for the history session to read.
    /// Also returns the titles of the sessions whose conversations could not be read; their errors are in the file.
    static func write(_ sessions: [Session], directory: String) throws -> (file: URL, unreadable: [String]) {
        let name = Self.name(of: directory)
        var text = """
            # \(name) のプロジェクト記録の更新

            このファイルには、前回の更新以降に作業した \(sessions.count) 件のセッションの会話を、古い順に入れてあります。依頼者の発言とエージェントの返答だけで、ツールの呼び出しとその結果は省いています。

            ## 指示

            1. このファイルを最後まで読んでください。大きいときは分割して読んでください。
            2. このセッションにすでにプロジェクト記録があれば、その最新の全文に今回の内容を統合してください。なければ新しく作ってください。
            3. 記録の全文を最後のメッセージとして出力してください。そのメッセージには記録の全文だけを書き、前置きや作業の報告を入れないでください。

            ## 記録の形式

            - 日本語で書く。
            - 冒頭に、このプロジェクトが何をするものかを数行でまとめる。
            - 機能ごとに節を立て、「今の仕様」「採用した理由と経緯」「検討して採らなかった案とその理由」を書く。
            - 各項目の末尾に、根拠となったセッションを「ツール名: セッション ID」の形で示す。
            - 会話から読み取れないことは書かない。理由が会話に出てこないときは「理由の記録なし」と書き、推測で補わない。
            - 後のセッションで変わったり取りやめたりした機能は、今の仕様を書いたうえで、変わった経緯を残す。
            - 最後に「未解決・保留中の検討」をまとめる。

            """
        var unreadable: [String] = []
        for session in sessions {
            var messages: [Message] = []
            var readError: String?
            do { messages = try loadTranscript(session) } catch { readError = error.localizedDescription }
            let dates = messages.compactMap(\.date)
            let period = [dates.min(), dates.max()].compactMap { $0.map(dayKey) }
            text += "\n---\n\n## \(session.title)\n\n"
            text += "- \(session.tool.name): \(session.sessionID)\n"
            text += "- \(displayPath(session.cwd))\n"
            if let first = period.first, let last = period.last {
                text += "- \(first == last ? first : "\(first) – \(last)")\n"
            }
            if let readError {
                unreadable.append(session.title)
                text += "\n（会話を読めませんでした: \(readError)）\n"
            } else if messages.isEmpty {
                text += "\n（会話がありません）\n"
            }
            for message in messages {
                switch message.role {
                case .user: text += "\n### 依頼者\n\n\(message.text)\n"
                case .assistant: text += "\n### エージェント\n\n\(message.text)\n"
                case .tools: break
                }
            }
        }
        let stamp = Date.now.formatted(Date.ISO8601FormatStyle(timeSeparator: .omitted, timeZone: .current).year().month().day().time(includingFractionalSeconds: false))
        let file = folder.appending(path: "\(name)-\(stamp).md")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
        return (file, unreadable)
    }

    /// Starts the history session under its own ID the first time, and resumes it after that
    static func command(sessionID: String, exists: Bool, directory: String, file: URL) -> String {
        let name = String(localized: "Project History: \(Self.name(of: directory))")
        let prompt = "\(file.path) を読み、冒頭の指示に従ってプロジェクト記録を更新してください。"
        let session = exists ? "--resume \(sessionID)" : "--session-id \(sessionID) --name \(shellQuote(name))"
        return "claude \(session) --add-dir \(shellQuote(folder.path)) \(shellQuote(prompt))"
    }
}
