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

private final class DriveUploadProgress: NSObject, URLSessionTaskDelegate {
    let report: @Sendable (Double) -> Void

    init(report: @escaping @Sendable (Double) -> Void) {
        self.report = report
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }
}

actor DriveSharing {
    static let shared = DriveSharing()
    private static let scope = "https://www.googleapis.com/auth/drive.appdata"
    private static let fileName = "rejoin-sessions.json"
    private static let keychainService = "local.rejoin.mobile-drive"
    private let http = URLSession(configuration: .ephemeral)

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
    }

    func disconnect() throws {
        let status = SecItemDelete(Self.keychainQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.keychainError(status) }
    }

    func upload(_ data: Data, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        guard let credentials = try credentials() else {
            throw fail(String(localized: "Connect a Google account before uploading."))
        }
        let token = try await requestToken(credentials.client, [
            "grant_type": "refresh_token", "refresh_token": credentials.refreshToken,
        ])
        if let refreshToken = token.refreshToken {
            try save(Credentials(client: credentials.client, refreshToken: refreshToken))
        }
        let base = "https://www.googleapis.com/drive/v3/files"
        let uploadBase = "https://www.googleapis.com/upload/drive/v3/files"
        let operation = String(localized: "Drive upload")
        let list = Self.url(base, [
            "spaces": "appDataFolder", "q": "name = '\(Self.fileName)'",
            "orderBy": "modifiedTime desc", "pageSize": "100", "fields": "nextPageToken,files(id)",
        ])
        struct FileList: Decodable {
            struct File: Decodable { let id: String }
            let nextPageToken: String?
            let files: [File]
        }
        var pageURL = list
        var existing: String?
        repeat {
            let result = try await request(URLRequest(url: pageURL), token: token.accessToken, operation: operation)
            let page = try JSONDecoder().decode(FileList.self, from: result.data)
            existing = page.files.first?.id
            guard existing == nil, let nextPage = page.nextPageToken else { break }
            pageURL = list.appending(queryItems: [URLQueryItem(name: "pageToken", value: nextPage)])
        } while true

        let uploadURL = URL(string: uploadBase)!
        let target = existing.map { uploadURL.appending(path: $0) } ?? uploadURL
        var start = URLRequest(url: target.appending(queryItems: [URLQueryItem(name: "uploadType", value: "resumable")]))
        start.httpMethod = existing == nil ? "POST" : "PATCH"
        start.setValue("application/json", forHTTPHeaderField: "X-Upload-Content-Type")
        start.setValue(String(data.count), forHTTPHeaderField: "X-Upload-Content-Length")
        if existing == nil {
            start.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            start.httpBody = try JSONSerialization.data(withJSONObject: [
                "name": Self.fileName, "parents": ["appDataFolder"], "mimeType": "application/json",
            ])
        }
        let result = try await request(start, token: token.accessToken, operation: operation)
        guard let location = result.response.value(forHTTPHeaderField: "Location"),
              let destination = URL(string: location), destination.scheme == "https",
              let host = destination.host, host.hasSuffix(".googleapis.com") else {
            throw fail(String(localized: "Google returned an invalid response."))
        }
        var upload = URLRequest(url: destination)
        upload.httpMethod = "PUT"
        upload.setValue("application/json", forHTTPHeaderField: "Content-Type")
        onProgress(0)
        _ = try await request(upload, token: token.accessToken, operation: operation,
                              upload: (data, DriveUploadProgress(report: onProgress)))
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
                         upload: (data: Data, progress: DriveUploadProgress)? = nil) async throws
        -> (data: Data, response: HTTPURLResponse) {
        var request = request
        request.timeoutInterval = 60
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response): (Data, URLResponse)
        if let upload {
            (data, response) = try await http.upload(for: request, from: upload.data, delegate: upload.progress)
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
