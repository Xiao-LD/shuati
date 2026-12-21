import Foundation
import Security

// MARK: - 配置（与网页版 cloud-sync.js 同一环境 / 同一集合）

enum CloudBaseConfig {
    static let envID = "shuati-d3go3hnb478099a8f"
    static let region = "ap-shanghai"
    /// Publishable Key（前端公开密钥），与网页版 ACCESS_KEY 一致。
    static let publishableKey = "eyJhbGciOiJSUzI1NiIsImtpZCI6Ijg2NjQzMGJmLWQxOTUtNDkyYS1iYjBhLWRkZmY3ZjNjNzFmYyJ9.eyJpc3MiOiJodHRwczovL3NodWF0aS1kM2dvM2huYjQ3ODA5OWE4Zi5hcC1zaGFuZ2hhaS50Y2ItYXBpLnRlbmNlbnRjbG91ZGFwaS5jb20iLCJzdWIiOiJhbm9uIiwiYXVkIjoic2h1YXRpLWQzZ28zaG5iNDc4MDk5YThmIiwiZXhwIjo0MTAxNTMzNjg1LCJpYXQiOjE3OTc4NTA0ODUsIm5vbmNlIjoiWTdicjdibFRRVjZIT3p6S1VIbnFYdyIsImF0X2hhc2giOiJZN2JyN2JsVFFWNkhPenpLVUhucVh3IiwibmFtZSI6IkFub255bW91cyIsInNjb3BlIjoiYW5vbnltb3VzIiwicHJvamVjdF9pZCI6InNodWF0aS1kM2dvM2huYjQ3ODA5OWE4ZiIsIm1ldGEiOnsicGxhdGZvcm0iOiJQdWJsaXNoYWJsZUtleSJ9LCJyb2xlIjoiYW5vbiIsImlzX2Fub255bW91cyI6dHJ1ZSwiYXBwX21ldGFkYXRhIjp7InByb3ZpZGVyIjoiYW5vbnltb3VzIiwicHJvdmlkZXJzIjpbImFub255bW91cyJdfSwidXNlcl9tZXRhZGF0YSI6eyJuYW1lIjoiQW5vbnltb3VzIn0sInVzZXJfdHlwZSI6IiIsImNsaWVudF90eXBlIjoiY2xpZW50X3VzZXIiLCJpc19zeXN0ZW1fYWRtaW4iOmZhbHNlfQ.CdoWP5jwtxN2k3U4yvWbR2ETgE56-Z8NC4j6SvvJUt25yJtrOEsS84gwO0DfSoQ87F-JmQOvQO5O5Rv5iyC-a6RzfXz6FguVX0FLb3RTYtSlxzOn2y1tjKKZNOeWnrB3reAiljI-z5W6HWgDZuhjGl6-C9Z4WEqvB-50NioLl4Ry7hPQJPrhvkk-f6Xk_4w1qlu2x1-itxWMnwTQpeAhu3cXmN0vXpufCUsiIFBodGRyiZEFsqST6-a7AVlrSvfhg81AlQz3sG1EcBqdZmECCPZUbgB1GDy7izjI1zsAsfQivHAj0DelBqqOy5gq-HVx7wMFh41fUESmn76gUc4JFw"
    static let collection = "sync"

    /// Auth 域：SDK 3.11.4 实际请求 https://{env}.api.tcloudbasegateway.com/auth
    /// （实测 tcb-api.tencentcloudapi.com 域名在 PG 环境返回 SDK_UPGRADE_REQUIRED，
    /// 且响应无 token，是「登录未返回有效凭据」的根源）。
    static var authBaseURL: String {
        "https://\(envID).api.tcloudbasegateway.com/auth"
    }

    /// 数据库网关：https://{env}.api.tcloudbasegateway.com/v1
    /// + /database/instances/(default)/databases/(default)/collections/{collection}/documents
    static var documentsURL: String {
        "https://\(envID).api.tcloudbasegateway.com/v1/database/instances/(default)/databases/(default)/collections/\(collection)/documents"
    }
}

// MARK: - 数据模型

struct CloudUser: Codable, Equatable {
    var uid: String
    var email: String = ""
    var username: String = ""
    var displayName: String = ""
}

struct CloudSession: Codable {
    var accessToken: String
    var refreshToken: String?
    /// access_token 过期时刻（Unix 秒）；未知时为 nil，靠 401 后刷新兜底。
    var expiresAt: TimeInterval?
    var user: CloudUser?
}

/// sync 集合中的一份文档。rawJSONString 保留整份原始文档，
/// 供 SyncEngine 做与网页版 normalizeCloudData 相同的多形态兼容解析。
struct CloudDocument {
    var id: String?
    var openid: String?
    var uid: String?
    var payload: String?
    var updatedAt: Int64 = 0
    var device: String?
    var rawJSONString: String = "{}"
}

/// 邮箱验证码发送结果：verification_id 是校验验证码时必须带上的凭据，
/// isUser 表示该邮箱是否已注册（决定校验后走 signin 还是 signup）。
struct VerificationChallenge {
    var verificationID: String
    var isUser: Bool?
    var email: String
}

// MARK: - 错误（中文友好信息）

enum CloudBaseError: LocalizedError {
    case notLoggedIn
    case authExpired
    case invalidCredentials(String)
    case userNotFound(String)
    case verificationCode(String)
    case captcha(String)
    case rateLimited(String)
    case permissionDenied(String)
    case timeout
    case network(String)
    case http(status: Int, code: String, message: String)
    case server(code: String, message: String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn:
            return "尚未登录，请先登录后再同步。"
        case .authExpired:
            return "登录已失效，请重新登录。"
        case .invalidCredentials(let detail):
            return detail.isEmpty ? "用户名或密码不正确，请重新输入。" : detail
        case .userNotFound(let detail):
            return detail.isEmpty
                ? "账号不存在或密码不正确，请检查用户名和密码；没有账号请联系管理员在控制台新建（无需邮箱）。"
                : detail
        case .verificationCode(let detail):
            return detail.isEmpty ? "验证码不正确或已过期，请重新发送后再试。" : detail
        case .captcha:
            return "触发了人机验证（多次登录失败后会出现）：请等几分钟再试，或换个网络重试；确认密码无误再点登录，避免继续触发。"
        case .rateLimited:
            return "发送太频繁或已达今日发送限额，请过一会儿再试。"
        case .permissionDenied:
            return "云端数据库权限未生效：请确认 sync 集合权限已改为「读取和修改本人数据」，改完等 1–2 分钟再试。"
        case .timeout:
            return "请求超时：云端服务长时间没有响应，请检查网络后重试。"
        case .network(let detail):
            return detail.isEmpty ? "网络连接失败，请检查网络后重试。" : "网络连接失败：\(detail)"
        case .http(let status, let code, let message):
            let tail = message.isEmpty ? code : message
            return "云端请求失败（HTTP \(status)）" + (tail.isEmpty ? "，请稍后重试。" : "：\(String(tail.prefix(120)))")
        case .server(let code, let message):
            let tail = message.isEmpty ? code : message
            return "云端请求失败" + (tail.isEmpty ? "，请稍后重试。" : "：\(String(tail.prefix(120)))")
        case .invalidResponse(let detail):
            return detail.isEmpty ? "云端返回了无法识别的数据，请稍后重试。" : detail
        }
    }

    /// 鉴权失效（被挤下线 / token 作废），区别于数据库权限问题。
    var isAuthError: Bool {
        switch self {
        case .authExpired, .notLoggedIn:
            return true
        case .http(let status, let code, let message):
            if status == 401 { return true }
            return CloudBaseError.looksLikeAuthFailure(code + " " + message)
        case .server(let code, let message):
            return CloudBaseError.looksLikeAuthFailure(code + " " + message)
        default:
            return false
        }
    }

    /// 端点不存在 / 不支持时才允许换一条路重试；
    /// 密码错、验证码错等绝不换路重试，避免触发人机验证或锁号。
    var isRouteMissing: Bool {
        switch self {
        case .http(let status, let code, _):
            if status == 404 || status == 405 || status == 501 { return true }
            let c = code.lowercased()
            return c.contains("unimplemented") || c.contains("method_not_allowed")
        case .server(let code, _):
            let c = code.lowercased()
            return c.contains("unimplemented") || c.contains("method_not_allowed")
        default:
            return false
        }
    }

    static func looksLikeAuthFailure(_ text: String) -> Bool {
        let all = text.lowercased()
        if all.contains("permission") || all.contains("无权限") { return false }
        let needles = [
            "invalid_token", "invalid token", "token_expired", "token expired",
            "refresh_token", "session_expired", "session expired", "jwt expired",
            "credentials_error", "unauthenticated", "unauthorized",
            "登录过期", "登录失效", "令牌过期", "令牌失效",
        ]
        return needles.contains { all.contains($0) }
    }

    /// 把服务端 code/message 映射成友好错误（规则与网页版 friendlyError 对齐）。
    static func friendly(status: Int, code: String, message: String) -> CloudBaseError {
        let all = (code + " " + message).lowercased()
        if all.contains("captcha") { return .captcha(message) }
        if (all.contains("verification") || all.contains("验证码"))
            && (all.contains("invalid") || all.contains("expired") || all.contains("error")
                || all.contains("不正确") || all.contains("过期") || all.contains("错误")) {
            return .verificationCode("")
        }
        if all.contains("user_not_found") || all.contains("用户不存在") || all.contains("账号不存在") {
            return .userNotFound("")
        }
        if all.contains("invalid_username_or_password") || all.contains("invalid_credentials") || all.contains("invalid_password")
            || all.contains("password_incorrect") || all.contains("密码错误") || all.contains("凭据无效") {
            return .invalidCredentials("")
        }
        if all.contains("rate") || all.contains("too many") || all.contains("频繁")
            || all.contains("限额") || all.contains("quota") || status == 429 {
            return .rateLimited(message)
        }
        if all.contains("database_permission") || all.contains("permission_denied")
            || all.contains("无权限") {
            return .permissionDenied(message)
        }
        if status == 401 || looksLikeAuthFailure(all) {
            return .authExpired
        }
        if status != 0 {
            return .http(status: status, code: code, message: message)
        }
        return .server(code: code, message: message)
    }
}

// MARK: - Keychain（token 只存 Keychain，不进 UserDefaults / 不存密码）

private enum KeychainStore {
    private static let service = "com.dashuyu.shuati.cloudbase"
    private static let account = "session"

    static func save(_ data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func load() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - 低层 HTTP 客户端

/// CloudBase Auth + 文档数据库网关的原生 HTTP 实现（无第三方 SDK）。
/// 端点依据：网页版所用 @cloudbase/js-sdk 3.11.4 浏览器包的实际请求；
/// 不确定处标 TODO-VERIFY 并做多路兜底（仅端点缺失时换路，凭据错误不换路）。
@MainActor
final class CloudBaseClient {
    private(set) var session: CloudSession?
    private var pendingVerification: VerificationChallenge?
    private let urlSession: URLSession
    private static let deviceID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

    var hasSession: Bool { session != nil }
    var sessionUser: CloudUser? { session?.user }

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        urlSession = URLSession(configuration: config)
        if let data = KeychainStore.load(),
           let restored = try? JSONDecoder().decode(CloudSession.self, from: data) {
            session = restored
        }
    }

    private func persistSession() {
        if let session, let data = try? JSONEncoder().encode(session) {
            KeychainStore.save(data)
        } else {
            KeychainStore.delete()
        }
    }

    func clearSession() {
        session = nil
        pendingVerification = nil
        KeychainStore.delete()
    }

    // MARK: 登录（用户名/邮箱 + 密码）

    /// 与网页版 signInWithPassword 等价：identity 含 @ 按邮箱、否则按用户名，
    /// SDK 内部统一以 username 字段提交到 POST /auth/v1/signin。
    func signIn(identity: String, password: String) async throws -> CloudUser {
        // 主路：SDK 3.11.4 实际端点。
        do {
            let json = try await authRequest(
                path: "/v1/signin",
                body: ["username": identity, "password": password],
                authorized: false
            )
            return try await finishSignIn(json: json, fallbackIdentity: identity)
        } catch let error as CloudBaseError where error.isRouteMissing {
            // TODO-VERIFY: 兜底路 1 —— OAuth2 密码模式。
            do {
                let json = try await authRequest(
                    path: "/v1/token",
                    body: [
                        "grant_type": "password",
                        "username": identity,
                        "password": password,
                        "client_id": CloudBaseConfig.envID,
                        "client_secret": "",
                    ],
                    authorized: false
                )
                return try await finishSignIn(json: json, fallbackIdentity: identity)
            } catch let fallbackError as CloudBaseError where fallbackError.isRouteMissing {
                // TODO-VERIFY: 兜底路 2 —— v2 用户名登录端点。
                let json = try await authRequest(
                    path: "/v2/signin/username",
                    body: ["username": identity, "password": password],
                    authorized: false
                )
                return try await finishSignIn(json: json, fallbackIdentity: identity)
            }
        }
    }

    // MARK: 邮箱验证码

    /// 与网页版 signInWithOtp({email, options:{shouldCreateUser:true}}) 等价：
    /// POST /auth/v1/verification {email, usage:"email"}，
    /// 返回 verification_id 与 is_user，校验时必须带回。
    @discardableResult
    func sendEmailCode(email: String) async throws -> VerificationChallenge {
        do {
            let json = try await authRequest(
                path: "/v1/verification",
                body: ["email": email, "usage": "email"],
                authorized: false
            )
            let challenge = Self.parseVerificationChallenge(json, email: email)
            pendingVerification = challenge
            return challenge
        } catch let error as CloudBaseError where error.isRouteMissing {
            // TODO-VERIFY: v2 验证码端点字段形态未实测，仅作端点缺失兜底。
            let json = try await authRequest(
                path: "/v2/signin/verificationcode",
                body: ["email": email, "usage": "email"],
                authorized: false
            )
            let challenge = Self.parseVerificationChallenge(json, email: email)
            pendingVerification = challenge
            return challenge
        }
    }

    /// 校验验证码并登录：先 /v1/verification/verify 换 verification_token，
    /// 老用户走 /v1/signin、新邮箱走 /v1/signup（shouldCreateUser 语义，与网页版一致）。
    func signInWithEmailCode(email: String, code: String) async throws -> CloudUser {
        let challenge = (pendingVerification?.email == email) ? pendingVerification : nil
        guard let challenge, !challenge.verificationID.isEmpty else {
            // TODO-VERIFY: 没有 verification_id 时尝试 v2 一步校验端点。
            let json = try await authRequest(
                path: "/v2/signin/verificationcode",
                body: ["email": email, "verification_code": code, "code": code],
                authorized: false
            )
            return try await finishSignIn(json: json, fallbackIdentity: email)
        }

        let verifyJSON = try await authRequest(
            path: "/v1/verification/verify",
            body: ["verification_id": challenge.verificationID, "verification_code": code],
            authorized: false
        )
        // 个别形态下 verify 直接返回 session。
        if Self.extractSession(verifyJSON) != nil {
            return try await finishSignIn(json: verifyJSON, fallbackIdentity: email)
        }
        guard let token = Self.stringValue(verifyJSON, keys: ["verification_token", "verificationToken", "token"]) else {
            throw CloudBaseError.invalidResponse("验证码校验未返回登录凭据，请重新发送验证码后再试。")
        }

        if challenge.isUser == false {
            let json = try await authRequest(
                path: "/v1/signup",
                body: ["email": email, "verification_token": token],
                authorized: false
            )
            return try await finishSignIn(json: json, fallbackIdentity: email)
        }
        do {
            let json = try await authRequest(
                path: "/v1/signin",
                body: ["username": email, "verification_token": token],
                authorized: false
            )
            return try await finishSignIn(json: json, fallbackIdentity: email)
        } catch let error as CloudBaseError {
            // is_user 未知且账号其实不存在时，改走注册（shouldCreateUser）。
            if challenge.isUser == nil {
                if case .userNotFound = error {
                    let json = try await authRequest(
                        path: "/v1/signup",
                        body: ["email": email, "verification_token": token],
                        authorized: false
                    )
                    return try await finishSignIn(json: json, fallbackIdentity: email)
                }
            }
            throw error
        }
    }

    /// 登录响应落 session，再拉 /v1/user/me 补全 uid/email/username。
    private func finishSignIn(json: [String: Any], fallbackIdentity: String) async throws -> CloudUser {
        guard var newSession = Self.extractSession(json) else {
            throw CloudBaseError.invalidResponse("登录未返回有效凭据，请重试。")
        }
        if newSession.user == nil {
            newSession.user = Self.extractUser(json)
        }
        session = newSession
        persistSession()
        pendingVerification = nil

        if let me = try? await currentUser() {
            return me
        }
        if var user = session?.user {
            if user.email.isEmpty, fallbackIdentity.contains("@") { user.email = fallbackIdentity }
            if user.username.isEmpty, !fallbackIdentity.contains("@") { user.username = fallbackIdentity }
            session?.user = user
            persistSession()
            return user
        }
        if let uid = Self.jwtSubject(newSession.accessToken) {
            let user = CloudUser(
                uid: uid,
                email: fallbackIdentity.contains("@") ? fallbackIdentity : "",
                username: fallbackIdentity.contains("@") ? "" : fallbackIdentity
            )
            session?.user = user
            persistSession()
            return user
        }
        throw CloudBaseError.invalidResponse("登录成功但未能读取账号信息，请重试。")
    }


    /// 验证码发送响应可能嵌套在 data 里，递归找 verification_id / is_user。
    static func parseVerificationChallenge(_ json: [String: Any], email: String) -> VerificationChallenge {
        func search(_ node: Any, depth: Int) -> (id: String?, isUser: Bool?) {
            guard depth <= 3, let dict = node as? [String: Any] else { return (nil, nil) }
            let id = stringValue(dict, keys: ["verification_id", "message_id", "messageId"])
            let isUser = boolValue(dict, keys: ["is_user", "isUser"])
            if id != nil || isUser != nil { return (id, isUser) }
            for key in ["data", "result"] {
                if let child = dict[key] {
                    let found = search(child, depth: depth + 1)
                    if found.id != nil || found.isUser != nil { return found }
                }
            }
            return (nil, nil)
        }
        let found = search(json, depth: 0)
        return VerificationChallenge(
            verificationID: found.id ?? "",
            isUser: found.isUser,
            email: email
        )
    }

    // MARK: 当前用户 / 刷新 / 退出

    func currentUser() async throws -> CloudUser {
        try await ensureValidSession()
        do {
            let json = try await authRequest(path: "/v1/user/me", method: "GET", body: nil, authorized: true)
            guard let user = Self.extractUser(json) ?? session?.user else {
                throw CloudBaseError.invalidResponse("未能读取账号信息，请重新登录。")
            }
            session?.user = user
            persistSession()
            return user
        } catch let error as CloudBaseError where error.isRouteMissing {
            // TODO-VERIFY: v2 user/me 兜底。
            let json = try await authRequest(path: "/v2/user/me", method: "GET", body: nil, authorized: true)
            guard let user = Self.extractUser(json) ?? session?.user else {
                throw CloudBaseError.invalidResponse("未能读取账号信息，请重新登录。")
            }
            session?.user = user
            persistSession()
            return user
        }
    }

    /// access_token 过期（或强制）时用 refresh_token 刷新；
    /// SDK 实际请求：POST /auth/v1/token {client_id: env, client_secret: "",
    /// grant_type: "refresh_token", refresh_token}。
    func refreshSession(force: Bool = false) async throws {
        guard let current = session else { throw CloudBaseError.notLoggedIn }
        if !force, let expiresAt = current.expiresAt,
           expiresAt > Date().timeIntervalSince1970 + 60 {
            return
        }
        guard let refreshToken = current.refreshToken, !refreshToken.isEmpty else {
            if let expiresAt = current.expiresAt, expiresAt <= Date().timeIntervalSince1970 {
                throw CloudBaseError.authExpired
            }
            return
        }
        let body: [String: Any] = [
            "client_id": CloudBaseConfig.envID,
            "client_secret": "",
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
        ]
        let json: [String: Any]
        do {
            json = try await authRequest(path: "/v1/token", body: body, authorized: false)
        } catch let error as CloudBaseError where error.isRouteMissing {
            // TODO-VERIFY: v2 token 端点兜底。
            json = try await authRequest(path: "/v2/token", body: body, authorized: false)
        }
        guard var refreshed = Self.extractSession(json) else {
            throw CloudBaseError.authExpired
        }
        if refreshed.refreshToken == nil { refreshed.refreshToken = current.refreshToken }
        if refreshed.user == nil { refreshed.user = current.user }
        session = refreshed
        persistSession()
    }

    func ensureValidSession() async throws {
        guard session != nil else { throw CloudBaseError.notLoggedIn }
        try await refreshSession()
    }

    /// 退出登录：POST /auth/v1/revoke {token: access_token}（SDK 实际行为），
    /// 无论服务端结果如何都清掉本地 session。
    func signOut() async {
        if let token = session?.accessToken {
            _ = try? await authRequest(path: "/v1/revoke", body: ["token": token], authorized: true)
        }
        clearSession()
    }

    // MARK: 文档数据库（sync 集合）

    /// 按条件查询文档：GET .../documents?offset=0&limit=N&query=<EJSON>
    func fetchDocuments(matching condition: [String: String], limit: Int = 10) async throws -> [CloudDocument] {
        // EJSON（relaxed:false）对纯字符串条件与普通 JSON 一致。
        let queryJSON = Self.jsonString(condition) ?? "{}"
        let encodedQuery = queryJSON.addingPercentEncoding(
            withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        ) ?? queryJSON
        guard let url = URL(string: CloudBaseConfig.documentsURL
            + "?offset=0&limit=\(limit)&query=\(encodedQuery)") else {
            throw CloudBaseError.invalidResponse("云端地址配置异常，请联系管理员检查。")
        }
        let json = try await gatewayRequest(url: url, method: "GET", body: nil)
        return Self.parseDocumentList(json)
    }

    /// 新增文档：POST .../documents {data: [文档对象]}，返回新文档 _id（可能为空）。
    func addDocument(fields: [String: Any]) async throws -> String? {
        guard let url = URL(string: CloudBaseConfig.documentsURL) else {
            throw CloudBaseError.invalidResponse("云端地址配置异常，请联系管理员检查。")
        }
        do {
            let json = try await gatewayRequest(url: url, method: "POST", body: ["data": [fields]])
            return Self.parseInsertedID(json)
        } catch let error as CloudBaseError {
            // TODO-VERIFY: 若网关要求 data 为 EJSON 字符串数组，换形态重试一次。
            if case .http(let status, _, _) = error, status == 400,
               let ejson = Self.jsonString(fields) {
                let json = try await gatewayRequest(url: url, method: "POST", body: ["data": [ejson]])
                return Self.parseInsertedID(json)
            }
            throw error
        }
    }

    /// 更新文档。SDK 实际行为：PATCH .../documents
    /// {query: {...}, data: {...}, multi, upsert, replaceMode}；
    /// 端点缺失时兜底 PATCH .../documents/{docId}（TODO-VERIFY）。
    func updateDocument(id: String?, matching condition: [String: String],
                        fields: [String: Any], multi: Bool = false) async throws {
        guard let url = URL(string: CloudBaseConfig.documentsURL) else {
            throw CloudBaseError.invalidResponse("云端地址配置异常，请联系管理员检查。")
        }
        var query: [String: Any] = [:]
        if let id, !id.isEmpty {
            query["_id"] = id
        } else {
            for (key, value) in condition { query[key] = value }
        }
        let body: [String: Any] = [
            "query": query,
            "data": fields,
            "multi": multi,
            "upsert": false,
            "replaceMode": false,
        ]
        do {
            let json = try await gatewayRequest(url: url, method: "PATCH", body: body)
            try Self.checkUpdatedCount(json)
        } catch let error as CloudBaseError where error.isRouteMissing {
            guard let id, !id.isEmpty,
                  let docURL = URL(string: CloudBaseConfig.documentsURL + "/" + (id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)) else {
                throw error
            }
            let json = try await gatewayRequest(url: docURL, method: "PATCH", body: ["data": fields])
            try Self.checkUpdatedCount(json)
        }
    }

    // MARK: 请求底层

    private func authRequest(path: String, method: String = "POST",
                             body: [String: Any]?, authorized: Bool) async throws -> [String: Any] {
        var components = URLComponents(string: CloudBaseConfig.authBaseURL + path)
        components?.queryItems = [URLQueryItem(name: "client_id", value: CloudBaseConfig.envID)]
        guard let url = components?.url else {
            throw CloudBaseError.invalidResponse("云端地址配置异常，请联系管理员检查。")
        }
        return try await perform(url: url, method: method, body: body, authorized: authorized)
    }

    /// 网关请求：401 时先刷新 token 重试一次，仍 401 判定鉴权失效（可能被挤下线）。
    private func gatewayRequest(url: URL, method: String, body: [String: Any]?) async throws -> [String: Any] {
        try await ensureValidSession()
        do {
            return try await perform(url: url, method: method, body: body, authorized: true)
        } catch let error as CloudBaseError where error.isAuthError {
            try await refreshSession(force: true)
            do {
                return try await perform(url: url, method: method, body: body, authorized: true)
            } catch let retryError as CloudBaseError where retryError.isAuthError {
                throw CloudBaseError.authExpired
            }
        }
    }

    private func perform(url: URL, method: String, body: [String: Any]?,
                         authorized: Bool) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(CloudBaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        // 已登录请求带用户 access_token；登录/刷新/验证码只带 Publishable Key
        // （与 SDK 匿名凭据一致，避免旧账号 token 干扰换账号登录）。
        let bearer = authorized
            ? (session?.accessToken ?? CloudBaseConfig.publishableKey)
            : CloudBaseConfig.publishableKey
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Request-Id")
        request.setValue("@cloudbase/js-sdk/3.11.4", forHTTPHeaderField: "X-SDK-Version")
        request.setValue("zh-CN", forHTTPHeaderField: "Accept-Language")
        request.setValue(Self.deviceID, forHTTPHeaderField: "x-device-id")
        if let body {
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch let error as URLError {
            if error.code == .timedOut { throw CloudBaseError.timeout }
            throw CloudBaseError.network(error.localizedDescription)
        } catch {
            throw CloudBaseError.network(error.localizedDescription)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let parsedObject = try? JSONSerialization.jsonObject(with: data)
        let json: [String: Any]
        if let dict = parsedObject as? [String: Any] {
            json = dict
        } else if let array = parsedObject as? [Any] {
            json = ["data": array]
        } else {
            json = [:]
        }

        // 错误形态宽容解析：{error, error_description} / {error_code, message} /
        // {code, message}（网关 code=0 为成功）/ {error: {code, message}}
        var code = ""
        var message = ""
        if let errorDict = json["error"] as? [String: Any] {
            code = Self.stringValue(errorDict, keys: ["code", "error_code", "name"]) ?? ""
            message = Self.stringValue(errorDict, keys: ["message", "msg", "error_description"]) ?? ""
        } else if let errorString = json["error"] as? String, !errorString.isEmpty {
            code = errorString
            message = Self.stringValue(json, keys: ["error_description", "message", "msg"]) ?? ""
        }
        if code.isEmpty {
            code = Self.stringValue(json, keys: ["error_code", "errCode"]) ?? ""
        }
        if code.isEmpty, let codeString = json["code"] as? String, !codeString.isEmpty {
            code = codeString
        }
        if message.isEmpty {
            message = Self.stringValue(json, keys: ["message", "msg", "error_description", "errorMessage"]) ?? ""
        }
        var gatewayCode: Int?
        if let number = json["code"] as? NSNumber { gatewayCode = number.intValue }
        else if let string = json["code"] as? String, let value = Int(string) { gatewayCode = value }

        let httpFailed = status < 200 || status >= 300
        let bodyFailed = !code.isEmpty || (gatewayCode != nil && gatewayCode != 0)
        if httpFailed || bodyFailed {
            if code.isEmpty, let gatewayCode, gatewayCode != 0 {
                code = String(gatewayCode)
            }
            throw CloudBaseError.friendly(status: status, code: code, message: message)
        }
        return json
    }

    // MARK: 响应解析（宽容多形态）

    static func jsonString(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func stringValue(_ dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty { return value }
            if let value = dict[key] as? NSNumber { return value.stringValue }
        }
        return nil
    }

    static func boolValue(_ dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            if let value = dict[key] as? Bool { return value }
            if let value = dict[key] as? NSNumber { return value.boolValue }
            if let value = dict[key] as? String {
                if value == "true" { return true }
                if value == "false" { return false }
            }
        }
        return nil
    }

    /// 递归找 access_token/refresh_token/expires_in（顶层、data、session、credentials 均可）。
    static func extractSession(_ node: Any, depth: Int = 0) -> CloudSession? {
        guard depth <= 4, let dict = node as? [String: Any] else { return nil }
        if let accessToken = stringValue(dict, keys: ["access_token", "accessToken"]) {
            var expiresAt: TimeInterval?
            if let expiresIn = (dict["expires_in"] as? NSNumber)?.doubleValue
                ?? (dict["expiresIn"] as? NSNumber)?.doubleValue {
                expiresAt = Date().timeIntervalSince1970 + expiresIn
            } else if let exp = (dict["expires_at"] as? NSNumber)?.doubleValue {
                expiresAt = exp > 10_000_000_000 ? exp / 1000 : exp
            }
            return CloudSession(
                accessToken: accessToken,
                refreshToken: stringValue(dict, keys: ["refresh_token", "refreshToken"]),
                expiresAt: expiresAt,
                user: extractUser(dict)
            )
        }
        for key in ["data", "session", "credentials", "result"] {
            if let child = dict[key], let found = extractSession(child, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    /// 递归找用户：user 节点或带 uid/id/sub 的节点；匿名用户不算登录。
    static func extractUser(_ node: Any, depth: Int = 0) -> CloudUser? {
        guard depth <= 4, let dict = node as? [String: Any] else { return nil }
        if boolValue(dict, keys: ["is_anonymous", "isAnonymous", "isAnonymousAuth"]) == true {
            return nil
        }
        if let userDict = dict["user"] as? [String: Any],
           let user = extractUser(userDict, depth: depth + 1) {
            return user
        }
        if let uid = stringValue(dict, keys: ["uid", "id", "sub", "user_id", "userId"]) {
            let metadata = (dict["user_metadata"] as? [String: Any]) ?? [:]
            let appMetadata = (dict["app_metadata"] as? [String: Any]) ?? [:]
            return CloudUser(
                uid: uid,
                email: stringValue(dict, keys: ["email"])
                    ?? stringValue(metadata, keys: ["email"])
                    ?? stringValue(appMetadata, keys: ["email"]) ?? "",
                username: stringValue(dict, keys: ["username"])
                    ?? stringValue(metadata, keys: ["username"]) ?? "",
                displayName: stringValue(dict, keys: ["displayName", "display_name", "nickname", "name"]) ?? ""
            )
        }
        for key in ["data", "session", "result", "profile"] {
            if let child = dict[key], let found = extractUser(child, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    static func jwtSubject(_ token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        if let scope = json["scope"] as? String, scope == "anonymous" { return nil }
        return stringValue(json, keys: ["sub", "uid", "user_id"])
    }

    /// 文档列表：data.list / data 数组 / list / documents；
    /// 元素可能是 EJSON 字符串或对象；_id 可能是字符串或 {$oid: ...}。
    static func parseDocumentList(_ json: [String: Any]) -> [CloudDocument] {
        var elements: [Any] = []
        if let data = json["data"] as? [String: Any] {
            if let list = data["list"] as? [Any] { elements = list }
            else if let docs = data["documents"] as? [Any] { elements = docs }
            else if data["_id"] != nil || data["payload"] != nil { elements = [data] }
        } else if let data = json["data"] as? [Any] {
            elements = data
        } else if let list = json["list"] as? [Any] {
            elements = list
        } else if let docs = json["documents"] as? [Any] {
            elements = docs
        }
        return elements.compactMap { element in
            var dict: [String: Any]?
            if let string = element as? String,
               let data = string.data(using: .utf8) {
                dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            } else if let object = element as? [String: Any] {
                dict = object
            }
            guard let dict else { return nil }
            return CloudDocument(
                id: parseID(dict["_id"]) ?? parseID(dict["id"]),
                openid: stringValue(dict, keys: ["_openid"]),
                uid: stringValue(dict, keys: ["uid"]),
                payload: dict["payload"] as? String,
                updatedAt: parseInt64(dict["updatedAt"]) ?? 0,
                device: dict["device"] as? String,
                rawJSONString: jsonString(dict) ?? "{}"
            )
        }
    }

    static func parseID(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        if let dict = value as? [String: Any] {
            if let oid = dict["$oid"] as? String { return oid }
            if let eq = dict["$eq"] { return parseID(eq) }
        }
        return nil
    }

    static func parseInt64(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let string = value as? String { return Int64(string) }
        if let dict = value as? [String: Any] {
            if let long = dict["$numberLong"] as? String { return Int64(long) }
            if let int = dict["$numberInt"] as? String { return Int64(int) }
            if let date = dict["$date"] { return parseInt64(date) }
        }
        return nil
    }

    static func parseInsertedID(_ json: [String: Any]) -> String? {
        if let data = json["data"] as? [String: Any] {
            if let ids = data["insertedIds"] as? [Any], let first = ids.first {
                return parseID(first)
            }
            if let id = parseID(data["_id"]) ?? parseID(data["id"]) { return id }
        }
        if let ids = json["insertedIds"] as? [Any], let first = ids.first {
            return parseID(first)
        }
        return parseID(json["_id"]) ?? parseID(json["id"])
    }

    /// 更新结果里明确写了 updated/matched 为 0 时判定失败（与网页版一致）。
    static func checkUpdatedCount(_ json: [String: Any]) throws {
        let scopes: [[String: Any]] = [json, (json["data"] as? [String: Any]) ?? [:]]
        for scope in scopes {
            for key in ["updated", "modifiedCount", "matchedCount", "modified", "matched"] {
                if let number = scope[key] as? NSNumber {
                    if number.intValue < 1 {
                        throw CloudBaseError.permissionDenied("DATABASE_PERMISSION_DENIED: updated 0")
                    }
                    return
                }
            }
        }
    }
}
