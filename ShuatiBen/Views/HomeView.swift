import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var sync: SyncEngine

    @State private var query: String = ""
    @State private var showSync: Bool = false
    @State private var resetTarget: BankID?
    @State private var showImport: Bool = false
    @State private var renameTarget: BankID?
    @State private var renameText: String = ""
    @State private var deleteTarget: BankID?

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchResults: [Question] {
        let keyword = trimmedQuery
        guard !keyword.isEmpty else { return [] }
        var results: [Question] = []
        for bank in BankStore.banks {
            for question in bank.questions
            where question.stem.localizedCaseInsensitiveContains(keyword) {
                results.append(question)
                if results.count >= 50 { return results }
            }
        }
        return results
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    searchField
                    if trimmedQuery.isEmpty {
                        ForEach(store.allBankIDs, id: \.self) { bank in
                            bankCard(bank)
                        }
                        examCard
                        importCard
                    } else {
                        searchSection
                    }
                    footer
                }
                .padding(16)
            }
            .background(Theme.ambientBackground)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSync) {
                SyncView(store: store, sync: sync)
            }
            .sheet(isPresented: $showImport) {
                ImportView()
            }
            .alert("重命名题库", isPresented: renameBinding) {
                TextField("题库名称", text: $renameText)
                Button("取消", role: .cancel) { renameTarget = nil }
                Button("确定") {
                    if let bank = renameTarget {
                        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.isEmpty { store.renameImportedBank(bank, to: name) }
                    }
                    renameTarget = nil
                }
            }
            .alert("删除题库", isPresented: deleteBinding) {
                Button("取消", role: .cancel) { deleteTarget = nil }
                Button("删除", role: .destructive) {
                    if let bank = deleteTarget { store.deleteImportedBank(bank) }
                    deleteTarget = nil
                }
            } message: {
                Text("题库和它的刷题记录、错题本都会被删掉，不能恢复。")
            }
            .alert("重新刷题", isPresented: resetAlertBinding) {
                Button("取消", role: .cancel) { resetTarget = nil }
                Button("确定", role: .destructive) {
                    if let bank = resetTarget {
                        store.resetBank(bank: bank)
                    }
                    resetTarget = nil
                }
            } message: {
                Text("只清空作答记录和正确率，收藏、错题本、考试历史都保留。")
            }
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })
    }

    private var resetAlertBinding: Binding<Bool> {
        Binding(
            get: { resetTarget != nil },
            set: { if !$0 { resetTarget = nil } }
        )
    }

    // MARK: - 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
          HStack(alignment: .center, spacing: 12) {
            Text("刷题本")
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer()
            NavigationLink {
                HelpView()
            } label: {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 22))
                    .foregroundColor(Theme.textSecondary)
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("使用说明")
            Button {
                showSync = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(sync.statusDotColor)
                        .frame(width: 8, height: 8)
                    Text("云同步")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundColor(Theme.accent)
                .padding(.horizontal, 12)
                .frame(height: 40)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("云同步")
          }
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("变配电中级工 · 高级工")
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
            Spacer()
            Text("Designed by @Xiao")
                .font(.caption2)
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
          }
        }
    }

    // MARK: - 搜索

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(Theme.textSecondary)
            TextField("搜题干关键词（跨题库）", text: $query)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Theme.textSecondary)
                }
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(searchResults.isEmpty
                 ? "没搜到包含「\(trimmedQuery)」的题"
                 : "搜到 \(searchResults.count) 题\(searchResults.count >= 50 ? "（只显示前 50 题）" : "")")
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
            ForEach(searchResults) { question in
                NavigationLink {
                    QuizView(bank: question.bank, startIndex: question.index)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(question.bank.shortName) · 第 \(question.index + 1) 题 · \(question.type.label)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Theme.accent)
                        Text(question.stem)
                            .font(.subheadline)
                            .foregroundColor(Theme.textPrimary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 题库卡

    private func bankCard(_ bank: BankID) -> some View {
        let total = BankStore.bank(bank).questions.count
        let stats = store.stats(bank: bank)
        let wrongCount = store.wrongbooks[bank]?.items.count ?? 0
        let answered = stats.right + stats.wrong
        let accuracy = answered > 0 ? Int((Double(stats.right) / Double(answered) * 100).rounded()) : nil
        let fraction = total > 0 ? min(1.0, Double(stats.done) / Double(total)) : 0

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text(bank.name)
                    .font(.headline)
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                if let accuracy = accuracy {
                    Text("正确率 \(accuracy)%")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Theme.accentSoft)
                        .cornerRadius(10)
                }
                Menu {
                    Button {
                        resetTarget = bank
                    } label: {
                        Label("重新刷题", systemImage: "arrow.counterclockwise")
                    }
                    if bank.isImported {
                        Button {
                            renameText = bank.name
                            renameTarget = bank
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            deleteTarget = bank
                        } label: {
                            Label("删除题库", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundColor(Theme.textSecondary)
                        .frame(width: 32, height: 24)
                }
                .accessibilityLabel("\(bank.name)菜单")
            }

            Text(total > 0
                 ? "\(total) 题" + (stats.done > 0 ? " · 已答 \(stats.done) 题" : " · 还没开始")
                 : "题库加载失败")
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)

            HStack(spacing: 10) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Theme.separator.opacity(0.35))
                        Capsule()
                            .fill(Theme.accent)
                            .frame(width: geo.size.width * CGFloat(fraction))
                    }
                }
                .frame(height: 6)
                Text("\(stats.done)/\(total)")
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
            }

            HStack(spacing: 12) {
                NavigationLink {
                    QuizView(bank: bank)
                } label: {
                    Text(stats.done > 0 ? "继续刷题" : "开始刷题")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Theme.accentText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                }
                .buttonStyle(.glass)
                .tint(Theme.accent)
                NavigationLink {
                    WrongbookView(bank: bank)
                } label: {
                    Text(wrongCount > 0 ? "错题本 · \(wrongCount)" : "错题本")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Theme.red)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                }
                .buttonStyle(.glass)
                .tint(Theme.red)
            }
        }
        .cardStyle()
    }

    // MARK: - 模拟考试入口

    private var examCard: some View {
        NavigationLink {
            ExamView()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("模拟考试")
                        .font(.headline)
                        .foregroundColor(Theme.textPrimary)
                    Text(examSubtitle)
                        .font(.subheadline)
                        .foregroundColor(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
        .buttonStyle(.plain)
    }

    // MARK: - 导入题库入口（模拟考试下面）

    private var importCard: some View {
        Button {
            showImport = true
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("导入题库")
                        .font(.headline)
                        .foregroundColor(Theme.textPrimary)
                    Text("Excel / 文字版 PDF 自动识别，导入后和内置题库一样刷")
                        .font(.subheadline)
                        .foregroundColor(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Theme.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
        .buttonStyle(.plain)
    }

    private var examSubtitle: String {
        if store.exam != nil {
            return "有一场考试进行中，点进去接着考"
        }
        if !store.history.isEmpty {
            return "按题型抽题 · 已考 \(store.history.count) 场，历史在里面看"
        }
        return "按题型抽题，交卷看得分与回顾"
    }

    private var footer: some View {
        Text("关注公众号「悲伤的笑嘻嘻」· 反馈报错 txtx1018@163.com")
            .font(.caption)
            .foregroundColor(Theme.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
    }
}
