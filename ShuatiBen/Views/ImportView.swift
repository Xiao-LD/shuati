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

    private var clean: [ImportedQuestion] { questions.filter { $0.issue == nil } }
    private var issues: [ImportedQuestion] { questions.filter { $0.issue != nil } }
    private var finalQuestions: [ImportedQuestion] {
        questions.filter { $0.issue == nil || keepIssues.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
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
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("解析结果")
                    .font(.headline)
                Text("共 \(questions.count) 题：单选 \(count(.single)) · 多选 \(count(.multi)) · 判断 \(count(.judge))；干净 \(clean.count) 题，有问题 \(issues.count) 题。")
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
                TextField("题库名称", text: $bankName)
                    .textFieldStyle(.roundedBorder)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()

            if !issues.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("有问题的题（默认丢弃，勾选保留）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Theme.orange)
                    ForEach(issues) { q in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                if keepIssues.contains(q.id) { keepIssues.remove(q.id) }
                                else { keepIssues.insert(q.id) }
                            } label: {
                                Image(systemName: keepIssues.contains(q.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(keepIssues.contains(q.id) ? Theme.accent : Theme.textSecondary)
                            }
                            .buttonStyle(.glass)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(q.stem).font(.subheadline).lineLimit(2)
                                Text(q.issue ?? "")
                                    .font(.caption)
                                    .foregroundColor(Theme.orange)
                            }
                            Spacer()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
            }

            Button {
                confirmImport()
            } label: {
                Text("导入 \(finalQuestions.count) 题")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .disabled(finalQuestions.isEmpty)
        }
    }

    private func count(_ type: QuestionType) -> Int {
        questions.filter { $0.type == type }.count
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
            keepIssues = []
            bankName = url.deletingPathExtension().lastPathComponent
            DispatchQueue.global(qos: .userInitiated).async {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let parsed = try BankImporter.parse(url: url)
                    DispatchQueue.main.async {
                        questions = parsed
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
            keepIssues = []
        } else {
            errorText = "保存题库失败，请重试。"
        }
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
