import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 导入题库：选文件后自动判断 Excel/PDF 解析，预览确认后生成新题库。
struct ImportView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var showPicker = false
    @State private var parsing = false
    @State private var errorText: String?
    @State private var questions: [ImportedQuestion] = []
    @State private var keepIssues: Set<UUID> = []
    @State private var bankName: String = ""
    @State private var doneText: String?
    // 解析完成时一次性算好的统计/问题列表，避免 body 每次重算 filter（滚动卡顿主因）
    @State private var issues: [ImportedQuestion] = []
    @State private var cleanCount = 0
    @State private var typeCounts: [QuestionType: Int] = [:]
    @State private var issuesExpanded = true
    @State private var issueLimit = 50

    private var finalCount: Int { cleanCount + keepIssues.count }
    private var finalQuestions: [ImportedQuestion] {
        questions.filter { $0.issue == nil || keepIssues.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    introCard
                    if parsing {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在解析…").foregroundColor(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .cardStyle()
                    }
                    if let errorText {
                        Text(errorText)
                            .font(.subheadline)
                            .foregroundColor(Theme.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cardStyle()
                    }
                    if !questions.isEmpty {
                        previewSection
                    }
                    if let doneText {
                        Text(doneText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Theme.green)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cardStyle()
                    }
                }
                .padding(16)
            }
            .background(Theme.ambientBackground)
            .navigationTitle("导入题库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .fixedSize()
                }
            }
            .sheet(isPresented: $showPicker) {
                DocumentPicker(
                    onPick: { url in
                        showPicker = false
                        handlePick(.success([url]))
                    },
                    onCancel: { showPicker = false }
                )
                .ignoresSafeArea()
            }
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选择 Excel 或 PDF 题库文件")
                .font(.headline)
                .foregroundColor(Theme.textPrimary)
            Text("App 会自动判断文件类型：Excel 请按模板列顺序（题型、题干、选项A-D、答案、解析）；PDF 需为文字版，按「题号. 题干 A.… 答案：X」排版拆题。导入的题库只存在本机，可刷题、记错题、做模考。")
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
            Button {
                showPicker = true
            } label: {
                Label("选择文件", systemImage: "doc.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var previewSection: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("解析结果").font(.headline)
                Text("共 \(questions.count) 题：单选 \(typeCounts[.single] ?? 0) · 多选 \(typeCounts[.multi] ?? 0) · 判断 \(typeCounts[.judge] ?? 0)；干净 \(cleanCount) 题，有问题 \(issues.count) 题。")
                    .font(.subheadline).foregroundColor(Theme.textSecondary)
                TextField("题库名称", text: $bankName).textFieldStyle(.roundedBorder)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()

            if !issues.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(.snappy) { issuesExpanded.toggle() }
                    } label: {
                        HStack {
                            Text("有问题的题（默认丢弃，勾选保留）")
                                .font(.subheadline.weight(.semibold)).foregroundColor(Theme.orange)
                            Spacer()
                            Image(systemName: issuesExpanded ? "chevron.up" : "chevron.down")
                                .foregroundColor(Theme.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, issuesExpanded ? 10 : 0)
                    if issuesExpanded {
                        // 分页渲染：默认 50 条，点「显示更多」再加，避免上千行玻璃按钮同时渲染
                        ForEach(issues.prefix(issueLimit)) { q in
                            IssueRow(question: q, kept: keepIssues.contains(q.id)) {
                                if keepIssues.contains(q.id) { keepIssues.remove(q.id) }
                                else { keepIssues.insert(q.id) }
                            }
                            .equatable()
                        }
                        if issues.count > issueLimit {
                            Button("显示更多（已显示 \(issueLimit)/\(issues.count)）") {
                                issueLimit += 100
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(Theme.accentText)
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.top, 10)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
            }

            Button { confirmImport() } label: {
                Text("导入 \(finalCount) 题")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent).tint(Theme.accent)
            .disabled(finalCount == 0)
        }
    }

    private func handlePick(_ result: Result<[URL], Error>) {
        errorText = nil
        doneText = nil
        switch result {
        case .failure(let error):
            errorText = "选择文件失败：\(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            parsing = true
            questions = []
            issues = []
            cleanCount = 0
            typeCounts = [:]
            keepIssues = []
            bankName = url.deletingPathExtension().lastPathComponent
            DispatchQueue.global(qos: .userInitiated).async {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let parsed = try BankImporter.parse(url: url)
                    // 统计在后台线程一次算好，主线程只赋值
                    let parsedIssues = parsed.filter { $0.issue != nil }
                    var counts: [QuestionType: Int] = [:]
                    for q in parsed { counts[q.type, default: 0] += 1 }
                    DispatchQueue.main.async {
                        questions = parsed
                        issues = parsedIssues
                        cleanCount = parsed.count - parsedIssues.count
                        typeCounts = counts
                        issueLimit = 50
                        issuesExpanded = true
                        parsing = false
                    }
                } catch {
                    DispatchQueue.main.async {
                        errorText = error.localizedDescription
                        parsing = false
                    }
                }
            }
        }
    }

    private func confirmImport() {
        let name = bankName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = name.isEmpty ? "导入题库" : name
        if store.addImportedBank(name: finalName, questions: finalQuestions) != nil {
            doneText = "已导入「\(finalName)」共 \(finalQuestions.count) 题，回到首页就能刷。"
            questions = []
            issues = []
            cleanCount = 0
            typeCounts = [:]
            keepIssues = []
        } else {
            errorText = "保存题库失败，请重试。"
        }
    }
}



/// 问题题行：轻量纯色行（无玻璃/无阴影、固定高度），Equatable 避免滚动时重渲染。
private struct IssueRow: View, Equatable {
    let question: ImportedQuestion
    let kept: Bool
    let toggle: () -> Void
    static func == (a: IssueRow, b: IssueRow) -> Bool {
        a.question.id == b.question.id && a.kept == b.kept
    }
    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: kept ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(kept ? Theme.accent : Theme.textSecondary)
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(question.stem).font(.subheadline).lineLimit(2)
                        .foregroundColor(Theme.textPrimary)
                        .multilineTextAlignment(.leading)
                    Text(question.issue ?? "").font(.caption).lineLimit(1)
                        .foregroundColor(Theme.orange)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 系统文档选择器桥接：SwiftUI fileImporter 配 [.data] 在用户真机上仍把
/// xlsx/pdf 灰掉选不了，改用 UIDocumentPickerViewController。
/// 类型以 .item（public.item，一切文件都符合）打底保证可选，再显式声明
/// xlsx/xls 的 imported UTType 与 pdf/spreadsheet；选错类型由解析层报错。
/// asCopy: true 把文件复制到 App 临时目录，免 security scope 也能直接读。
private struct DocumentPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [
            .item,
            .data,
            .pdf,
            .spreadsheet,
            UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet", conformingTo: .data),
            UTType(importedAs: "com.microsoft.excel.xls", conformingTo: .data),
        ]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types,
                                                    asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController,
                                context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: DocumentPicker

        init(parent: DocumentPicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            if let url = urls.first {
                parent.onPick(url)
            } else {
                parent.onCancel()
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
