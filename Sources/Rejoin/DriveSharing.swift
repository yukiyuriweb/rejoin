import AppKit
import CryptoKit
import Foundation
import Network
import Security

struct DriveDesktopClient: Codable, Sendable {
    let clientID: String
    let clientSecret: String

    private enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case clientSecret = "client_secret"
    }

    static func read(_ url: URL) throws -> Self {
        struct Download: Decodable { let installed: DriveDesktopClient }
        guard let data = try? Data(contentsOf: url),
              let client = try? JSONDecoder().decode(Download.self, from: data).installed,
              client.clientID.hasSuffix(".apps.googleusercontent.com"), !client.clientSecret.isEmpty else {
            throw fail(String(localized: "Choose the JSON downloaded from a Google Desktop app OAuth client."))
        }
        return client
    }
}

private struct DriveToken: Decodable {
    let accessToken: String
    let refreshToken: String?

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
    }
}

private struct DriveHTTPError: LocalizedError {
    let status: Int
    let code: String?
    let operation: String

    var errorDescription: String? {
        if status == 401 || code == "invalid_grant" {
            return String(localized: "Google authorization expired. Connect your Google account again.")
        }
        if status == 403 {
            return String(localized: "Google denied access. Check the Drive API, OAuth permissions, and Google account.")
        }
        return String(localized: "\(operation) failed (HTTP \(status)).")
    }
}

actor DriveSharing {
    static let shared = DriveSharing()
    private static let scope = "https://www.googleapis.com/auth/drive.appdata"
    private static let legacyName = "rejoin-sessions.json"
    private static let filesURL = "https://www.googleapis.com/drive/v3/files"
    private static let uploadURL = URL(string: "https://www.googleapis.com/upload/drive/v3/files")!
    private static let operation = String(localized: "Google Drive sync")
    private static let keychainService = "local.rejoin.mobile-drive"
    private let http = URLSession(configuration: .ephemeral)
    private var lastSources: [String: String]?

    struct SyncResult: Sendable {
        let uploaded: Int
        let unavailable: Int
        let deferred: Int
        let cleanupPending: Bool
    }

    private struct FileList: Decodable {
        struct File: Decodable {
            let id: String
            let name: String
        }

        let nextPageToken: String?
        let incompleteSearch: Bool?
        let files: [File]
    }

    private struct Credentials: Codable {
        let client: DriveDesktopClient
        let refreshToken: String
    }

    func isConnected() throws -> Bool { try credentials() != nil }

    func connect(_ client: DriveDesktopClient) async throws {
        let verifier = try Self.randomString()
        let state = try Self.randomString()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let callback = try DriveOAuthCallback(state: state)
        let code = try await callback.authorize { redirect in
            Self.url("https://accounts.google.com/o/oauth2/v2/auth", [
                "client_id": client.clientID, "redirect_uri": redirect, "response_type": "code",
                "scope": Self.scope, "access_type": "offline", "prompt": "consent",
                "code_challenge": challenge, "code_challenge_method": "S256", "state": state,
            ])
        }
        let token = try await requestToken(client, [
            "code": code.value, "redirect_uri": code.redirect, "code_verifier": verifier,
            "grant_type": "authorization_code",
        ])
        guard let refreshToken = token.refreshToken else {
            throw fail(String(localized: "Google did not grant offline access. Connect again and grant Drive access."))
        }
        try save(Credentials(client: client, refreshToken: refreshToken))
        lastSources = nil
    }

    func disconnect() throws {
        let status = SecItemDelete(Self.keychainQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.keychainError(status) }
        lastSources = nil
    }

    func sync(_ sessions: [Session], manual: Bool,
              onProgress: @Sendable (Int, Int) -> Void) async throws -> SyncResult? {
        var sources: [String: String] = [:]
        for session in sessions {
            guard sources.updateValue(try MobileSession.source(for: session), forKey: session.id) == nil else {
                throw fail(String(localized: "Duplicate session IDs found."))
            }
        }
        if !manual, sources == lastSources { return nil }
        lastSources = nil

        guard let credentials = try credentials() else {
            throw fail(String(localized: "Connect a Google account before uploading."))
        }
        let token = try await requestToken(credentials.client, [
            "grant_type": "refresh_token", "refresh_token": credentials.refreshToken,
        ])
        if let refreshToken = token.refreshToken {
            try save(Credentials(client: credentials.client, refreshToken: refreshToken))
        }
        let accessToken = token.accessToken
        let files = try await listFiles(
            query: "name = '\(DriveSessionIndex.name)' or name = '\(Self.legacyName)' or name contains '\(DriveSessionIndex.sessionPrefix)'",
            token: accessToken
        )
        let indexFile = files.first { $0.name == DriveSessionIndex.name }
        let previous: DriveSessionIndex?
        if let indexFile {
            previous = try await readIndex(indexFile.id, token: accessToken)
        } else {
            previous = nil
        }
        let previousEntries = Dictionary(uniqueKeysWithValues: (previous?.sessions ?? []).map { ($0.id, $0) })
        let bodyFiles = files.filter { Self.isSessionFile($0.name) }
        let bodyIDs = Set(bodyFiles.map(\.id))
        var filesByName: [String: String] = [:]
        for file in bodyFiles where filesByName[file.name] == nil { filesByName[file.name] = file.id }

        let encoder = DriveSessionIndex.encoder()
        var next: [DriveSessionIndex.Entry] = []
        var uploaded = 0
        var deferred = 0
        onProgress(0, sessions.count)
        for (offset, session) in sessions.enumerated() {
            defer { onProgress(offset + 1, sessions.count) }
            try Task.checkCancellation()
            let source = sources[session.id]!
            let old = previousEntries[session.id]
            if let old, source == old.source, !old.transcriptUnavailable, bodyIDs.contains(old.fileId) {
                next.append(old)
                continue
            }

            let entry = MobileSession(session)
            if entry.transcriptUnavailable, let old, !old.transcriptUnavailable, bodyIDs.contains(old.fileId) {
                // Keep the previous readable transcript if its source is temporarily unavailable.
                next.append(old)
                deferred += 1
                continue
            }
            let data = try encoder.encode(entry)
            let name = DriveSessionIndex.sessionPrefix + DriveSessionIndex.digest(data) + ".json"
            let fileID: String
            if let existing = filesByName[name] {
                fileID = existing
            } else {
                fileID = try await upload(data, name: name, token: accessToken)
                uploaded += 1
            }
            next.append(.init(id: session.id, fileId: fileID, source: source,
                              transcriptUnavailable: entry.transcriptUnavailable))
        }
        next.sort { $0.id < $1.id }

        // Publish the file IDs only after all referenced bodies are available.
        if next != previous?.sessions {
            let index = DriveSessionIndex(version: 2, exportedAt: .now, sessions: next)
            _ = try await upload(encoder.encode(index), name: DriveSessionIndex.name,
                                 replacing: indexFile?.id, token: accessToken)
        }

        let keep = Set(next.map(\.fileId))
        var cleanupPending = false
        for file in files where file.name == Self.legacyName || (Self.isSessionFile(file.name) && !keep.contains(file.id)) {
            do {
                try await delete(file.id, token: accessToken)
            } catch {
                cleanupPending = true
            }
        }
        if files.contains(where: { $0.name == Self.legacyName }) {
            do {
                let legacy = try await listFiles(query: "name = '\(Self.legacyName)'", token: accessToken)
                if !legacy.isEmpty { cleanupPending = true }
            } catch {
                cleanupPending = true
            }
        }
        let unavailable = next.count(where: \.transcriptUnavailable)
        if !cleanupPending, deferred == 0, unavailable == 0 { lastSources = sources }
        return SyncResult(uploaded: uploaded, unavailable: unavailable, deferred: deferred,
                          cleanupPending: cleanupPending)
    }

    private static func isSessionFile(_ name: String) -> Bool {
        guard name.hasPrefix(DriveSessionIndex.sessionPrefix), name.hasSuffix(".json") else { return false }
        let digest = name.dropFirst(DriveSessionIndex.sessionPrefix.count).dropLast(5)
        return digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private func listFiles(query: String, token: String) async throws -> [FileList.File] {
        var queryItems = [
            "spaces": "appDataFolder", "q": "trashed = false and (\(query))",
            "orderBy": "modifiedTime desc", "pageSize": "100",
            "fields": "nextPageToken,incompleteSearch,files(id,name)",
        ]
        var files: [FileList.File] = []
        repeat {
            let url = Self.url(Self.filesURL, queryItems)
            let result = try await request(URLRequest(url: url), token: token, operation: Self.operation)
            let page = try JSONDecoder().decode(FileList.self, from: result.data)
            guard page.incompleteSearch != true else {
                throw fail(String(localized: "Google returned an incomplete file list."))
            }
            files += page.files
            queryItems["pageToken"] = page.nextPageToken
        } while queryItems["pageToken"] != nil
        return files
    }

    private func readIndex(_ id: String, token: String) async throws -> DriveSessionIndex {
        let url = Self.url(Self.filesURL + "/" + id, ["alt": "media"])
        let result = try await request(URLRequest(url: url), token: token, operation: Self.operation)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let index = try decoder.decode(DriveSessionIndex.self, from: result.data)
        guard index.version == 2, Set(index.sessions.map(\.id)).count == index.sessions.count else {
            throw fail(String(localized: "Google returned an invalid response."))
        }
        return index
    }

    private func upload(_ data: Data, name: String, replacing existing: String? = nil, token: String) async throws -> String {
        struct UploadedFile: Decodable { let id: String }
        let target = existing.map { Self.uploadURL.appending(path: $0) } ?? Self.uploadURL
        let metadata: [String: Any] = existing == nil
            ? ["name": name, "parents": ["appDataFolder"], "mimeType": "application/json"] : [:]
        let metadataData = try JSONSerialization.data(withJSONObject: metadata)
        let method = existing == nil ? "POST" : "PATCH"
        func uploadRequest(_ type: String) -> URLRequest {
            var request = URLRequest(url: target.appending(queryItems: [
                URLQueryItem(name: "uploadType", value: type), URLQueryItem(name: "fields", value: "id"),
            ]))
            request.httpMethod = method
            return request
        }

        if data.count <= 5_000_000 {
            let boundary = UUID().uuidString
            var request = uploadRequest("multipart")
            request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            var body = Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
            body.append(metadataData)
            body.append(Data("\r\n--\(boundary)\r\nContent-Type: application/json\r\n\r\n".utf8))
            body.append(data)
            body.append(Data("\r\n--\(boundary)--\r\n".utf8))
            let response = try await self.request(request, token: token, operation: Self.operation, upload: body)
            return try JSONDecoder().decode(UploadedFile.self, from: response.data).id
        }

        var start = uploadRequest("resumable")
        start.setValue("application/json", forHTTPHeaderField: "X-Upload-Content-Type")
        start.setValue(String(data.count), forHTTPHeaderField: "X-Upload-Content-Length")
        start.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        start.httpBody = metadataData
        let result = try await request(start, token: token, operation: Self.operation)
        guard let location = result.response.value(forHTTPHeaderField: "Location"),
              let destination = URL(string: location), destination.scheme == "https",
              let host = destination.host, host.hasSuffix(".googleapis.com") else {
            throw fail(String(localized: "Google returned an invalid response."))
        }
        var upload = URLRequest(url: destination)
        upload.httpMethod = "PUT"
        upload.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let uploaded = try await request(upload, token: token, operation: Self.operation, upload: data)
        return try JSONDecoder().decode(UploadedFile.self, from: uploaded.data).id
    }

    private func delete(_ id: String, token: String) async throws {
        var deletion = URLRequest(url: URL(string: Self.filesURL)!.appending(path: id))
        deletion.httpMethod = "DELETE"
        do {
            _ = try await request(deletion, token: token, operation: Self.operation)
        } catch let error as DriveHTTPError where error.status == 404 {
            // The file is already absent.
        }
    }

    private func requestToken(_ client: DriveDesktopClient, _ parameters: [String: String]) async throws -> DriveToken {
        var fields = parameters
        fields["client_id"] = client.clientID
        fields["client_secret"] = client.clientSecret
        let formCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let body = fields.sorted { $0.key < $1.key }.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: formCharacters) ?? "")
        }.joined(separator: "&")
        var exchange = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        exchange.httpMethod = "POST"
        exchange.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        exchange.httpBody = Data(body.utf8)
        let result = try await request(
            exchange, operation: String(localized: "Google authorization")
        )
        return try JSONDecoder().decode(DriveToken.self, from: result.data)
    }

    private func request(_ request: URLRequest, token: String? = nil, operation: String,
                         upload: Data? = nil) async throws
        -> (data: Data, response: HTTPURLResponse) {
        var request = request
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response): (Data, URLResponse)
        if let upload {
            (data, response) = try await http.upload(for: request, from: upload)
        } else {
            (data, response) = try await http.data(for: request)
        }
        guard let response = response as? HTTPURLResponse else {
            throw fail(String(localized: "Google returned an invalid response."))
        }
        guard (200..<300).contains(response.statusCode) else {
            let error = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw DriveHTTPError(status: response.statusCode, code: error?["error"] as? String, operation: operation)
        }
        return (data, response)
    }

    private static var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
         kSecAttrAccount as String: "desktop"]
    }

    private func credentials() throws -> Credentials? {
        var query = Self.keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw Self.keychainError(status) }
        return try JSONDecoder().decode(Credentials.self, from: data)
    }

    private func save(_ credentials: Credentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let attributes = [kSecValueData as String: data]
        var status = SecItemUpdate(Self.keychainQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = Self.keychainQuery
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Self.keychainError(status) }
    }

    private static func keychainError(_ status: OSStatus) -> NSError {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? String(status)
        return fail(String(localized: "Could not access the Keychain (\(message))."))
    }

    private static func randomString() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw fail(String(localized: "Could not start secure authorization."))
        }
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func url(_ base: String, _ query: [String: String]) -> URL {
        URL(string: base)!.appending(queryItems: query.sorted { $0.key < $1.key }.map {
            URLQueryItem(name: $0.key, value: $0.value)
        })
    }
}
