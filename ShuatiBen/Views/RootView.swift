import SwiftUI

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

/// 我的页：云同步入口、使用说明、主题与版本信息。
struct MineView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var sync: SyncEngine
    @State private var showSync: Bool = false

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1"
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
                                Text("刷题、模考、云同步、导入题库怎么用")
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
