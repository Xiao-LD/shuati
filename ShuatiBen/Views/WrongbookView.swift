import SwiftUI

// 错题本：某题库错题列表（错次/来源/最近时间）→ 点进单题复习作答；
// 管理：导出 CSV（ShareLink 分享文件）、清空错题本。
// 复习作答只做自测，不改动错题本记录（答对不自动移除、答错不重复计次）。

private let wbAccent = Theme.accent
private let wbGreen = Theme.green
private let wbRed = Theme.red

private func wbDateText(ms: Double) -> String {
    guard ms > 0 else { return "—" }
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "zh_CN")
    fmt.dateFormat = "yyyy年M月d日 HH:mm"
    return fmt.string(from: Date(timeIntervalSince1970: ms / 1000))
}

private func wbLetter(_ offset: Int) -> String {
    let letters = Array("ABCDEFGHIJKLMNOP")
    return offset < letters.count ? String(letters[offset]) : "\(offset + 1)"
}

private func wbPickText(_ q: Question, _ picks: [String]) -> String {
    guard let first = picks.first else { return "未答" }
    if q.type == .judge { return first == "true" ? "正确" : "错误" }
    return picks.joined(separator: "、")
}

private struct WBEntry: Identifiable {
    let index: Int
    let item: WrongItem
    let question: Question
    var id: Int { index }
}

private enum WBOptionState {
    case normal, selected, correct, wrongPicked
}

private struct WBOptionRow: View {
    let label: String
    let text: String
    let state: WBOptionState

    private var borderColor: Color {
        switch state {
        case .normal: return Color.primary.opacity(0.12)
        case .selected: return wbAccent
        case .correct: return wbGreen
        case .wrongPicked: return wbRed
        }
    }

    private var background: Color {
        switch state {
        case .normal: return Color.primary.opacity(0.03)
        case .selected: return wbAccent.opacity(0.12)
        case .correct: return wbGreen.opacity(0.14)
        case .wrongPicked: return wbRed.opacity(0.12)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if !label.isEmpty {
                Text(label)
                    .font(.subheadline.weight(.bold))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(state == .normal ? Color.primary.opacity(0.08) : borderColor.opacity(0.2)))
            }
            Text(text)
                .font(.body)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch state {
            case .selected, .correct:
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(state == .correct ? wbGreen : wbAccent)
            case .wrongPicked:
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(wbRed)
            case .normal:
                EmptyView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glassInteractive(cornerRadius: 14, tint: state == .normal ? nil : borderColor.opacity(0.35))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: state == .normal ? 1 : 1.5))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// 错题复习：单题作答，答后显示对错与解析，可上一题/下一题。
private struct WrongbookReviewView: View {
    let bank: BankID
    let entries: [WBEntry]
    @State private var position: Int
    @State private var picksByIndex: [Int: [String]] = [:]
    @State private var revealed: Set<Int> = []
    @Environment(\.dismiss) private var dismiss

    init(bank: BankID, entries: [WBEntry], startAt: Int) {
        self.bank = bank
        self.entries = entries
        _position = State(initialValue: min(max(0, startAt), max(0, entries.count - 1)))
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    Text("没有可复习的错题")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    reviewBody(entries[position])
                }
            }
            .navigationTitle(entries.isEmpty ? "错题复习" : "错题复习 \(position + 1)/\(entries.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .buttonStyle(.glass)
                }
            }
        }
    }

    private func reviewBody(_ entry: WBEntry) -> some View {
        let q = entry.question
        let picks = picksByIndex[entry.index] ?? []
        let isRevealed = revealed.contains(entry.index)
        let isRight = AppStore.isRight(q, picked: picks)

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("第 \(entry.index + 1) 题")
                        .font(.subheadline.weight(.bold))
                    Text(q.type.label)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(wbAccent.opacity(0.12)))
                        .foregroundStyle(wbAccent)
                    Text("已错 \(entry.item.count) 次")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if isRevealed {
                        Text(isRight ? "答对了" : "答错了")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(isRight ? wbGreen : wbRed)
                    }
                }

                Text(q.stem)
                    .font(.body)

                if q.type == .judge {
                    HStack(spacing: 10) {
                        ForEach([("true", "正确"), ("false", "错误")], id: \.0) { option in
                            Button {
                                choose(key: option.0, entry: entry)
                            } label: {
                                WBOptionRow(label: "", text: option.1,
                                            state: optionState(key: option.0, entry: entry, picks: picks, revealed: isRevealed))
                            }
                            .buttonStyle(.plain)
                            .disabled(isRevealed)
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        ForEach(Array(q.options.enumerated()), id: \.offset) { pair in
                            let key = wbLetter(pair.offset)
                            Button {
                                choose(key: key, entry: entry)
                            } label: {
                                WBOptionRow(label: key, text: pair.element,
                                            state: optionState(key: key, entry: entry, picks: picks, revealed: isRevealed))
                            }
                            .buttonStyle(.plain)
                            .disabled(isRevealed)
                        }
                    }
                }

                if q.type == .multi && !isRevealed {
                    Button {
                        revealed.insert(entry.index)
                    } label: {
                        Text(picks.isEmpty ? "先选择选项" : "确认答案（\(picks.joined(separator: "、"))）")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(wbAccent)
                    .disabled(picks.isEmpty)
                }

                if isRevealed {
                    HStack(spacing: 16) {
                        Text("你的选择：\(wbPickText(q, picks))")
                            .foregroundStyle(isRight ? wbGreen : wbRed)
                        Text("正确答案：\(wbPickText(q, q.answer))")
                            .foregroundStyle(wbGreen)
                    }
                    .font(.subheadline.weight(.semibold))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("解析")
                            .font(.subheadline.weight(.bold))
                        Text(q.explanation.isEmpty ? "暂无解析" : q.explanation)
                            .font(.subheadline)
                            .foregroundStyle(q.explanation.isEmpty ? .secondary : .primary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 12))

                    Button("重做本题") {
                        picksByIndex[entry.index] = []
                        revealed.remove(entry.index)
                    }
                    .buttonStyle(.glass)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(wbAccent)
                }
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) {
            GlassEffectContainer(spacing: 12) {
            HStack {
                Button("上一题") { position = max(0, position - 1) }
                    .buttonStyle(.glass)
                    .disabled(position == 0)
                Spacer()
                Text("\(position + 1) / \(entries.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("下一题") { position = min(entries.count - 1, position + 1) }
                    .buttonStyle(.glass)
                    .disabled(position >= entries.count - 1)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            }
        }
    }

    private func optionState(key: String, entry: WBEntry, picks: [String], revealed isRevealed: Bool) -> WBOptionState {
        if isRevealed {
            if entry.question.answer.contains(key) { return .correct }
            if picks.contains(key) { return .wrongPicked }
            return .normal
        }
        return picks.contains(key) ? .selected : .normal
    }

    private func choose(key: String, entry: WBEntry) {
        guard !revealed.contains(entry.index) else { return }
        if entry.question.type == .multi {
            var current = picksByIndex[entry.index] ?? []
            if let idx = current.firstIndex(of: key) {
                current.remove(at: idx)
            } else {
                current.append(key)
                current.sort()
            }
            picksByIndex[entry.index] = current
        } else {
            picksByIndex[entry.index] = [key]
            revealed.insert(entry.index)
        }
    }
}

struct WrongbookView: View {
    let bank: BankID
    @EnvironmentObject private var store: AppStore

    @State private var showClearConfirm = false
    @State private var reviewStart: Int?
    @State private var csvURL: URL?

    init(bank: BankID) {
        self.bank = bank
    }

    /// 隔离对 wrongbooks 结构的假设：store.wrongbooks[bank]?.items，键为 String(题号下标)。
    private var entries: [WBEntry] {
        let items = store.wrongbooks[bank]?.items ?? [:]
        return items.compactMap { pair in
            guard let index = Int(pair.key),
                  let q = BankStore.question(bank: bank, index: index) else { return nil }
            return WBEntry(index: index, item: pair.value, question: q)
        }
        .sorted {
            if $0.item.at != $1.item.at { return $0.item.at > $1.item.at }
            return $0.index < $1.index
        }
    }

    /// 错题集合变化指纹，用于重新生成 CSV 文件。
    private var entriesSignature: Int {
        entries.reduce(entries.count) { $0 &+ $1.index &* 31 &+ $1.item.count &+ Int($1.item.at / 1000) }
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                emptyView
            } else {
                listView
            }
        }
        .navigationTitle("错题本 · \(bank.shortName)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refreshCSV() }
        .onChange(of: entriesSignature) { _, _ in refreshCSV() }
        .alert("清空错题本", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                store.clearWrongbook(bank: bank)
                csvURL = nil
            }
        } message: {
            Text("确定清空\(bank.name)的错题本吗？此操作不可恢复。")
        }
        .sheet(isPresented: Binding(
            get: { reviewStart != nil },
            set: { if !$0 { reviewStart = nil } }
        )) {
            WrongbookReviewView(bank: bank, entries: entries, startAt: reviewStart ?? 0)
        }
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 44))
                .foregroundStyle(wbGreen)
            Text("还没有错题，继续保持")
                .font(.headline)
            Text("\(bank.name)练习或考试中答错的题会自动收进这里。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var listView: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                HStack {
                    Text("共 \(entries.count) 题")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let csvURL {
                        ShareLink(item: csvURL) {
                            Label("导出 CSV", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.glass)
                    }
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("清空", systemImage: "trash")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.glass)
                }
                .padding(.bottom, 2)

                ForEach(Array(entries.enumerated()), id: \.element.id) { pair in
                    Button {
                        reviewStart = pair.offset
                    } label: {
                        row(pair.element)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }

    private func row(_ entry: WBEntry) -> some View {
        let q = entry.question
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("第 \(entry.index + 1) 题")
                    .font(.subheadline.weight(.bold))
                Text(q.type.label)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(wbAccent.opacity(0.12)))
                    .foregroundStyle(wbAccent)
                Text(entry.item.src == "exam" ? "考试" : "练习")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill((entry.item.src == "exam" ? wbRed : wbGreen).opacity(0.12)))
                    .foregroundStyle(entry.item.src == "exam" ? wbRed : wbGreen)
                Spacer()
                Text("错 \(entry.item.count) 次")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(wbRed)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            Text(q.stem)
                .font(.body)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                Text("我的错选：\(wbPickText(q, entry.item.picked))")
                    .foregroundStyle(wbRed)
                Text("正确答案：\(wbPickText(q, q.answer))")
                    .foregroundStyle(wbGreen)
                Spacer()
                Text(wbDateText(ms: entry.item.at))
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .padding(14)
        .glassInteractive(cornerRadius: 16)
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - CSV 导出

    private func refreshCSV() {
        let current = entries
        guard !current.isEmpty else {
            csvURL = nil
            return
        }
        var lines: [String] = ["题号,题型,题干,正确答案,我的答案,错次,来源"]
        for entry in current {
            let q = entry.question
            let cells = [
                "\(entry.index + 1)",
                q.type.label,
                q.stem,
                wbPickText(q, q.answer),
                wbPickText(q, entry.item.picked),
                "\(entry.item.count)",
                entry.item.src == "exam" ? "考试" : "练习",
            ]
            lines.append(cells.map(csvEscape).joined(separator: ","))
        }
        // BOM 保证 Excel 打开中文不乱码
        let csv = "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmm"
        let name = "\(bank.shortName)-错题本-\(fmt.string(from: Date())).csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            csvURL = url
        } catch {
            csvURL = nil
        }
    }

    private func csvEscape(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }
}
