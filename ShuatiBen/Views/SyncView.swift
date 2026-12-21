import SwiftUI

/// 云同步页：未登录时用户名密码 / 邮箱验证码两页签；
/// 已登录时账号、状态、诊断、立即同步、手动上传/拉取、退出登录；
/// 冲突时弹窗选择保留本机还是云端记录。
/// 与 HomeView 约定：sheet 中以 SyncView(store:sync:) 呈现。
struct SyncView: View {
    private let store: AppStore
    @ObservedObject private var sync: SyncEngine
    @Environment(\.dismiss) private var dismiss

    private enum LoginTab: String, CaseIterable {
        case username = "用户名密码"
        case email = "邮箱验证码"
    }

    @State private var tab: LoginTab = .username
    @State private var identity: String = ""
    @State private var password: String = ""
    @State private var showPassword: Bool = false
    @State private var email: String = ""
    @State private var code: String = ""
    @State private var showRegisterInfo: Bool = false
    @State private var countdown: Int = 0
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
                    .buttonStyle(.glass)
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
                Button("用云端记录") {
                    Task { await sync.resolveChoice(useLocal: false) }
                }
                Button("用本机记录", role: .destructive) {
                    Task { await sync.resolveChoice(useLocal: true) }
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
            Text("登录后刷题进度、错题本、收藏和考试记录会同步到云端。未登录也可以正常刷题，记录只存在本机。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if sync.status == .kicked {
                Text(SyncEngine.kickedText)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            Picker("登录方式", selection: $tab) {
                ForEach(LoginTab.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
        }

        if tab == .username {
            Section {
                TextField("用户名或邮箱", text: $identity)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Group {
                        if showPassword {
                            TextField("密码（8–32 位，含字母和数字）", text: $password)
                        } else {
                            SecureField("密码（8–32 位，含字母和数字）", text: $password)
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
                DisclosureGroup("没有账号？查看开通方式", isExpanded: $showRegisterInfo) {
                    Text("用户名账号无需绑定邮箱：请管理员在 CloudBase 控制台「身份认证 → 用户管理 → 新建用户」里只填用户名和密码创建账号。创建后回到上方，填用户名和密码即可登录同步。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("App 内不能直接用用户名+密码自助注册（CloudBase 官方限制，防批量注册无效账号）。如需自助开通，也可改用邮箱验证码登录，首次验证会自动创建邮箱账号；这不是用户名账号的必填步骤。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("改用邮箱验证码登录") {
                        tab = .email
                    }
                    .buttonStyle(.glass)
                    .font(.footnote)
                }
            }
        } else {
            Section {
                HStack {
                    TextField("请输入邮箱", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(countdown > 0 ? "\(countdown) 秒后重发" : "发送验证码") {
                        Task {
                            if await sync.sendEmailCode(email: email) {
                                startCountdown()
                            }
                        }
                    }
                    .buttonStyle(.glass)
                    .font(.footnote)
                    .disabled(sync.isWorking || countdown > 0 || email.isEmpty)
                }
                TextField("请输入邮箱验证码", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                Button {
                    Task { await sync.signInWithEmailCode(email: email, code: code) }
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
                .disabled(sync.isWorking || email.isEmpty || code.isEmpty)
            }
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
            diagnosticRow(
                title: "账号",
                value: sync.userLabel
                    + (sync.diagnostics.uidTail.isEmpty ? "" : "（uid …\(sync.diagnostics.uidTail)）")
            )
            diagnosticRow(title: "本机", value: sync.diagnostics.local.text)
            if let cloud = sync.diagnostics.cloud {
                var value = cloud.text
                if let updatedAt = sync.diagnostics.cloudUpdatedAt {
                    value += "（更新于 \(SyncEngine.formatTime(updatedAt))）"
                }
                diagnosticRow(title: "云端", value: value)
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
        本机和云端都有刷题记录且不一样，选一份保留，另一份会被覆盖。选之前请核对两边题数。

        本机记录：\(choice.local.text)
        \(cloudLine)
        """
    }

    /// 记住上次登录的用户名/邮箱（不存密码），打开登录页自动预填；
    /// 记住的是邮箱时切到邮箱页签，记住的是用户名时停在用户名页签只需输密码。
    private func prefill() {
        _ = store
        guard !didPrefill else { return }
        didPrefill = true
        let remembered = sync.rememberedLoginId
        guard !remembered.isEmpty else { return }
        if remembered.contains("@") {
            email = remembered
            identity = remembered
            tab = .email
        } else {
            identity = remembered
            tab = .username
        }
    }

    private func startCountdown() {
        countdown = 60
        Task { @MainActor in
            while countdown > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if countdown > 0 { countdown -= 1 }
            }
        }
    }
}
