import Combine
import Foundation
import SwiftUI
import UIKit

// MARK: - 对外类型

enum SyncStatus: String {
    case idle
    case syncing
    case synced
    case pending
    case error
    case choose
    case kicked
    case empty
}

struct SyncSummary: Equatable {
    var answered: Int = 0
    var wrong: Int = 0
    var exams: Int = 0

    var text: String { "已答 \(answered) 题 · 错题 \(wrong) 道 · 考试 \(exams) 场" }
}

struct SyncDiagnostics {
    var local = SyncSummary()
    var cloud: SyncSummary?
    var cloudUpdatedAt: Date?
    var lastUploadText: String = "无"
    var lastPullText: String = "无"
    var lastCheckText: String?
    var uidTail: String = ""
}

/// 本机与云端都有记录且不一致时，等待用户选择保留哪一份。
struct SyncChoice: Identifiable {
    let id = UUID()
    var local: SyncSummary
    var cloud: SyncSummary
    var cloudUpdatedAt: Date?
    var cloudDevice: String?
    fileprivate var cloudDoc: CloudDocument
}

/// 手动上传 / 拉取的确认信息（先实时读云端，再弹窗对比计数）。
struct SyncForceConfirmation: Identifiable {
    enum Kind {
        case upload
        case pull
    }

    let id = UUID()
    var kind: Kind
    var local: SyncSummary
    var cloud: SyncSummary
    var cloudUpdatedAt: Date?
    fileprivate var cloudDoc: CloudDocument?
    fileprivate var cloudDocs: [CloudDocument] = []

    var title: String {
        kind == .upload ? "确认上传本机记录到云端？" : "确认拉取云端记录到本机？"
    }

    var message: String {
        var lines = ["本机：\(local.text)", "云端：\(cloud.text)"]
        if let cloudUpdatedAt {
            lines[1] += "（更新于 \(SyncEngine.formatTime(cloudUpdatedAt))）"
        }
        lines.append(kind == .upload
            ? "确认后将用本机记录覆盖云端文档，云端现有记录会被替换。"
            : "确认后将用云端记录覆盖本机记录，本机现有记录会被替换。")
        return lines.joined(separator: "\n")
    }
}

// MARK: - 同步元数据（qb.cloudSync，不进 payload；不存密码）

struct SyncMeta: Codable {
    var uid: String?
    var email: String?
    var username: String?
    var displayName: String?
    var docId: String?
    var cloudUpdatedAt: Int64?
    var lastSyncAt: Int64?
    var lastUploadAt: Int64?
    var lastPullAt: Int64?
    var pending: Bool?
    var lastHash: String?
    var lastDirtyHash: String?
    var lastLoginId: String?
    var loggedIn: Bool?
    var dirtyAt: Int64?
}

// MARK: - SyncEngine

/// 云同步引擎：与网页版 cloud-sync.js 同一协议（同一环境、同一 sync 集合、
/// 同一记录格式 {qb.*: JSON 字符串}），保证网页 / iOS 两端互通。
/// 本地记录经 AppStore.exportSyncData / importSyncData 进出，
/// 本地变更经 store.onLocalChange 通知，防抖 3 秒自动上传。
@MainActor
final class SyncEngine: ObservableObject {
    @Published private(set) var status: SyncStatus = .idle
    @Published private(set) var statusText: String = ""
    @Published private(set) var userLabel: String = ""
    @Published private(set) var lastSyncText: String = ""
    @Published private(set) var diagnostics = SyncDiagnostics()
    @Published private(set) var pendingChoice: SyncChoice?
    @Published private(set) var pendingForce: SyncForceConfirmation?
    @Published private(set) var isLoggedIn: Bool = false
    @Published private(set) var isWorking: Bool = false
    /// 登录 / 发送验证码等操作的最近一条提示（成功或失败），供 SyncView 显示。
    @Published private(set) var actionMessage: String = ""
    @Published private(set) var actionMessageIsError: Bool = false

    static let kickedText = "账号已在其他设备登录，请重新登录。记录还在云端，重新登录即可接着刷。"

    var statusDotColor: Color {
        switch status {
        case .synced: return .green
        case .pending, .syncing, .choose, .empty, .kicked: return .orange
        case .error: return .red
        case .idle: return .gray
        }
    }

    var statusLabel: String {
        if !isLoggedIn {
            return status == .kicked ? "账号已在其他设备登录，请重新登录" : "未登录"
        }
        switch status {
        case .syncing: return "同步中…"
        case .synced: return "已同步"
        case .pending: return "待同步"
        case .empty: return "云端暂无记录"
        case .error: return "同步失败"
        case .choose: return "待选择保留哪份记录"
        case .kicked: return "账号已在其他设备登录，请重新登录"
        case .idle: return "已登录"
        }
    }

    /// 记住的上次登录标识（用户名或邮箱，不存密码），登录页预填用。
    var rememberedLoginId: String {
        let meta = loadMeta()
        return meta.lastLoginId ?? meta.username ?? meta.email ?? ""
    }

    private let store: AppStore
    private let client = CloudBaseClient()
    private var currentUser: CloudUser?

    private var applyingCloud = false
    private var uploading = false
    private var uploadQueued = false
    private var checking = false
    private var signingOut = false
    private var debounceTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var lastSeenDirtyHash: String?
    private var lastForegroundCheckAt: Date = .distantPast
    private var cloudSummary: SyncSummary?
    private var cloudUpdatedAtMs: Int64 = 0
    private var lastCheckAtMs: Int64 = 0

    private static let metaKey = "qb.cloudSync"
    private static let debounceSeconds: UInt64 = 3
    private static let pollSeconds: UInt64 = 4

    init(store: AppStore) {
        self.store = store
        let meta = loadMeta()
        if meta.pending == true {
            status = .pending
            statusText = "有记录待同步"
        }
        // 有本地 session 时先按元数据展示登录态，稍后异步校验并同步。
        if client.hasSession, let uid = meta.uid, !uid.isEmpty {
            currentUser = CloudUser(
                uid: uid,
                email: meta.email ?? "",
                username: meta.username ?? "",
                displayName: meta.displayName ?? ""
            )
            isLoggedIn = true
            userLabel = Self.displayLabel(currentUser)
        } else if Self.wasLoggedIn(meta) {
            // 此前登录过、现在 session 没了：多为被其他设备挤下线。
            status = .kicked
            statusText = Self.kickedText
        }
        refreshDerivedTexts()
        lastSeenDirtyHash = Self.dirtyHash(localData())

        store.onLocalChange = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleLocalChange()
            }
        }

        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleForeground()
            }
        }

        startPolling()
        if client.hasSession {
            Task { [weak self] in
                await self?.restoreSession()
            }
        }
    }

    // MARK: 登录 / 退出

    /// 用户名/邮箱 + 密码登录（账号由管理员在控制台创建，App 内不做纯用户名注册）。
    func signIn(identity rawIdentity: String, password: String) async {
        let identity = rawIdentity.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = Self.validateLoginIdentity(identity) {
            setActionMessage(error, isError: true)
            return
        }
        if let error = Self.validatePassword(password) {
            setActionMessage(error, isError: true)
            return
        }
        isWorking = true
        setActionMessage("正在登录…", isError: false)
        let prevMeta = loadMeta()
        do {
            let user = try await client.signIn(identity: identity, password: password)
            await finishLogin(user: user, identity: identity, prevMeta: prevMeta)
        } catch {
            setActionMessage(Self.friendlyMessage(error, fallback: "登录失败"), isError: true)
        }
        isWorking = false
    }

    /// 发送邮箱验证码（首次验证自动创建邮箱账号，与网页版一致）。
    @discardableResult
    func sendEmailCode(email rawEmail: String) async -> Bool {
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidEmail(email) else {
            setActionMessage("请输入正确的邮箱地址。", isError: true)
            return false
        }
        isWorking = true
        setActionMessage("正在发送验证码…", isError: false)
        do {
            _ = try await client.sendEmailCode(email: email)
            setActionMessage("验证码已发送到 \(Self.maskEmail(email))，请查收（留意垃圾邮件箱）。", isError: false)
            isWorking = false
            return true
        } catch {
            setActionMessage(Self.friendlyMessage(error, fallback: "验证码发送失败"), isError: true)
            isWorking = false
            return false
        }
    }

    func signInWithEmailCode(email rawEmail: String, code rawCode: String) async {
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidEmail(email) else {
            setActionMessage("请输入正确的邮箱地址。", isError: true)
            return
        }
        guard !code.isEmpty else {
            setActionMessage("请输入验证码。", isError: true)
            return
        }
        isWorking = true
        setActionMessage("正在登录…", isError: false)
        let prevMeta = loadMeta()
        do {
            let user = try await client.signInWithEmailCode(email: email, code: code)
            await finishLogin(user: user, identity: email, prevMeta: prevMeta)
        } catch {
            setActionMessage(Self.friendlyMessage(error, fallback: "登录失败"), isError: true)
        }
        isWorking = false
    }

    func signOut() async {
        signingOut = true
        debounceTask?.cancel()
        await client.signOut()
        currentUser = nil
        isLoggedIn = false
        userLabel = ""
        pendingChoice = nil
        pendingForce = nil
        cloudSummary = nil
        cloudUpdatedAtMs = 0
        lastCheckAtMs = 0
        // 清登录态但保留 uid 与 lastLoginId：下次预填用户名，
        // 且换账号登录时 decideSync 仍能识别「换了账号」。
        saveMeta { meta in
            meta.email = ""
            meta.username = ""
            meta.displayName = ""
            meta.loggedIn = false
        }
        signingOut = false
        setStatus(.idle, "")
        setActionMessage("", isError: false)
        refreshDerivedTexts()
    }

    private func finishLogin(user: CloudUser, identity: String, prevMeta: SyncMeta) async {
        var user = user
        if user.email.isEmpty, identity.contains("@") { user.email = identity }
        if user.username.isEmpty, !identity.contains("@") { user.username = identity }
        currentUser = user
        isLoggedIn = true
        userLabel = Self.displayLabel(user)
        // 先保留登录前元数据供 decideSync 判断首次登录/换账号，
        // 再写入当前账号（顺序与网页版一致，否则换账号保护会被自己绕过）。
        saveMeta { meta in
            meta.uid = user.uid
            meta.email = user.email
            meta.username = user.username
            meta.displayName = Self.displayLabel(user)
            meta.loggedIn = true
            meta.lastLoginId = identity
        }
        setActionMessage("登录成功，正在同步记录…", isError: false)
        await initialCheck(freshLogin: true, prevMeta: prevMeta)
        if pendingChoice != nil {
            setActionMessage("登录成功，请选择要保留的记录。", isError: false)
        } else if status == .empty {
            setActionMessage("登录成功，但云端暂无刷题记录，本机也没有记录可上传。请先在有刷题记录的设备登录同一账号，等记录上传后，再回来点「立即同步」。", isError: true)
        } else if status == .error {
            setActionMessage("登录成功，但同步失败：\(statusText) 记录还在本机，可稍后点「立即同步」重试。", isError: true)
        } else if status == .kicked {
            setActionMessage(Self.kickedText, isError: true)
        } else {
            setActionMessage("登录成功，记录已同步。", isError: false)
        }
        refreshDerivedTexts()
    }

    private func restoreSession() async {
        let prevMeta = loadMeta()
        do {
            let user = try await client.currentUser()
            currentUser = user
            isLoggedIn = true
            userLabel = Self.displayLabel(user)
            saveMeta { meta in
                meta.uid = user.uid
                if !user.email.isEmpty { meta.email = user.email }
                if !user.username.isEmpty { meta.username = user.username }
                meta.displayName = Self.displayLabel(user)
                meta.loggedIn = true
            }
            await initialCheck(freshLogin: false, prevMeta: prevMeta)
        } catch let error as CloudBaseError where error.isAuthError {
            _ = handleSessionLost()
        } catch {
            // 网络失败拿不到登录状态时不误报被挤：保留原登录态，联网后自动同步。
            if currentUser != nil {
                setStatus(.error, "网络连接失败，登录状态未确认；记录还在本机，联网后会自动同步。")
            }
        }
        refreshDerivedTexts()
    }

    // MARK: 同步主流程

    func syncNow() async {
        guard currentUser != nil else {
            setActionMessage("请先登录后再同步。", isError: true)
            return
        }
        if pendingChoice != nil {
            setStatus(.choose, "待选择保留哪份记录")
            return
        }
        isWorking = true
        await initialCheck(freshLogin: false, prevMeta: nil)
        isWorking = false
        if status == .empty {
            setActionMessage("云端暂无刷题记录：请先在有记录的设备登录同一账号上传，再回来同步。", isError: true)
        } else if status == .error {
            setActionMessage(statusText, isError: true)
        } else if pendingChoice == nil {
            setActionMessage("同步完成。", isError: false)
        }
    }

    /// 手动上传：先实时读云端并生成确认信息（pendingForce），
    /// 用户在弹窗确认后由 confirmForce() 真正执行。本机空记录直接拦截。
    func forceUpload() async {
        await prepareForce(kind: .upload)
    }

    /// 手动拉取：同上，云端空记录直接拦截。
    func forcePull() async {
        await prepareForce(kind: .pull)
    }

    func confirmForce() async {
        guard let force = pendingForce else { return }
        pendingForce = nil
        isWorking = true
        if force.kind == .pull {
            if let doc = force.cloudDoc {
                let ok = applyCloudDoc(doc)
                setActionMessage(ok ? "已拉取云端记录。" : statusText, isError: !ok)
            }
        } else {
            let ok = await uploadNow(allowEmpty: false, existingDocs: force.cloudDocs)
            setActionMessage(ok ? "已上传：\(statusText)" : statusText, isError: !ok)
        }
        isWorking = false
        refreshDerivedTexts()
    }

    func cancelForce() {
        pendingForce = nil
    }

    /// 冲突选择：useLocal=true 用本机覆盖云端；false 用云端覆盖本机。
    func resolveChoice(useLocal: Bool) async {
        guard let choice = pendingChoice else { return }
        pendingChoice = nil
        if useLocal {
            if let user = currentUser {
                saveMeta { meta in
                    meta.uid = user.uid
                    meta.email = user.email
                    meta.username = user.username
                    meta.displayName = Self.displayLabel(user)
                    meta.pending = true
                }
            }
            isWorking = true
            _ = await uploadNow(allowEmpty: true, existingDocs: nil)
            isWorking = false
        } else {
            _ = applyCloudDoc(choice.cloudDoc)
        }
        refreshDerivedTexts()
    }

    private func prepareForce(kind: SyncForceConfirmation.Kind) async {
        guard currentUser != nil else {
            setActionMessage("请先登录后再同步。", isError: true)
            return
        }
        if uploading || checking { return }
        isWorking = true
        setActionMessage("正在读取云端记录…", isError: false)
        do {
            let docs = try await fetchCloudDocs()
            let cloudDoc = Self.pickCloudDoc(docs, uid: currentUser?.uid ?? "")
            let local = localData()
            let cloudData = cloudDoc.map { Self.normalizeCloudData($0) } ?? [:]
            if kind == .upload, !Self.hasMeaningfulData(local) {
                setActionMessage("本机没有刷题记录，已拦截：不能把空记录上传覆盖云端。请先在有记录的设备上操作。", isError: true)
                isWorking = false
                refreshDerivedTexts()
                return
            }
            if kind == .pull, !Self.hasMeaningfulData(cloudData) {
                setActionMessage("云端没有刷题记录，已拦截：不能用空记录覆盖本机。请先在有记录的设备点「上传本机记录到云端」。", isError: true)
                isWorking = false
                refreshDerivedTexts()
                return
            }
            pendingChoice = nil
            pendingForce = SyncForceConfirmation(
                kind: kind,
                local: Self.summarize(local),
                cloud: Self.summarize(cloudData),
                cloudUpdatedAt: cloudDoc.flatMap { $0.updatedAt > 0 ? Date(timeIntervalSince1970: TimeInterval($0.updatedAt) / 1000) : nil },
                cloudDoc: cloudDoc,
                cloudDocs: docs
            )
            setActionMessage("", isError: false)
        } catch {
            if let cloudError = error as? CloudBaseError, cloudError.isAuthError, handleSessionLost() {
                // 已按被挤下线处理
            } else {
                setActionMessage(Self.friendlyMessage(error, fallback: "读取云端记录失败"), isError: true)
            }
        }
        isWorking = false
        refreshDerivedTexts()
    }

    private func initialCheck(freshLogin: Bool, prevMeta: SyncMeta?) async {
        guard let user = currentUser else { return }
        if checking {
            // 等正在跑的检查结束再跑，避免误报已同步。
            try? await Task.sleep(nanoseconds: 600_000_000)
            await initialCheck(freshLogin: freshLogin, prevMeta: prevMeta)
            return
        }
        checking = true
        setStatus(.syncing, "同步中…")
        do {
            let docs = try await fetchCloudDocs()
            let cloudDoc = Self.pickCloudDoc(docs, uid: user.uid)
            checking = false
            let local = localData()
            let action = Self.decideSync(
                localData: local,
                cloudDoc: cloudDoc,
                meta: prevMeta ?? loadMeta(),
                uid: user.uid
            )
            switch action {
            case .none:
                saveMeta { meta in
                    meta.uid = user.uid
                    meta.email = user.email
                    meta.username = user.username
                    meta.displayName = Self.displayLabel(user)
                    meta.docId = cloudDoc?.id
                    meta.cloudUpdatedAt = cloudDoc?.updatedAt ?? 0
                    meta.lastSyncAt = Self.nowMs()
                    meta.pending = false
                    meta.lastHash = Self.hashData(local)
                    meta.lastDirtyHash = Self.dirtyHash(local)
                }
                setStatus(.synced, "已同步")
            case .empty:
                saveMeta { meta in
                    meta.uid = user.uid
                    meta.email = user.email
                    meta.username = user.username
                    meta.displayName = Self.displayLabel(user)
                    meta.docId = cloudDoc?.id
                    meta.cloudUpdatedAt = cloudDoc?.updatedAt ?? 0
                    meta.pending = false
                }
                setStatus(.empty, "云端暂无刷题记录")
            case .applyCloud:
                if let cloudDoc { _ = applyCloudDoc(cloudDoc) }
            case .choose:
                if let cloudDoc { showChoice(cloudDoc) }
            case .upload:
                _ = await uploadNow(allowEmpty: false, existingDocs: docs)
            }
        } catch {
            checking = false
            saveMeta { $0.pending = true }
            if let cloudError = error as? CloudBaseError, cloudError.isAuthError, handleSessionLost() {
                // 已按被挤下线处理
            } else {
                setStatus(.error, Self.friendlyMessage(error, fallback: "同步失败"))
            }
        }
        refreshDerivedTexts()
    }

    /// 三路查询合并去重后按归属过滤（与网页版 fetchCloudDocs 一致）：
    /// {_openid:"{openid}"}、{uid:uid}、{_openid:uid}，某一路被安全规则
    /// 拒绝时忽略，只要有一路成功即可。
    private func fetchCloudDocs() async throws -> [CloudDocument] {
        guard let user = currentUser else { throw CloudBaseError.notLoggedIn }
        let queries: [[String: String]] = [
            ["_openid": "{openid}"],
            ["uid": user.uid],
            ["_openid": user.uid],
        ]
        var successes: [[CloudDocument]] = []
        var firstError: Error?
        for query in queries {
            do {
                successes.append(try await client.fetchDocuments(matching: query, limit: 10))
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        guard !successes.isEmpty else {
            throw firstError ?? CloudBaseError.invalidResponse("读取云端记录失败，请稍后重试。")
        }
        var seen = Set<String>()
        var docs: [CloudDocument] = []
        for list in successes {
            for doc in list {
                let key = doc.id ?? doc.rawJSONString
                if seen.insert(key).inserted {
                    docs.append(doc)
                }
            }
        }
        let owned = docs.filter { doc in
            // _openid 占位符查询返回的文档系统已保证归属，字段可能不回显；
            // 显式带了他人标识的才排除。
            if doc.openid != nil || doc.uid != nil {
                return Self.docBelongsToUser(doc, uid: user.uid)
            }
            return true
        }
        noteCloudDoc(Self.pickCloudDoc(owned, uid: user.uid))
        return owned
    }

    @discardableResult
    private func uploadNow(allowEmpty: Bool, existingDocs: [CloudDocument]?) async -> Bool {
        guard let user = currentUser, pendingChoice == nil else { return false }
        if uploading {
            // 上传进行中又有新记录：排队，当前上传完成后自动再传最新快照。
            uploadQueued = true
            return false
        }
        let data = localData()
        let snapshotHash = Self.hashData(data)
        if Self.canonical(data).utf8.count > 8 * 1024 * 1024 {
            setStatus(.error, "记录过大，云端同步失败")
            saveMeta { $0.pending = true }
            return false
        }
        uploading = true
        setStatus(.syncing, "同步中…")
        let now = Self.nowMs()
        // 只写 payload JSON 字符串一份，data 置空清旧残留（与网页版一致）。
        let fields: [String: Any] = [
            "uid": user.uid,
            "payload": Self.canonical(data),
            "data": [String: Any](),
            "updatedAt": now,
            "version": 3,
            "device": Self.deviceLabel(),
        ]
        do {
            var docs: [CloudDocument]
            if let existingDocs {
                docs = existingDocs
            } else {
                docs = try await fetchCloudDocs()
            }
            let existing = Self.pickCloudDoc(docs, uid: user.uid)
            // 防空覆盖：本机没有刷题记录时绝不把空记录写进云端。
            if !Self.hasMeaningfulData(data), !allowEmpty {
                uploading = false
                if let existing, Self.hasMeaningfulData(Self.normalizeCloudData(existing)) {
                    showChoice(existing)
                    return false
                }
                saveMeta { meta in
                    meta.uid = user.uid
                    meta.email = user.email
                    meta.username = user.username
                    meta.displayName = Self.displayLabel(user)
                    meta.docId = existing?.id
                    meta.cloudUpdatedAt = existing?.updatedAt ?? 0
                    meta.pending = false
                }
                setStatus(.empty, "云端暂无刷题记录")
                refreshDerivedTexts()
                return false
            }

            func writeAll(_ targets: [CloudDocument]) async throws -> String? {
                if targets.isEmpty {
                    return try await client.addDocument(fields: fields)
                }
                // 同一账号若有多份文档，全部写成同一份完整记录。
                var lastID: String?
                for target in targets {
                    do {
                        try await client.updateDocument(
                            id: target.id,
                            matching: ["_openid": "{openid}"],
                            fields: fields
                        )
                    } catch {
                        // 与网页版相同的兜底顺序：占位符查询 → uid 查询。
                        do {
                            try await client.updateDocument(
                                id: nil,
                                matching: ["_openid": "{openid}"],
                                fields: fields,
                                multi: true
                            )
                        } catch {
                            try await client.updateDocument(
                                id: nil,
                                matching: ["uid": user.uid],
                                fields: fields,
                                multi: true
                            )
                        }
                    }
                    lastID = target.id
                }
                return lastID
            }

            func attempt(retried: Bool) async throws -> String? {
                let docID = try await writeAll(docs)
                // 回读校验：云端挑中的文档必须与本次快照一致，
                // 不一致自动重写一次，仍不一致明确报错，绝不假报已同步。
                let docsAfter = try await fetchCloudDocs()
                let picked = Self.pickCloudDoc(docsAfter, uid: user.uid)
                let cloudData = picked.map { Self.normalizeCloudData($0) } ?? [:]
                if Self.hashData(cloudData) == snapshotHash {
                    return docID ?? picked?.id
                }
                if !retried {
                    docs = docsAfter
                    return try await attempt(retried: true)
                }
                let localSum = Self.summarize(data)
                let cloudSum = Self.summarize(cloudData)
                throw CloudBaseError.invalidResponse(
                    "上传后回读校验不一致，未标记为已同步：本机已答 \(localSum.answered) 题/错题 \(localSum.wrong)，云端回读已答 \(cloudSum.answered) 题/错题 \(cloudSum.wrong)。请点「上传本机记录到云端」重试。"
                )
            }

            let docID = try await attempt(retried: false)
            uploading = false
            let current = localData()
            let changedDuringUpload = Self.hashData(current) != snapshotHash
            saveMeta { meta in
                meta.uid = user.uid
                meta.email = user.email
                meta.username = user.username
                meta.displayName = Self.displayLabel(user)
                meta.docId = docID
                meta.cloudUpdatedAt = now
                meta.lastSyncAt = Self.nowMs()
                meta.lastUploadAt = Self.nowMs()
                meta.pending = changedDuringUpload
                meta.lastHash = snapshotHash
                meta.lastDirtyHash = Self.dirtyHash(data)
            }
            cloudSummary = Self.summarize(data)
            cloudUpdatedAtMs = now
            lastSeenDirtyHash = Self.dirtyHash(current)
            let sum = Self.summarize(data)
            if changedDuringUpload || uploadQueued {
                uploadQueued = false
                setStatus(.pending, "有新记录待同步")
                scheduleUpload()
            } else {
                setStatus(.synced, "已同步（云端已答 \(sum.answered) 题 · 错题 \(sum.wrong) · 考试 \(sum.exams) 场，回读校验一致）")
            }
            refreshDerivedTexts()
            return true
        } catch {
            uploading = false
            uploadQueued = false
            saveMeta { $0.pending = true }
            if let cloudError = error as? CloudBaseError, cloudError.isAuthError, handleSessionLost() {
                return false
            }
            setStatus(.error, Self.friendlyMessage(error, fallback: "同步失败"))
            refreshDerivedTexts()
            return false
        }
    }

    @discardableResult
    private func applyCloudDoc(_ cloudDoc: CloudDocument) -> Bool {
        // 云端可能是旧题库顺序的记录：先迁移索引再落本机。
        let migration = Self.migrateRecordData(Self.normalizeCloudData(cloudDoc))
        let data = migration.data
        if data.isEmpty {
            setStatus(.error, "云端记录格式异常，未能拉取；本机记录未改动")
            return false
        }
        applyingCloud = true
        store.importSyncData(data)
        applyingCloud = false
        let local = localData()
        saveMeta { meta in
            if let user = currentUser {
                meta.uid = user.uid
                meta.email = user.email
                meta.username = user.username
                meta.displayName = Self.displayLabel(user)
            }
            meta.docId = cloudDoc.id
            meta.cloudUpdatedAt = cloudDoc.updatedAt
            meta.lastSyncAt = Self.nowMs()
            meta.lastPullAt = Self.nowMs()
            meta.pending = migration.migrated && Self.hasMeaningfulData(data)
            meta.lastHash = Self.hashData(local)
            meta.lastDirtyHash = Self.dirtyHash(local)
        }
        noteCloudDoc(cloudDoc)
        lastSeenDirtyHash = Self.dirtyHash(local)
        setStatus(.synced, "已同步")
        refreshDerivedTexts()
        if migration.migrated, Self.hasMeaningfulData(data) {
            scheduleUpload()
        }
        return true
    }

    private func showChoice(_ cloudDoc: CloudDocument) {
        pendingChoice = SyncChoice(
            local: Self.summarize(localData()),
            cloud: Self.summarize(Self.normalizeCloudData(cloudDoc)),
            cloudUpdatedAt: cloudDoc.updatedAt > 0
                ? Date(timeIntervalSince1970: TimeInterval(cloudDoc.updatedAt) / 1000) : nil,
            cloudDevice: cloudDoc.device,
            cloudDoc: cloudDoc
        )
        setStatus(.choose, "待选择保留哪份记录")
        refreshDerivedTexts()
    }

    // MARK: 本地变更 / 自动同步

    private func handleLocalChange() {
        if applyingCloud { return }
        let data = localData()
        let meta = loadMeta()
        // 主题/设置等轻量键不单独触发待同步（与网页版 isDirtyKey 语义一致）：
        // dirtyHash 没变就不标记，避免打开 App 初始化写入误报。
        if let lastDirtyHash = meta.lastDirtyHash, lastDirtyHash == Self.dirtyHash(data) {
            return
        }
        saveMeta { meta in
            meta.pending = true
            meta.dirtyAt = Self.nowMs()
        }
        lastSeenDirtyHash = Self.dirtyHash(data)
        if currentUser != nil {
            setStatus(.pending, "有记录待同步")
            scheduleUpload()
        }
        refreshDerivedTexts()
    }

    private func scheduleUpload() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.debounceSeconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.uploadNow(allowEmpty: false, existingDocs: nil)
        }
    }

    /// 4 秒轮询 dirtyHash：onLocalChange 万一漏报，
    /// 「显示已同步后新答的题」也能被发现并自动上传。
    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.pollSeconds * 1_000_000_000)
                guard !Task.isCancelled, self != nil else { return }
                await self?.pollOnce()
            }
        }
    }

    private func pollOnce() async {
        guard currentUser != nil, !uploading, !checking,
              pendingChoice == nil, pendingForce == nil else { return }
        let data = localData()
        guard Self.hasMeaningfulData(data) else { return }
        let dirty = Self.dirtyHash(data)
        let meta = loadMeta()
        let changedSinceSync = meta.lastDirtyHash.map { $0 != dirty }
            ?? meta.lastHash.map { $0 != Self.hashData(data) }
            ?? false
        let changedSincePoll = lastSeenDirtyHash != dirty
        lastSeenDirtyHash = dirty
        if changedSinceSync,
           changedSincePoll || (meta.pending == true && status != .error) {
            saveMeta { $0.pending = true }
            setStatus(.pending, "有记录待同步")
            _ = await uploadNow(allowEmpty: false, existingDocs: nil)
        }
    }

    private func handleForeground() {
        guard currentUser != nil else { return }
        let now = Date()
        guard now.timeIntervalSince(lastForegroundCheckAt) > 10 else { return }
        lastForegroundCheckAt = now
        Task { [weak self] in
            await self?.initialCheck(freshLogin: false, prevMeta: nil)
        }
    }

    /// 非主动退出时登录态失效：明确提示被挤下线，状态点变橙，
    /// 不要静默变回未登录。返回是否已按被挤处理。
    @discardableResult
    private func handleSessionLost() -> Bool {
        if signingOut { return false }
        if currentUser == nil, status != .kicked, !Self.wasLoggedIn(loadMeta()) {
            return false
        }
        client.clearSession()
        currentUser = nil
        isLoggedIn = false
        userLabel = ""
        pendingChoice = nil
        pendingForce = nil
        setStatus(.kicked, Self.kickedText)
        setActionMessage(Self.kickedText, isError: true)
        refreshDerivedTexts()
        return true
    }

    // MARK: 状态与元数据

    private func setStatus(_ newStatus: SyncStatus, _ text: String) {
        status = newStatus
        statusText = text
    }

    private func setActionMessage(_ text: String, isError: Bool) {
        actionMessage = text
        actionMessageIsError = isError
    }

    private func localData() -> [String: String] {
        store.exportSyncData().filter { Self.isSyncKey($0.key) }
    }

    private func noteCloudDoc(_ cloudDoc: CloudDocument?) {
        lastCheckAtMs = Self.nowMs()
        if let cloudDoc {
            cloudSummary = Self.summarize(Self.normalizeCloudData(cloudDoc))
            cloudUpdatedAtMs = cloudDoc.updatedAt
        } else {
            cloudSummary = SyncSummary()
            cloudUpdatedAtMs = 0
        }
        refreshDerivedTexts()
    }

    private func refreshDerivedTexts() {
        let meta = loadMeta()
        lastSyncText = meta.lastSyncAt.map { "上次同步 \(Self.formatTime(ms: $0))" } ?? ""
        diagnostics = SyncDiagnostics(
            local: Self.summarize(localData()),
            cloud: cloudSummary,
            cloudUpdatedAt: cloudUpdatedAtMs > 0
                ? Date(timeIntervalSince1970: TimeInterval(cloudUpdatedAtMs) / 1000) : nil,
            lastUploadText: meta.lastUploadAt.map { Self.formatTime(ms: $0) } ?? "无",
            lastPullText: meta.lastPullAt.map { Self.formatTime(ms: $0) } ?? "无",
            lastCheckText: lastCheckAtMs > 0 ? Self.formatTime(ms: lastCheckAtMs) : nil,
            uidTail: currentUser.map { String($0.uid.suffix(6)) } ?? ""
        )
    }

    private func loadMeta() -> SyncMeta {
        guard let text = UserDefaults.standard.string(forKey: Self.metaKey),
              let data = text.data(using: .utf8),
              let meta = try? JSONDecoder().decode(SyncMeta.self, from: data)
        else { return SyncMeta() }
        return meta
    }

    private func saveMeta(_ mutate: (inout SyncMeta) -> Void) {
        var meta = loadMeta()
        mutate(&meta)
        if let data = try? JSONEncoder().encode(meta),
           let text = String(data: data, encoding: .utf8) {
            UserDefaults.standard.set(text, forKey: Self.metaKey)
        }
    }

    private static func wasLoggedIn(_ meta: SyncMeta) -> Bool {
        if meta.loggedIn == true { return true }
        if meta.loggedIn == false { return false }
        return !(meta.uid ?? "").isEmpty
            && (!(meta.username ?? "").isEmpty || !(meta.email ?? "").isEmpty
                || !(meta.displayName ?? "").isEmpty)
    }

    private static func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private static func deviceLabel() -> String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    private static func friendlyMessage(_ error: Error, fallback: String) -> String {
        if let cloudError = error as? CloudBaseError {
            return cloudError.errorDescription ?? fallback
        }
        return fallback + "（\(String(error.localizedDescription.prefix(120)))）"
    }

    nonisolated static func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    nonisolated static func formatTime(ms: Int64) -> String {
        guard ms > 0 else { return "未知时间" }
        return formatTime(Date(timeIntervalSince1970: TimeInterval(ms) / 1000))
    }

    // MARK: 校验与展示（与网页版规则一致）

    static func isValidEmail(_ email: String) -> Bool {
        email.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    }

    /// 官方规则：用户名 5–24 位，字母/数字/-/_，不能纯数字，-_ 不能在首尾。
    static func validateUsername(_ username: String) -> String? {
        let valid = username.range(
            of: #"^[A-Za-z0-9][A-Za-z0-9_-]{3,22}[A-Za-z0-9]$"#,
            options: .regularExpression
        ) != nil && username.range(of: "[A-Za-z]", options: .regularExpression) != nil
        return valid ? nil : "用户名需 5–24 位，只能用字母、数字、-、_，不能是纯数字，- 和 _ 不能在开头或结尾。"
    }

    /// 官方密码规则：8–32 位，包含字母和数字。
    static func validatePassword(_ password: String) -> String? {
        let valid = password.count >= 8 && password.count <= 32
            && password.range(of: "[A-Za-z]", options: .regularExpression) != nil
            && password.range(of: "[0-9]", options: .regularExpression) != nil
        return valid ? nil : "密码需 8–32 位，并同时包含字母和数字。"
    }

    static func validateLoginIdentity(_ identity: String) -> String? {
        if identity.isEmpty { return "请输入用户名或邮箱。" }
        if identity.contains("@") {
            return isValidEmail(identity) ? nil : "邮箱格式不正确，请检查后再试。"
        }
        if let error = validateUsername(identity) {
            return error + "也可以直接填注册邮箱登录。"
        }
        return nil
    }

    static func maskEmail(_ email: String) -> String {
        guard let at = email.firstIndex(of: "@") else { return email }
        let name = String(email[..<at])
        let domain = String(email[email.index(after: at)...])
        let shown = name.count <= 2 ? String(name.prefix(1)) + "*" : String(name.prefix(2)) + "***"
        return shown + "@" + domain
    }

    static func displayLabel(_ user: CloudUser?) -> String {
        guard let user else { return "" }
        if !user.username.isEmpty { return user.username }
        if !user.email.isEmpty { return maskEmail(user.email) }
        if !user.displayName.isEmpty { return user.displayName }
        return "已登录"
    }

    // MARK: 纯逻辑（照搬网页版 cloud-sync.js）

    private static let excludeKeys: Set<String> = ["qb.cloudSync", "qb.wxTipClosed"]
    private static let trivialKeys: Set<String> = [
        "qb.theme", "qb.settings", "qb.exam.cfg", "qb.bankVersion",
    ]

    static func isSyncKey(_ key: String) -> Bool {
        key.hasPrefix("qb.") && !excludeKeys.contains(key)
    }

    static func isDirtyKey(_ key: String) -> Bool {
        isSyncKey(key) && !trivialKeys.contains(key)
            && !key.hasPrefix("qb.wrongbookReset.")
    }

    /// 键排序后的 JSON.stringify 等价串（转义规则与 JS 一致）。
    static func canonical(_ data: [String: String]) -> String {
        let pairs = data.keys.sorted().map { key in
            "\(jsonEscape(key)):\(jsonEscape(data[key] ?? ""))"
        }
        return "{" + pairs.joined(separator: ",") + "}"
    }

    private static func jsonEscape(_ string: String) -> String {
        var out = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
        return out
    }

    /// djb2：hash=5381 迭代 (h<<5)+h+charCode 取 uint32，格式 "base36:长度"。
    /// 长度与 charCode 均按 JS 的 UTF-16 语义。
    static func hashData(_ data: [String: String]) -> String {
        let text = canonical(data)
        var hash: UInt32 = 5381
        for unit in text.utf16 {
            hash = (hash &<< 5) &+ hash &+ UInt32(unit)
        }
        return String(hash, radix: 36) + ":\(text.utf16.count)"
    }

    static func dirtyHash(_ data: [String: String]) -> String {
        hashData(data.filter { isDirtyKey($0.key) })
    }

    private static func safeParse(_ text: String?) -> Any? {
        guard let text, let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    /// 本机是否有值得保护的记录（只有主题/设置/考试配置不算）。
    static func hasMeaningfulData(_ data: [String: String]) -> Bool {
        for (key, value) in data {
            if trivialKeys.contains(key) { continue }
            if key.hasPrefix("qb.wrongbookReset.") { continue }
            if value.isEmpty || value == "{}" || value == "[]" || value == "null" { continue }
            if key.hasPrefix("qb.progress.") {
                guard let progress = safeParse(value) as? [String: Any] else { continue }
                let records = (progress["records"] as? [String: Any])?.count ?? 0
                let saved = (progress["saved"] as? [Any])?.count ?? 0
                if records > 0 || saved > 0 { return true }
                continue
            }
            if key.hasPrefix("qb.wrongbook.") {
                if let book = safeParse(value) as? [String: Any],
                   let items = book["items"] as? [String: Any], !items.isEmpty {
                    return true
                }
                continue
            }
            if key == "qb.exam.history" {
                if let history = safeParse(value) as? [Any], !history.isEmpty { return true }
                continue
            }
            return true
        }
        return false
    }

    static func summarize(_ data: [String: String]) -> SyncSummary {
        var summary = SyncSummary()
        for (key, value) in data {
            if key.hasPrefix("qb.progress.") {
                if let progress = safeParse(value) as? [String: Any],
                   let records = progress["records"] as? [String: Any] {
                    summary.answered += records.count
                }
            } else if key.hasPrefix("qb.wrongbook.") {
                if let book = safeParse(value) as? [String: Any],
                   let items = book["items"] as? [String: Any] {
                    summary.wrong += items.count
                }
            } else if key == "qb.exam.history" {
                if let history = safeParse(value) as? [Any] {
                    summary.exams += history.count
                }
            }
        }
        return summary
    }

    /// 云端文档兼容三种形态：v3/v2 payload JSON 字符串、v1 data 平铺键、
    /// 以及数据库层把带点号键展开成嵌套对象或记录落在文档顶层。
    static func normalizeCloudData(_ doc: CloudDocument) -> [String: String] {
        let raw = safeParse(doc.rawJSONString) as? [String: Any] ?? [:]
        if let payload = doc.payload, !payload.isEmpty,
           let parsed = safeParse(payload) as? [String: Any] {
            var out: [String: String] = [:]
            flattenCloudInto(&out, node: parsed, prefix: "")
            if !out.isEmpty { return out }
        }
        if let dataString = raw["data"] as? String, !dataString.isEmpty,
           let parsed = safeParse(dataString) as? [String: Any] {
            var out: [String: String] = [:]
            flattenCloudInto(&out, node: parsed, prefix: "")
            if !out.isEmpty { return out }
        }
        if let dataObject = raw["data"] as? [String: Any] {
            var out: [String: String] = [:]
            flattenCloudInto(&out, node: dataObject, prefix: "")
            if !out.isEmpty { return out }
        }
        var out: [String: String] = [:]
        flattenCloudInto(&out, node: raw, prefix: "")
        return out
    }

    private static func flattenCloudInto(_ out: inout [String: String],
                                         node: [String: Any], prefix: String) {
        for (key, value) in node {
            let path = prefix.isEmpty ? key : prefix + "." + key
            if let string = value as? String, isSyncKey(path) {
                out[path] = string
                continue
            }
            if let child = value as? [String: Any],
               path == "qb" || path.hasPrefix("qb.") {
                flattenCloudInto(&out, node: child, prefix: path)
            }
        }
    }

    enum SyncAction {
        case upload
        case applyCloud
        case choose
        case none
        case empty
    }

    /// 决定同步动作（照搬网页版 decideSync）。
    static func decideSync(localData: [String: String], cloudDoc: CloudDocument?,
                           meta: SyncMeta, uid: String) -> SyncAction {
        guard let cloudDoc else {
            return hasMeaningfulData(localData) ? .upload : .empty
        }
        let cloudData = normalizeCloudData(cloudDoc)
        if !hasMeaningfulData(localData), !hasMeaningfulData(cloudData) { return .empty }
        if hashData(localData) == hashData(cloudData) { return .none }
        if !hasMeaningfulData(localData) { return .applyCloud }
        if !hasMeaningfulData(cloudData) {
            // 云端空、本机有：同账号或首次登录可直接上传，换账号须确认。
            if let metaUID = meta.uid, !metaUID.isEmpty, metaUID != uid { return .choose }
            return .upload
        }
        let sameAccount = meta.uid == uid
        if !sameAccount { return .choose }
        let cloudChanged = cloudDoc.updatedAt > (meta.cloudUpdatedAt ?? 0)
        let localChanged = meta.pending == true
            || (meta.lastHash != nil && meta.lastHash != hashData(localData))
        if localChanged, cloudChanged { return .choose }
        if localChanged { return .upload }
        if cloudChanged { return .applyCloud }
        return .choose
    }

    static func docBelongsToUser(_ doc: CloudDocument, uid: String) -> Bool {
        if uid.isEmpty { return false }
        return doc.openid == uid || doc.uid == uid
    }

    /// 优先有记录的文档，其次 updatedAt 新的。
    static func pickCloudDoc(_ docs: [CloudDocument], uid: String) -> CloudDocument? {
        let owned = docs.filter { doc in
            if doc.openid != nil || doc.uid != nil {
                return docBelongsToUser(doc, uid: uid)
            }
            return true
        }
        return owned.sorted { a, b in
            let aMeaningful = hasMeaningfulData(normalizeCloudData(a)) ? 1 : 0
            let bMeaningful = hasMeaningfulData(normalizeCloudData(b)) ? 1 : 0
            if aMeaningful != bMeaningful { return aMeaningful > bMeaningful }
            return a.updatedAt > b.updatedAt
        }.first
    }

    // MARK: 中级工题库重排迁移（v52，与网页版 migrateRecordData 一致）

    private static let bankVersionKey = "qb.bankVersion"
    private static let bankVersionCurrent = "2"
    private static let midJudgeAnswers =
        "1101100011010101101000111011101010101110000101111001101111010010000001110111100110110000110110100100111001010100110011"

    private static func mapMidIndex(_ index: Int) -> Int {
        if index < 0 || index >= 2027 { return index }
        if index < 1061 { return index }
        if index < 1179 { return 1322 + (index - 1061) }
        if index < 1265 { return 1061 + (index - 1179) }
        if index < 1437 { return 1150 + (index - 1265) }
        if index < 2024 { return 1440 + (index - 1437) }
        return 1147 + (index - 2024)
    }

    private static func convertMidPicks(oldIndex: Int, picked: Any?) -> Any? {
        guard let picked = picked as? [Any] else { return picked }
        if oldIndex < 1061 || oldIndex >= 1179 { return picked }
        return picked.map { value -> Any in
            if let string = value as? String {
                if string == "A" { return "true" }
                if string == "B" { return "false" }
            }
            return value
        }
    }

    private static func remapIndexArray(_ value: Any?) -> Any? {
        guard let list = value as? [Any] else { return value }
        return list.map { element -> Any in
            if let number = element as? NSNumber {
                return mapMidIndex(number.intValue)
            }
            return element
        }
    }

    private static func remapProgressData(_ input: [String: Any]) -> [String: Any] {
        var progress = input
        if let records = progress["records"] as? [String: Any] {
            var remapped: [String: Any] = [:]
            for (key, value) in records {
                let oldIndex = Int(key) ?? 0
                var record = value
                if var recordDict = value as? [String: Any], recordDict["picked"] is [Any] {
                    recordDict["picked"] = convertMidPicks(oldIndex: oldIndex, picked: recordDict["picked"])
                    record = recordDict
                }
                remapped[String(mapMidIndex(oldIndex))] = record
            }
            progress["records"] = remapped
        }
        progress["wrong"] = remapIndexArray(progress["wrong"])
        progress["saved"] = remapIndexArray(progress["saved"])
        progress["order"] = remapIndexArray(progress["order"])
        if let list = progress["list"] as? [Any] {
            let at = (progress["at"] as? NSNumber)?.intValue ?? 0
            let oldAt = max(0, min(at, max(0, list.count - 1)))
            let currentOld = list.isEmpty ? nil : (list[oldAt] as? NSNumber)?.intValue
            let mode = progress["mode"] as? String
            if mode == nil || mode == "order" {
                let ranges: [String: (Int, Int)] = [
                    "all": (0, 2027), "single": (0, 1150), "multi": (1150, 1322),
                    "judge": (1322, 2027), "short": (0, 0),
                ]
                let range = ranges[progress["type"] as? String ?? ""] ?? (0, 2027)
                let newList = Array(range.0..<range.1)
                progress["list"] = newList
                if let currentOld, let position = newList.firstIndex(of: mapMidIndex(currentOld)) {
                    progress["at"] = position
                } else {
                    progress["at"] = min(oldAt, max(0, newList.count - 1))
                }
            } else {
                progress["list"] = remapIndexArray(list)
                progress["at"] = oldAt
            }
        }
        return progress
    }

    private static func remapWrongbookData(_ input: [String: Any]) -> [String: Any] {
        var book = input
        guard let items = book["items"] as? [String: Any] else { return book }
        var remapped: [String: Any] = [:]
        for (key, value) in items {
            let oldIndex = Int(key) ?? 0
            var record = value
            if var recordDict = value as? [String: Any], recordDict["picked"] is [Any] {
                recordDict["picked"] = convertMidPicks(oldIndex: oldIndex, picked: recordDict["picked"])
                record = recordDict
            }
            remapped[String(mapMidIndex(oldIndex))] = record
        }
        book["items"] = remapped
        return book
    }

    private static func remapExamData(_ input: [String: Any]) -> [String: Any] {
        var entry = input
        var judgeMoved: [Int] = []
        if let items = entry["items"] as? [Any] {
            entry["items"] = items.map { element -> Any in
                guard var item = element as? [String: Any] else { return element }
                let bank = item["bank"] as? String ?? "biandian-mid"
                if bank != "biandian-mid" { return item }
                let oldIndex = (item["index"] as? NSNumber)?.intValue ?? 0
                if oldIndex >= 1061, oldIndex < 1179 { judgeMoved.append(oldIndex) }
                item["index"] = mapMidIndex(oldIndex)
                return item
            }
        }
        if entry["ids"] != nil {
            entry["ids"] = remapIndexArray(entry["ids"])
        }
        if let answers = entry["answers"] as? [String: Any] {
            var remapped: [String: Any] = [:]
            for (key, value) in answers {
                var bank = "biandian-mid"
                var index: Int?
                if let colon = key.firstIndex(of: ":") {
                    bank = String(key[..<colon])
                    index = Int(key[key.index(after: colon)...])
                } else {
                    index = Int(key)
                }
                guard bank == "biandian-mid", let index else {
                    remapped[key] = value
                    continue
                }
                remapped[bank + ":" + String(mapMidIndex(index))] =
                    convertMidPicks(oldIndex: index, picked: value)
            }
            entry["answers"] = remapped
        }
        if !judgeMoved.isEmpty, var byType = entry["byType"] as? [String: Any],
           var single = byType["single"] as? [String: Any],
           ((single["total"] as? NSNumber)?.intValue ?? 0) > 0 {
            var judge = byType["judge"] as? [String: Any] ?? ["right": 0, "total": 0]
            var singleTotal = (single["total"] as? NSNumber)?.intValue ?? 0
            var singleRight = (single["right"] as? NSNumber)?.intValue ?? 0
            var judgeTotal = (judge["total"] as? NSNumber)?.intValue ?? 0
            var judgeRight = (judge["right"] as? NSNumber)?.intValue ?? 0
            let answers = entry["answers"] as? [String: Any] ?? [:]
            for oldIndex in judgeMoved {
                if singleTotal <= 0 { break }
                singleTotal -= 1
                judgeTotal += 1
                let picks = answers["biandian-mid:" + String(mapMidIndex(oldIndex))] as? [Any]
                let answerIndex = midJudgeAnswers.index(
                    midJudgeAnswers.startIndex, offsetBy: oldIndex - 1061
                )
                let correct = midJudgeAnswers[answerIndex] == "1" ? "true" : "false"
                if let picks, picks.count == 1, (picks[0] as? String) == correct, singleRight > 0 {
                    singleRight -= 1
                    judgeRight += 1
                }
            }
            single["total"] = singleTotal
            single["right"] = singleRight
            judge["total"] = judgeTotal
            judge["right"] = judgeRight
            if singleTotal <= 0 { byType.removeValue(forKey: "single") } else { byType["single"] = single }
            if judgeTotal <= 0 { byType.removeValue(forKey: "judge") } else { byType["judge"] = judge }
            entry["byType"] = byType
        }
        return entry
    }

    /// 输入/输出都是 {qb.*: string} 形态。返回 (data, migrated)。
    static func migrateRecordData(_ data: [String: String]) -> (data: [String: String], migrated: Bool) {
        var out = data
        if out[bankVersionKey] == bankVersionCurrent {
            return (out, false)
        }
        func transform(_ key: String, _ fn: (Any) -> Any) {
            guard let text = out[key], let parsed = safeParse(text) else { return }
            let result = fn(parsed)
            if let json = CloudBaseClient.jsonString(result) {
                out[key] = json
            }
        }
        transform("qb.progress.biandian-mid") { value -> Any in
            guard let dict = value as? [String: Any] else { return value }
            return remapProgressData(dict)
        }
        transform("qb.wrongbook.biandian-mid") { value -> Any in
            guard let dict = value as? [String: Any] else { return value }
            return remapWrongbookData(dict)
        }
        transform("qb.exam") { value -> Any in
            guard let dict = value as? [String: Any] else { return value }
            return remapExamData(dict)
        }
        transform("qb.exam.history") { value -> Any in
            guard let list = value as? [Any] else { return value }
            return list.map { element -> Any in
                guard let dict = element as? [String: Any] else { return element }
                return remapExamData(dict)
            }
        }
        out[bankVersionKey] = bankVersionCurrent
        return (out, true)
    }
}
