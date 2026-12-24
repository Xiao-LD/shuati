import SwiftUI
import UniformTypeIdentifiers

/// 底部 Tab 栏：主页 / 模拟考试 / 我的（iOS 26 原生玻璃 TabView）。
/// 每个 Tab 各自一个导航栈，子页面返回上一页、切 Tab 不丢栈。
struct RootView: View {
    @State private var selection: Int = 0

    var body: some View {
        TabView(selection: $selection) {
            Tab("主页", systemImage: "house.fill", value: 0) {
                HomeView()
            }
            Tab("模拟考试", systemImage: "doc.text.fill", value: 1) {
                NavigationStack {
                    ExamView()
                }
            }
            Tab("我的", systemImage: "person.fill", value: 2) {
                MineView()
            }
        }
    }
}

/// 我的页：云同步入口、备份与恢复、使用说明、主题与版本信息。
struct MineView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var sync: SyncEngine
    @State private var showSync: Bool = false
    @State private var shareItem: ShareItem?
    @State private var showImporter: Bool = false
    @State private var pendingBackup: PendingBackup?
    @State private var notice: Notice?

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "2"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("我的")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(Theme.textPrimary)

                    Button {
                        showSync = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "cloud.fill")
                                .foregroundColor(Theme.accent)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("云同步")
                                    .font(.headline)
                                    .foregroundColor(Theme.textPrimary)
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(sync.statusDotColor)
                                        .frame(width: 7, height: 7)
                                    Text(sync.statusLabel)
                                        .font(.subheadline)
                                        .foregroundColor(Theme.textSecondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                    }
                    .buttonStyle(.plain)

                    backupCard

                    NavigationLink {
                        HelpView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "questionmark.circle.fill")
                                .foregroundColor(Theme.accent)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("使用说明")
                                    .font(.headline)
                                    .foregroundColor(Theme.textPrimary)
                                Text("刷题、模考、云同步、备份、导入题库怎么用")
                                    .font(.subheadline)
                                    .foregroundColor(Theme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 10) {
                        infoRow(title: "主题", value: "海盐蓝 · 跟随系统深浅色")
                        Divider()
                        infoRow(title: "版本", value: versionText)
                        Divider()
                        infoRow(title: "公众号", value: "悲伤的笑嘻嘻")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()

                    Text("反馈报错 txtx1018@163.com")
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                }
                .padding(16)
            }
            .background(Theme.ambientBackground)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSync) {
                SyncView(store: store, sync: sync)
            }
            .alert(
                "导入备份",
                isPresented: Binding(
                    get: { pendingBackup != nil },
                    set: { if !$0 { pendingBackup = nil } }
                ),
                presenting: pendingBackup
            ) { backup in
                Button("取消", role: .cancel) {}
                Button("覆盖恢复", role: .destructive) {
                    restore(backup)
                }
            } message: { backup in
                Text(confirmMessage(backup))
            }
            .alert(
                notice?.title ?? "",
                isPresented: Binding(
                    get: { notice != nil },
                    set: { if !$0 { notice = nil } }
                ),
                presenting: notice
            ) { _ in
                Button("好", role: .cancel) {}
            } message: { item in
                Text(item.message)
            }
        }
    }

    // MARK: 备份与恢复

    private var backupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "archivebox.fill")
                    .foregroundColor(Theme.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text("备份与恢复")
                        .font(.headline)
                        .foregroundColor(Theme.textPrimary)
                    Text("本机记录：\(SyncEngine.summarize(store.exportSyncData()).text)")
                        .font(.subheadline)
                        .foregroundColor(Theme.textSecondary)
                }
                Spacer()
            }
            Text("把刷题记录导出成备份文件存好，换手机或重装后可导入恢复；iOS 与安卓备份互通。")
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button {
                    exportBackup()
                } label: {
                    Label("导出备份", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
                Button {
                    showImporter = true
                } label: {
                    Label("导入备份", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .sheet(item: $shareItem) { item in
            ActivityShareSheet(items: [item.url])
        }
        // .data 兜底：微信等渠道转存的 .json 有时类型识别不准，
        // 先保证可选，选错文件由 BackupFile.parse 校验报错。
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json, .data]) { result in
            handleImportPick(result)
        }
    }

    private func exportBackup() {
        do {
            shareItem = ShareItem(url: try BackupFile.writeExportFile(store: store))
        } catch {
            notice = Notice(title: "导出失败",
                            message: "生成备份文件失败：\(error.localizedDescription)")
        }
    }

    private func handleImportPick(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            let nsError = error as NSError
            // 用户取消选择不算失败，不弹窗。
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
                return
            }
            notice = Notice(title: "导入失败",
                            message: "选择文件失败：\(error.localizedDescription)")
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let raw = try Data(contentsOf: url)
                pendingBackup = try BackupFile.parse(raw)
            } catch let error as BackupError {
                notice = Notice(title: "导入失败", message: error.message)
            } catch {
                notice = Notice(title: "导入失败",
                                message: "读取文件失败：\(error.localizedDescription)")
            }
        }
    }

    private func confirmMessage(_ backup: PendingBackup) -> String {
        """
        备份日期：\(BackupFile.dateText(backup.exportedAt))（\(BackupFile.platformText(backup.platform))导出）
        \(backup.summary.text)

        导入将覆盖本机现有刷题记录（进度、错题本、收藏、考试历史），确定继续吗？建议先导出一份当前记录再导入。
        """
    }

    private func restore(_ backup: PendingBackup) {
        store.restoreBackup(backup.data)
        let summary = backup.summary.text
        // 等确认弹窗收起后再弹成功提示，避免两个 alert 抢呈现。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            notice = Notice(title: "恢复成功",
                            message: "已恢复备份记录：\(summary)。")
        }
    }

    private func infoRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundColor(Theme.textPrimary)
            Spacer()
            Text(value)
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
        }
    }
}

private struct ShareItem: Identifiable {
    let id = UUID()
    var url: URL
}

private struct Notice: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}
