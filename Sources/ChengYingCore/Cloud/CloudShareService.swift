import Combine
import CryptoKit
import Foundation
import Network

public struct CloudSharedItem: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var kind: CaptureKind
    public var localFilePath: String
    public var mimeType: String
    public var shareURL: String
    public var createdAt: Date
    public var expiresAt: Date?
    public var selfDestructAfterOneView: Bool
    public var viewCount: Int
    public var passwordHash: String?
    public var tags: [String]
    public var comments: [CloudComment]

    public var isPasswordProtected: Bool { passwordHash != nil }
    public var isExpired: Bool {
        if let expiresAt, Date() >= expiresAt { return true }
        if selfDestructAfterOneView && viewCount >= 1 { return true }
        return false
    }
}

public struct CloudComment: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var author: String
    public var body: String
    public var timestampSeconds: Double?
    public var createdAt: Date

    public init(id: UUID = UUID(), author: String, body: String, timestampSeconds: Double? = nil, createdAt: Date = Date()) {
        self.id = id
        self.author = author
        self.body = body
        self.timestampSeconds = timestampSeconds
        self.createdAt = createdAt
    }
}

public enum CloudShareError: Error, LocalizedError {
    case serverNotRunning
    case fileMissing
    case invalidEndpoint
    case uploadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .serverNotRunning: return "本地澄影分享服务未启动。"
        case .fileMissing: return "源文件不存在。"
        case .invalidEndpoint: return "自定义上传接口地址无效。"
        case .uploadFailed(let msg): return "云端上传失败：\(msg)"
        }
    }
}

/// Functional 澄影分享 & Sharing engine supporting:
/// 1) Built-in local/LAN NWListener HTTP server with sleek viewer HTML, password gate (SHA-256), self-destruct expiry & comments
/// 2) Custom HTTP multipart upload endpoint (for S3/R2/Worker/ShareX backends)
/// 3) Synced Folder export (iCloud Drive / Dropbox)
public final class CloudShareService: ObservableObject, @unchecked Sendable {
    @Published public private(set) var sharedItems: [CloudSharedItem] = []
    @Published public private(set) var isServerRunning: Bool = false
    @Published public private(set) var boundPort: UInt16 = 0

    public let storageDirectory: URL
    private let indexFileURL: URL
    private let lock = NSLock()
    private var listener: NWListener?
    private let serverQueue = DispatchQueue(label: "com.chengying.cloud.http")

    public static var defaultCloudDirectory: URL {
        SettingsStore.defaultStorageDirectory.appendingPathComponent("Cloud", isDirectory: true)
    }

    public init(storageDirectory: URL? = nil) {
        let dir = storageDirectory ?? Self.defaultCloudDirectory
        self.storageDirectory = dir
        self.indexFileURL = dir.appendingPathComponent("shares.json")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        loadIndex()
    }

    deinit {
        stopLocalServer()
    }

    // MARK: - Local NWListener HTTP Share Server

    /// Starts the local HTTP share server. Pass `port: 0` to bind an OS-assigned ephemeral port (ideal for tests).
    public func startLocalServer(port: UInt16 = 48123) async throws -> UInt16 {
        if isServerRunning && boundPort != 0 {
            return boundPort
        }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort: NWEndpoint.Port = port == 0 ? .any : (NWEndpoint.Port(rawValue: port) ?? .any)
        let newListener = try NWListener(using: params, on: nwPort)

        return try await withCheckedThrowingContinuation { continuation in
            final class ResumeGuard: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                func tryClaim() -> Bool {
                    lock.withLock {
                        guard !resumed else { return false }
                        resumed = true
                        return true
                    }
                }
            }
            let guardBox = ResumeGuard()
            newListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let actualPort = newListener.port?.rawValue ?? port
                    self.lock.withLock {
                        self.boundPort = actualPort
                        self.isServerRunning = true
                    }
                    DispatchQueue.main.async {
                        self.boundPort = actualPort
                        self.isServerRunning = true
                    }
                    if guardBox.tryClaim() {
                        continuation.resume(returning: actualPort)
                    }
                case .failed(let err):
                    if guardBox.tryClaim() {
                        continuation.resume(throwing: err)
                    }
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }

            self.listener = newListener
            newListener.start(queue: serverQueue)
        }
    }

    public func stopLocalServer() {
        listener?.cancel()
        listener = nil
        lock.lock()
        isServerRunning = false
        boundPort = 0
        lock.unlock()
    }

    // MARK: - Publishing

    public func publish(
        fileURL: URL,
        title: String,
        kind: CaptureKind,
        settings: AppSettings,
        passwordOverride: String? = nil,
        expiryOverride: CloudExpiryOption? = nil,
        tags: [String] = []
    ) async throws -> CloudSharedItem {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw CloudShareError.fileMissing
        }

        let password = passwordOverride ?? settings.cloudDefaultPassword
        let expiry = expiryOverride ?? settings.cloudDefaultExpiry

        switch settings.cloudProvider {
        case .localShareServer:
            let port: UInt16
            if isServerRunning && boundPort > 0 {
                port = boundPort
            } else {
                port = try await startLocalServer(port: settings.cloudServerPort)
            }
            return try publishLocally(
                fileURL: fileURL,
                title: title,
                kind: kind,
                port: port,
                password: password.isEmpty ? nil : password,
                expiry: expiry,
                tags: tags
            )

        case .customEndpoint:
            return try await uploadToCustomEndpoint(
                fileURL: fileURL,
                title: title,
                kind: kind,
                endpointString: settings.cloudCustomEndpointURL,
                authHeader: settings.cloudCustomAuthHeader,
                tags: tags
            )

        case .syncedFolder:
            return try publishToSyncedFolder(
                fileURL: fileURL,
                title: title,
                kind: kind,
                folderPath: settings.cloudSyncedFolderPath,
                tags: tags
            )
        }
    }

    public func publishLocally(
        fileURL: URL,
        title: String,
        kind: CaptureKind,
        port: UInt16,
        password: String? = nil,
        expiry: CloudExpiryOption = .never,
        customExpiresAt: Date? = nil,
        tags: [String] = []
    ) throws -> CloudSharedItem {
        let shareID = Self.randomShortID()
        let ext = fileURL.pathExtension.isEmpty ? "png" : fileURL.pathExtension
        let storedURL = storageDirectory.appendingPathComponent("\(shareID).\(ext)")
        if FileManager.default.fileExists(atPath: storedURL.path) {
            try FileManager.default.removeItem(at: storedURL)
        }
        try FileManager.default.copyItem(at: fileURL, to: storedURL)

        let expiresAt: Date?
        if let customExpiresAt {
            expiresAt = customExpiresAt
        } else if let seconds = expiry.durationSeconds {
            expiresAt = Date().addingTimeInterval(seconds)
        } else {
            expiresAt = nil
        }

        let hash = password.flatMap { $0.isEmpty ? nil : Self.sha256($0) }
        let urlString = "http://127.0.0.1:\(port)/s/\(shareID)"
        let item = CloudSharedItem(
            id: shareID,
            title: title,
            kind: kind,
            localFilePath: storedURL.path,
            mimeType: Self.mimeType(forExtension: ext),
            shareURL: urlString,
            createdAt: Date(),
            expiresAt: expiresAt,
            selfDestructAfterOneView: expiry == .afterOneView,
            viewCount: 0,
            passwordHash: hash,
            tags: tags,
            comments: []
        )

        lock.lock()
        sharedItems.insert(item, at: 0)
        saveIndexLocked()
        lock.unlock()

        return item
    }

    public func revokeShare(id: String) {
        lock.lock()
        if let idx = sharedItems.firstIndex(where: { $0.id == id }) {
            let removed = sharedItems.remove(at: idx)
            try? FileManager.default.removeItem(atPath: removed.localFilePath)
            saveIndexLocked()
        }
        lock.unlock()
    }

    public func addComment(to shareID: String, author: String, body: String, timestampSeconds: Double? = nil) {
        lock.lock()
        if let idx = sharedItems.firstIndex(where: { $0.id == shareID }) {
            sharedItems[idx].comments.append(
                CloudComment(author: author, body: body, timestampSeconds: timestampSeconds)
            )
            saveIndexLocked()
        }
        lock.unlock()
    }

    // MARK: - Custom HTTP & Synced Folder Providers

    private func uploadToCustomEndpoint(
        fileURL: URL,
        title: String,
        kind: CaptureKind,
        endpointString: String,
        authHeader: String,
        tags: [String]
    ) async throws -> CloudSharedItem {
        guard let url = URL(string: endpointString), url.scheme?.hasPrefix("http") == true else {
            throw CloudShareError.invalidEndpoint
        }

        let fileData = try Data(contentsOf: fileURL)
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !authHeader.isEmpty {
            request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        }

        var body = Data()
        let filename = fileURL.lastPathComponent
        let mime = Self.mimeType(forExtension: fileURL.pathExtension)
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mime)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CloudShareError.uploadFailed("HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }

        var remoteURL = endpointString
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let u = json["url"] as? String ?? json["link"] as? String ?? (json["data"] as? [String: Any])?["url"] as? String {
                remoteURL = u
            }
        } else if let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  str.hasPrefix("http") {
            remoteURL = str
        }

        let item = CloudSharedItem(
            id: Self.randomShortID(),
            title: title,
            kind: kind,
            localFilePath: fileURL.path,
            mimeType: mime,
            shareURL: remoteURL,
            createdAt: Date(),
            expiresAt: nil,
            selfDestructAfterOneView: false,
            viewCount: 0,
            passwordHash: nil,
            tags: tags,
            comments: []
        )
        lock.withLock {
            sharedItems.insert(item, at: 0)
            saveIndexLocked()
        }
        return item
    }

    private func publishToSyncedFolder(
        fileURL: URL,
        title: String,
        kind: CaptureKind,
        folderPath: String,
        tags: [String]
    ) throws -> CloudSharedItem {
        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let ext = fileURL.pathExtension.isEmpty ? "png" : fileURL.pathExtension
        let safeTitle = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        let destURL = folderURL.appendingPathComponent("\(safeTitle).\(ext)")
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: fileURL, to: destURL)

        let item = CloudSharedItem(
            id: Self.randomShortID(),
            title: title,
            kind: kind,
            localFilePath: destURL.path,
            mimeType: Self.mimeType(forExtension: ext),
            shareURL: destURL.absoluteString,
            createdAt: Date(),
            expiresAt: nil,
            selfDestructAfterOneView: false,
            viewCount: 0,
            passwordHash: nil,
            tags: tags,
            comments: []
        )
        lock.withLock {
            sharedItems.insert(item, at: 0)
            saveIndexLocked()
        }
        return item
    }

    // MARK: - HTTP Connection Handling

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: serverQueue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data, let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let responseData = self.routeHTTPRequest(requestText)
            connection.send(content: responseData, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    private func routeHTTPRequest(_ raw: String) -> Data {
        let lines = raw.components(separatedBy: "\r\n")
        guard let firstLine = lines.first else {
            return makeHTTPResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
        }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            return makeHTTPResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
        }

        let target = String(parts[1])
        let urlComponents = URLComponents(string: "http://localhost\(target)")
        let path = urlComponents?.path ?? "/"
        var query: [String: String] = [:]
        for item in urlComponents?.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        // Routes:
        // GET /s/<id>        -> ChengYing-style HTML viewer (or password gate / 410 Gone)
        // GET /media/<id>    -> Raw PNG/MP4/GIF bytes (checks ?pwd= or X-ChengYing-Password header)
        let pathComponents = path.split(separator: "/").map(String.init)
        guard pathComponents.count == 2 else {
            return makeHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("澄影分享 Share Not Found".utf8))
        }

        let route = pathComponents[0]
        let shareID = pathComponents[1]

        lock.lock()
        guard let idx = sharedItems.firstIndex(where: { $0.id == shareID }) else {
            lock.unlock()
            return makeHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Share link not found".utf8))
        }
        var item = sharedItems[idx]

        // Check expiration BEFORE serving
        if let exp = item.expiresAt, Date() >= exp {
            lock.unlock()
            return makeHTTPResponse(status: "410 Gone", contentType: "text/html; charset=utf-8", body: Data("<html><body style='background:#09090B;color:#fff;font-family:-apple-system;display:grid;place-items:center;height:100vh'><div><h2>该澄影分享链接已过期。</h2></div></body></html>".utf8))
        }
        if item.selfDestructAfterOneView && item.viewCount >= 1 {
            lock.unlock()
            return makeHTTPResponse(status: "410 Gone", contentType: "text/html; charset=utf-8", body: Data("<html><body style='background:#09090B;color:#fff;font-family:-apple-system;display:grid;place-items:center;height:100vh'><div><h2>该内容已阅后即焚。</h2></div></body></html>".utf8))
        }

        let suppliedPassword = query["pwd"] ?? headers["x-chengying-password"]
        let isAuthorized: Bool
        if let expectedHash = item.passwordHash {
            if let supplied = suppliedPassword, Self.sha256(supplied) == expectedHash {
                isAuthorized = true
            } else {
                isAuthorized = false
            }
        } else {
            isAuthorized = true
        }

        if route == "s" {
            lock.unlock()
            let html = renderViewerHTML(item: item, unlocked: isAuthorized, pwdQuery: suppliedPassword)
            return makeHTTPResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8))
        }

        if route == "media" {
            if !isAuthorized {
                lock.unlock()
                return makeHTTPResponse(status: "401 Unauthorized", contentType: "text/plain", body: Data("Password required".utf8))
            }
            guard let fileData = try? Data(contentsOf: URL(fileURLWithPath: item.localFilePath)) else {
                lock.unlock()
                return makeHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Media missing".utf8))
            }
            item.viewCount += 1
            sharedItems[idx] = item
            saveIndexLocked()
            lock.unlock()
            return makeHTTPResponse(status: "200 OK", contentType: item.mimeType, body: fileData)
        }

        lock.unlock()
        return makeHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
    }

    private func makeHTTPResponse(status: String, contentType: String, body: Data) -> Data {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        var data = Data(header.utf8)
        data.append(body)
        return data
    }

    private func renderViewerHTML(item: CloudSharedItem, unlocked: Bool, pwdQuery: String?) -> String {
        let escapedTitle = item.title
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let mediaPath: String
        if let pwdQuery, !pwdQuery.isEmpty {
            let encoded = pwdQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            mediaPath = "/media/\(item.id)?pwd=\(encoded)"
        } else {
            mediaPath = "/media/\(item.id)"
        }

        if !unlocked {
            return """
            <!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><title>\(escapedTitle) — 澄影 · 局域网分享</title>
            <style>body{margin:0;background:#09090B;color:#F8FAFC;font-family:-apple-system,BlinkMacSystemFont,sans-serif;display:grid;place-items:center;min-height:100vh}
            .card{background:#18181B;border:1px solid #27272A;border-radius:16px;padding:32px;width:340px;box-shadow:0 24px 60px rgba(0,0,0,.5)}
            input{width:100%;box-sizing:border-box;padding:10px 12px;border-radius:10px;border:1px solid #3F3F46;background:#09090B;color:#fff;margin:14px 0}
            button{width:100%;padding:10px;border-radius:10px;border:0;background:#2563EB;color:#fff;font-weight:600;cursor:pointer}</style></head>
            <body><div class="card"><h3 style="margin:0 0 6px">需要密码访问</h3>
            <p style="margin:0;color:#A1A1AA;font-size:14px">请输入密码以查看 \(escapedTitle)</p>
            <form method="GET"><input type="password" name="pwd" placeholder="访问密码" autofocus required><button type="submit">解锁查看</button></form></div></body></html>
            """
        }

        let mediaTag: String
        if item.kind == .video {
            mediaTag = "<video controls autoplay playsinline style=\"max-width:100%;max-height:78vh;border-radius:12px;box-shadow:0 24px 60px rgba(0,0,0,.55)\" src=\"\(mediaPath)\"></video>"
        } else {
            mediaTag = "<img style=\"max-width:100%;max-height:78vh;border-radius:12px;box-shadow:0 24px 60px rgba(0,0,0,.55)\" src=\"\(mediaPath)\" alt=\"\(escapedTitle)\">"
        }

        return """
        <!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><title>\(escapedTitle) — 澄影 · 局域网分享</title>
        <style>body{margin:0;background:#09090B;color:#F8FAFC;font-family:-apple-system,BlinkMacSystemFont,sans-serif}
        header{display:flex;justify-content:space-between;align-items:center;padding:16px 28px;border-bottom:1px solid #27272A;background:rgba(24,24,27,.85)}
        .btn{background:#2563EB;color:#fff;text-decoration:none;padding:8px 16px;border-radius:999px;font-weight:600;font-size:13px}
        main{display:flex;flex-direction:column;align-items:center;justify-content:center;padding:32px}</style></head>
        <body><header><div><strong>澄影 · 局域网分享</strong> · <span style="color:#A1A1AA">\(escapedTitle)</span></div>
        <a class="btn" href="\(mediaPath)" download>下载原文件</a></header>
        <main>\(mediaTag)</main></body></html>
        """
    }

    // MARK: - Persistence & Helpers

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexFileURL),
              let decoded = try? JSONDecoder().decode([CloudSharedItem].self, from: data) else {
            sharedItems = []
            return
        }
        sharedItems = decoded
    }

    private func saveIndexLocked() {
        if let data = try? JSONEncoder().encode(sharedItems) {
            try? data.write(to: indexFileURL, options: .atomic)
        }
    }

    public static func sha256(_ string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func randomShortID() -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<8).map { _ in chars.randomElement()! })
    }

    private static func mimeType(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "tiff", "tif": return "image/tiff"
        case "heic": return "image/heic"
        case "pdf": return "application/pdf"
        default: return "application/octet-stream"
        }
    }
}
