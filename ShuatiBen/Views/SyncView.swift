import SwiftUI

/// 云同步页：未登录时坚果云账号 + 应用密码表单；
/// 已登录时账号、状态、诊断、立即同步、手动上传/拉取、退出登录；
/// 冲突时弹窗选择保留本机还是云端记录（默认倾向本机）。
/// 与 HomeView 约定：sheet 中以 SyncView(store:sync:) 呈现。
struct SyncView: View {
    private let store: AppStore
    @ObservedObject private var sync: SyncEngine
    @Environment(\.dismiss) private var dismiss

    @State private var identity: String = ""
    @State private var password: String = ""
    @State private var showPassword: Bool = false
    @State private var didPrefill: Bool = false

    init(store: AppStore, sync: SyncEngine) {
        self.store = store
        self.sync = sync
    }

    var body: some View {
        NavigationStack {
            Form {
                if sync.isLoggedIn {
                    loggedInSections
                } else {
                    loginSections
                }
                if !sync.actionMessage.isEmpty {
                    Section {
                        Text(sync.actionMessage)
                            .font(.footnote)
                            .foregroundStyle(sync.actionMessageIsError ? Color.red : Color.secondary)
                    }
                }
            }
            .navigationTitle("云端同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear(perform: prefill)
            .alert(
                "选择要保留的记录",
                isPresented: Binding(
                    get: { sync.pendingChoice != nil },
                    set: { _ in }
                ),
                presenting: sync.pendingChoice
            ) { _ in
                Button("用本机记录（推荐）") {
                    Task { await sync.resolveChoice(useLocal: true) }
                }
                Button("用云端记录", role: .destructive) {
                    Task { await sync.resolveChoice(useLocal: false) }
                }
            } message: { choice in
                Text(choiceMessage(choice))
            }
            .alert(
                sync.pendingForce?.title ?? "确认同步",
                isPresented: Binding(
                    get: { sync.pendingForce != nil },
                    set: { _ in }
                ),
                presenting: sync.pendingForce
            ) { _ in
                Button("确认执行", role: .destructive) {
                    Task { await sync.confirmForce() }
                }
                Button("取消", role: .cancel) {
                    sync.cancelForce()
                }
            } message: { force in
                Text(force.message)
            }
        }
    }

    // MARK: 未登录

    @ViewBuilder
    private var loginSections: some View {
        Section {
            Text("iOS 版云同步走坚果云：登录后刷题进度、错题本、收藏和考试记录会同步到你坚果云的「刷题本同步」文件夹。未登录也可以正常刷题，记录只存在本机。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if sync.status == .kicked {
                Text(SyncEngine.kickedText)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }

        Section {
            TextField("坚果云账号（邮箱或手机号）", text: $identity)
                .keyboardType(.emailAddress)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Group {
                    if showPassword {
                        TextField("应用密码（不是登录密码）", text: $password)
                    } else {
                        SecureField("应用密码（不是登录密码）", text: $password)
                    }
                }
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                Button(showPassword ? "隐藏" : "显示") {
                    showPassword.toggle()
                }
                .buttonStyle(.glass)
                .font(.footnote)
            }
            Button {
                Task { await sync.signIn(identity: identity, password: password) }
            } label: {
                HStack {
                    Spacer()
                    if sync.isWorking {
                        ProgressView()
                    }
                    Text("登录并同步").fontWeight(.semibold)
                    Spacer()
                }
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .disabled(sync.isWorking || identity.isEmpty || password.isEmpty)
        }

        Section {
            Text("应用密码不是登录密码：请先在坚果云网页登录，进入「账户信息—安全选项」，在「第三方应用管理」里添加应用并生成应用密码，再把生成的应用密码填到上面。账号和应用密码只保存在本机钥匙串里。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("首次登录时如果坚果云里已有同步文件、且本机也有记录，App 会让你选择保留哪一份，不会直接覆盖；拿不准就选「用本机记录」。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: 已登录

    @ViewBuilder
    private var loggedInSections: some View {
        Section {
            HStack(spacing: 8) {
                Circle()
                    .fill(sync.statusDotColor)
                    .frame(width: 9, height: 9)
                    .accessibilityHidden(true)
                Text("已登录：\(sync.userLabel) · \(sync.statusLabel)")
                    .font(.subheadline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("云端同步，\(sync.statusLabel)")
            if !sync.statusText.isEmpty, sync.statusText != sync.statusLabel {
                Text(sync.statusText)
                    .font(.footnote)
                    .foregroundStyle(sync.status == .error ? Color.red : Color.secondary)
            }
            if !sync.lastSyncText.isEmpty {
                Text(sync.lastSyncText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        Section("诊断") {
            diagnosticRow(title: "坚果云账号", value: sync.userLabel)
            diagnosticRow(title: "同步文件", value: "刷题本同步/shuati-sync.json")
            diagnosticRow(title: "本机", value: sync.diagnostics.local.text)
            if let cloud = sync.diagnostics.cloud {
                diagnosticRow(title: "云端", value: cloud.text + (sync.diagnostics.cloudUpdatedAt.map { "（更新于 \(SyncEngine.formatTime($0))）" } ?? ""))
            } else {
                diagnosticRow(title: "云端", value: "尚未检查（点「立即同步」或下面任一按钮会先读取云端）")
            }
            diagnosticRow(
                title: "上次上传 / 拉取",
                value: "\(sync.diagnostics.lastUploadText) / \(sync.diagnostics.lastPullText)"
            )
            if let lastCheck = sync.diagnostics.lastCheckText {
                diagnosticRow(title: "上次检查", value: lastCheck)
            }
        }

        Section {
            Button {
                Task { await sync.syncNow() }
            } label: {
                HStack {
                    Spacer()
                    if sync.isWorking {
                        ProgressView()
                    }
                    Text("立即同步").fontWeight(.semibold)
                    Spacer()
                }
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .disabled(sync.isWorking)
            Button("上传本机记录到云端") {
                Task { await sync.forceUpload() }
            }
            .buttonStyle(.glass)
            .disabled(sync.isWorking)
            Button("拉取云端记录到本机") {
                Task { await sync.forcePull() }
            }
            .buttonStyle(.glass)
            .disabled(sync.isWorking)
        }

        Section {
            Button("退出登录", role: .destructive) {
                Task { await sync.signOut() }
            }
            .buttonStyle(.glass)
            .disabled(sync.isWorking)
        }
    }

    private func diagnosticRow(title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.footnote)
    }

    // MARK: 辅助

    private func choiceMessage(_ choice: SyncChoice) -> String {
        var cloudLine = "云端记录：\(choice.cloud.text)"
        if let updatedAt = choice.cloudUpdatedAt {
            cloudLine += "，更新于 \(SyncEngine.formatTime(updatedAt))"
            if let device = choice.cloudDevice, !device.isEmpty {
                cloudLine += "（\(device)）"
            }
        }
        return """
        本机和坚果云都有刷题记录且不一样，选一份保留，另一份会被覆盖。选之前请核对两边题数；拿不准就选「用本机记录」。

        本机记录：\(choice.local.text)
        \(cloudLine)
        """
    }

    /// 记住上次登录的坚果云账号（应用密码存 Keychain，不在此预填），打开登录页自动预填账号。
    private func prefill() {
        _ = store
        guard !didPrefill else { return }
        didPrefill = true
        let remembered = sync.rememberedLoginId
        if !remembered.isEmpty {
            identity = remembered
        }
    }
}
