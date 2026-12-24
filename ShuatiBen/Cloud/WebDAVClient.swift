import Foundation
import Security

// MARK: - 坚果云 WebDAV 配置

/// iOS 版云同步后端：坚果云 WebDAV（网页 / 安卓仍走 CloudBase，等其恢复）。
/// 同步文件固定放在坚果云「刷题本同步/shuati-sync.json」，
/// 文件内容与旧 CloudBase 文档同构：{uid, payload, data:{}, updatedAt, version, device}，
/// payload 仍是 qb.* 键的 JSON 字符串，记录格式不变。
enum JianguoyunConfig {
    static let baseURL = "https://dav.jianguoyun.com/dav/"
    static let folderName = "刷题本同步"
    static let fileName = "shuati-sync.json"

    static var folderURL: URL {
        URL(string: baseURL + encode(folderName) + "/")!
    }

    static var fileURL: URL {
        URL(string: baseURL + encode(folderName) + "/" + encode(fileName))!
    }

    private static func encode(_ component: String) -> String {
        component.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? component
    }
}

// MARK: - 数据模型

struct CloudUser: Codable, Equatable {
    /// 坚果云账号（邮箱或手机号），同时作为同步元数据里的 uid 标识。
    var uid: String
    var email: String = ""
    var username: String = ""
    var displayName: String = ""
}

/// 坚果云上的同步文件。rawJSONString 保留整份文件内容，
/// 供 SyncEngine 做与旧版相同的多形态兼容解析。
struct CloudDocument {
    var id: String?
    var openid: String?
    var uid: String?
    var payload: String?
    var updatedAt: Int64 = 0
    var device: String?
    var rawJSONString: String = "{}"
}

// MARK: - 错误（中文友好信息）

enum WebDAVError: LocalizedError {
    case notLoggedIn
    case authFailed
    case quotaExceeded
    case timeout
    case network(String)
    case http(status: Int)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn:
            return "尚未登录坚果云，请先登录后再同步。"
        case .authFailed:
            return "坚果云账号或应用密码不正确。请检查账号，并确认填的是应用密码（不是登录密码）：应用密码在坚果云网页「账户信息—安全选项」里生成。记录还在本机，不会丢。"
        case .quotaExceeded:
            return "坚果云空间或本月上传流量已用完，同步失败。记录还在本机，请清理坚果云空间或下月再试。"
        case .timeout:
            return "请求超时：坚果云长时间没有响应。记录还在本机，请检查网络后重试。"
        case .network(let detail):
            return detail.isEmpty
                ? "网络连接失败。记录还在本机，联网后会自动同步，也可以稍后手动重试。"
                : "网络连接失败：\(detail) 记录还在本机，联网后会自动同步。"
        case .http(let status):
            return "坚果云请求失败（HTTP \(status)）。记录还在本机，请稍后重试。"
        case .invalidResponse(let detail):
            return detail.isEmpty ? "坚果云返回了无法识别的数据。记录还在本机，请稍后重试。" : detail
        }
    }

    var isAuthError: Bool {
        switch self {
        case .authFailed, .notLoggedIn:
            return true
        default:
            return false
        }
    }
}

// MARK: - Keychain 凭证存储

/// 坚果云账号 + 应用密码存 Keychain，不进 UserDefaults、不进备份、不进日志。
private enum CredentialStore {
    private static let service = "com.dashuyu.shuati.jianguoyun"
    private static let accountKey = "webdav-credentials"

    struct Credentials: Codable {
        var account: String
        var appPassword: String
    }

    static func save(_ credentials: Credentials) {
        guard let data = try? JSONEncoder().encode(credentials) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load() -> Credentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - WebDAV 客户端

/// 坚果云 WebDAV 客户端：Basic Auth（账号 + 应用密码）。
/// 登录 = 用凭证发一次 PROPFIND 验证；同步 = GET / PUT 固定路径的 JSON 文件。
final class WebDAVClient {
    private var credentials: CredentialStore.Credentials?
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
        credentials = CredentialStore.load()
    }

    var hasCredentials: Bool { credentials != nil }

    /// 本机已保存凭证时恢复登录态（不联网验证，同步时再验）。
    func restoredUser() -> CloudUser? {
        guard let credentials else { return nil }
        return Self.user(forAccount: credentials.account)
    }

    /// 验证账号 + 应用密码，成功后存 Keychain。
    func signIn(account: String, appPassword: String) async throws -> CloudUser {
        let candidate = CredentialStore.Credentials(account: account, appPassword: appPassword)
        // PROPFIND 根目录验证凭证：207 成功，401 账号或应用密码错。
        var request = makeRequest(url: URL(string: JianguoyunConfig.baseURL)!, method: "PROPFIND",
                                  credentials: candidate)
        request.setValue("0", forHTTPHeaderField: "Depth")
        let (_, status) = try await perform(request)
        switch status {
        case 200, 207:
            credentials = candidate
            CredentialStore.save(candidate)
            return Self.user(forAccount: account)
        case 401, 403:
            throw WebDAVError.authFailed
        default:
            throw WebDAVError.http(status: status)
        }
    }

    func signOut() {
        credentials = nil
        CredentialStore.clear()
    }

    /// 凭证失效（应用密码被删等）时清掉，避免一直拿错密码重试。
    func clearCredentials() {
        signOut()
    }

    /// 读取云端同步文件；文件不存在（404）返回 nil，视为云端暂无记录。
    func fetchDocument() async throws -> CloudDocument? {
        let request = try makeRequest(url: JianguoyunConfig.fileURL, method: "GET")
        let (data, status) = try await perform(request)
        switch status {
        case 200:
            return Self.parseDocument(data)
        case 404, 409:
            // 坚果云对不存在的目录下文件返回 409 而非 404，同样视为云端暂无记录。
            return nil
        case 401, 403:
            throw WebDAVError.authFailed
        default:
            throw WebDAVError.http(status: status)
        }
    }

    /// 上传同步文件：先 MKCOL 确保目录存在（已存在返回 405，容错），再 PUT 覆盖。
    func uploadDocument(fields: [String: Any]) async throws {
        let mkcol = try makeRequest(url: JianguoyunConfig.folderURL, method: "MKCOL")
        let (_, mkcolStatus) = try await perform(mkcol)
        switch mkcolStatus {
        case 201, 200, 204, 405, 409:
            // 201 新建成功；405 目录已存在；409 父级异常时继续尝试 PUT，由 PUT 结果定论。
            break
        case 401, 403:
            throw WebDAVError.authFailed
        case 507:
            throw WebDAVError.quotaExceeded
        default:
            throw WebDAVError.http(status: mkcolStatus)
        }

        let body = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        var put = try makeRequest(url: JianguoyunConfig.fileURL, method: "PUT")
        put.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        put.httpBody = body
        let (_, putStatus) = try await perform(put)
        switch putStatus {
        case 200, 201, 204:
            return
        case 401, 403:
            throw WebDAVError.authFailed
        case 507:
            throw WebDAVError.quotaExceeded
        default:
            throw WebDAVError.http(status: putStatus)
        }
    }

    // MARK: 内部

    private static func user(forAccount account: String) -> CloudUser {
        CloudUser(
            uid: account,
            email: account.contains("@") ? account : "",
            username: account,
            displayName: account
        )
    }

    private func makeRequest(url: URL, method: String) throws -> URLRequest {
        guard let credentials else { throw WebDAVError.notLoggedIn }
        return makeRequest(url: url, method: method, credentials: credentials)
    }

    private func makeRequest(url: URL, method: String,
                             credentials: CredentialStore.Credentials) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        let token = Data("\(credentials.account):\(credentials.appPassword)".utf8)
            .base64EncodedString()
        request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("ShuatiBen iOS", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw WebDAVError.invalidResponse("坚果云返回了无法识别的响应。记录还在本机，请稍后重试。")
            }
            return (data, http.statusCode)
        } catch let error as WebDAVError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .timedOut:
                throw WebDAVError.timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost,
                 .cannotFindHost, .dnsLookupFailed, .dataNotAllowed:
                throw WebDAVError.network("")
            default:
                throw WebDAVError.network(String(error.localizedDescription.prefix(80)))
            }
        } catch {
            throw WebDAVError.network(String(error.localizedDescription.prefix(80)))
        }
    }

    private static func parseDocument(_ data: Data) -> CloudDocument {
        let raw = String(data: data, encoding: .utf8) ?? "{}"
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let updatedAt: Int64
        if let number = object["updatedAt"] as? NSNumber {
            updatedAt = number.int64Value
        } else if let text = object["updatedAt"] as? String {
            updatedAt = Int64(text) ?? 0
        } else {
            updatedAt = 0
        }
        return CloudDocument(
            id: JianguoyunConfig.folderName + "/" + JianguoyunConfig.fileName,
            openid: nil,
            uid: object["uid"] as? String,
            payload: object["payload"] as? String,
            updatedAt: updatedAt,
            device: object["device"] as? String,
            rawJSONString: raw
        )
    }
}
