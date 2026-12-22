import SwiftUI
import Combine

// 模拟考试：设置（来源/题量/时长）→ 答题（倒计时/题卡/退出保留）→ 交卷成绩与逐题回顾，含考试历史。
// 数据语义与网页版一致：抽题优先未做、其次错题、再答对题；未答题交卷不进错题本；
// answers 以 ExamItem.key（"bankRawValue:index"）为键；时间均为毫秒时间戳。

private let examAccent = Theme.accent
private let examGreen = Theme.green
private let examRed = Theme.red

private func examClock(seconds: Int) -> String {
    let s = max(0, seconds)
    if s >= 3600 {
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
    return String(format: "%02d:%02d", s / 60, s % 60)
}

private let examDateFormatter: DateFormatter = {
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "zh_CN")
    fmt.dateFormat = "yyyy年M月d日 HH:mm"
    return fmt
}()

private func examDateText(ms: Double) -> String {
    guard ms > 0 else { return "—" }
    return examDateFormatter.string(from: Date(timeIntervalSince1970: ms / 1000))
}

private func examSourceLabel(_ source: String) -> String {
    switch source {
    case "high": return "高级工题库"
    case "moni": return "摸底试卷"
    case "mix": return "混合"
    case "mid": return "中级工题库"
    default: return BankID(rawValue: source).name
    }
}

private func examSourceBanks(_ source: String) -> [BankID] {
    switch source {
    case "high": return [.high]
    case "moni": return [.moni]
    case "mix": return BankStore.allBankIDs
    case "mid": return [.mid]
    default: return [BankID(rawValue: source)]
    }
}

private func examSourceKey(for bank: BankID) -> String {
    switch bank {
    case .mid: return "mid"
    case .high: return "high"
    case .moni: return "moni"
    default: return bank.rawValue
    }
}

private func examTypeKey(_ type: QuestionType) -> String {
    switch type {
    case .single: return "single"
    case .multi: return "multi"
    case .judge: return "judge"
    }
}

private func examPickText(_ q: Question, _ picks: [String]) -> String {
    guard let first = picks.first else { return "未答" }
    if q.type == .judge { return first == "true" ? "正确" : "错误" }
    return picks.joined(separator: "、")
}

private func examAnswerText(_ q: Question) -> String {
    examPickText(q, q.answer)
}

/// 选项行（答题/回顾共用）。state: normal 未选、selected 已选、correct 正确答案、wrongPicked 错选。
private enum ExamOptionState: Equatable {
    case normal, selected, correct, wrongPicked
}

private struct ExamOptionRow: View {
    let label: String
    let text: String
    let state: ExamOptionState
    /// 回顾列表行数多：用纯色底替代玻璃特效，避免逐行 backdrop 渲染卡顿。
    var lightweight: Bool = false

    private var borderColor: Color {
        switch state {
        case .normal: return Color.primary.opacity(0.12)
        case .selected: return examAccent
        case .correct: return examGreen
        case .wrongPicked: return examRed
        }
    }

    private var background: Color {
        switch state {
        case .normal: return Color.primary.opacity(0.03)
        case .selected: return examAccent.opacity(0.12)
        case .correct: return examGreen.opacity(0.14)
        case .wrongPicked: return examRed.opacity(0.12)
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
                    .foregroundStyle(state == .correct ? examGreen : examAccent)
            case .wrongPicked:
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(examRed)
            case .normal:
                EmptyView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .modifier(ExamOptionSurface(lightweight: lightweight, tint: state == .normal ? nil : borderColor.opacity(0.35), fill: background))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: state == .normal ? 1 : 1.5))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

private struct ExamOptionSurface: ViewModifier {
    let lightweight: Bool
    let tint: Color?
    let fill: Color

    func body(content: Content) -> some View {
        if lightweight {
            content.background(RoundedRectangle(cornerRadius: 14).fill(fill))
        } else {
            content.glassInteractive(cornerRadius: 14, tint: tint)
        }
    }
}

/// 成绩摘要（交卷结果页与历史详情共用）。
private struct ExamScoreSummary: View {
    let entry: HistoryEntry

    private var percent: Int {
        entry.total > 0 ? Int((Double(entry.right) / Double(entry.total) * 100).rounded()) : 0
    }

    var body: some View {
        VStack(spacing: 10) {
            Text("得分")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(entry.right)")
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                Text("/\(entry.total)")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            Text("\(percent)%")
                .font(.title3.weight(.bold))
                .foregroundStyle(examAccent)
            Text("用时 \(examClock(seconds: entry.seconds))" + (entry.duration > 0 ? " · 限时 \(entry.duration) 分钟" : " · 不限时"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if entry.auto {
                Text("时间到，已自动交卷")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(examRed)
            }

            Divider().padding(.vertical, 4)

            ForEach([("single", "单选"), ("multi", "多选"), ("judge", "判断")], id: \.0) { row in
                if let stat = entry.byType[row.0] {
                    HStack {
                        Text(row.1).foregroundStyle(.secondary)
                        Spacer()
                        Text("答对 \(stat.right) / \(stat.total)")
                            .fontWeight(.semibold)
                        Text("错 \(stat.total - stat.right)")
                            .foregroundStyle(stat.total > stat.right ? examRed : .secondary)
                    }
                    .font(.subheadline)
                }
            }

            Divider().padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 4) {
                Text("题库来源")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if entry.source == "mix" {
                    Text("中级工 \(entry.midCount) 题 · 高级工 \(entry.highCount) 题 · 摸底试卷 \(entry.moniCount) 题")
                        .font(.subheadline)
                } else {
                    Text("\(examSourceLabel(entry.source)) · 共 \(entry.total) 题")
                        .font(.subheadline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

/// 逐题回顾预计算行：题目查找、判对错、选项状态、文案都在打开时算一次存好，
/// body 不再逐行查题库/判题；Equatable 让滚动时未变化卡片不重渲染。
private struct ExamReviewOption: Equatable, Identifiable {
    let id: Int
    let label: String
    let text: String
    let state: ExamOptionState
}

private struct ExamReviewRow: Equatable, Identifiable {
    let position: Int
    let typeLabel: String
    let bankShortName: String?
    let originalIndex: Int
    let stem: String
    let isJudge: Bool
    let options: [ExamReviewOption]
    let picksText: String
    let answerText: String
    let isRight: Bool
    let isUnanswered: Bool
    let explanation: String

    var id: Int { position }
}

/// 逐题回顾卡片：题干、选项标绿正确答案/红✕错选、解析。
/// 行数多，整卡纯色底（去玻璃特效/阴影），与题卡格子轻量化同思路。
private struct ExamReviewCard: View, Equatable {
    let row: ExamReviewRow

    static func == (lhs: ExamReviewCard, rhs: ExamReviewCard) -> Bool {
        lhs.row == rhs.row
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("第 \(row.position) 题")
                    .font(.subheadline.weight(.bold))
                Text(row.typeLabel)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(examAccent.opacity(0.12)))
                    .foregroundStyle(examAccent)
                if let bankShortName = row.bankShortName {
                    Text(bankShortName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("原题号 \(row.originalIndex + 1)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(row.isUnanswered ? "未答" : (row.isRight ? "答对" : "答错"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(row.isUnanswered ? Color.secondary : (row.isRight ? examGreen : examRed))
            }

            Text(row.stem)
                .font(.body)

            if row.isJudge {
                HStack(spacing: 10) {
                    ForEach(row.options) { option in
                        ExamOptionRow(label: option.label, text: option.text, state: option.state, lightweight: true)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(row.options) { option in
                        ExamOptionRow(label: option.label, text: option.text, state: option.state, lightweight: true)
                    }
                }
            }

            HStack(spacing: 16) {
                Text("你的选择：\(row.picksText)")
                    .foregroundStyle(row.isRight ? examGreen : examRed)
                Text("正确答案：\(row.answerText)")
                    .foregroundStyle(examGreen)
            }
            .font(.subheadline.weight(.semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("解析")
                    .font(.subheadline.weight(.bold))
                Text(row.explanation.isEmpty ? "暂无解析" : row.explanation)
                    .font(.subheadline)
                    .foregroundStyle(row.explanation.isEmpty ? .secondary : .primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(Theme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.primary.opacity(0.08)))
    }
}

private func examLetter(_ offset: Int) -> String {
    let letters = Array("ABCDEFGHIJKLMNOP")
    return offset < letters.count ? String(letters[offset]) : "\(offset + 1)"
}

/// 逐题回顾滚动页（成绩页与历史详情共用），可只看错题。
/// 关键：回顾卡片必须是 LazyVStack 的直接子视图才真懒加载——旧版把全部卡片
/// 包在普通 VStack 里嵌进 LazyVStack，点开瞬间全量构建（每卡多层玻璃），故卡顿。
/// 这里把页头（成绩摘要等）作为 header 传入，同一条 LazyVStack 内直接 ForEach 卡片。
private struct ExamReviewScrollView<Header: View>: View {
    let entry: HistoryEntry
    @ViewBuilder let header: () -> Header

    @State private var wrongOnly = false
    @State private var allRows: [ExamReviewRow] = []
    @State private var wrongRows: [ExamReviewRow] = []
    @State private var loaded = false

    private var visible: [ExamReviewRow] { wrongOnly ? wrongRows : allRows }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                header()

                HStack {
                    Text("逐题回顾")
                        .font(.headline)
                    Spacer()
                    Picker("回顾范围", selection: $wrongOnly) {
                        Text("全部").tag(false)
                        Text("只看错题").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }

                if !loaded {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else if visible.isEmpty {
                    Text(wrongOnly ? "全部答对，没有错题" : "没有可回顾的题目")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    ForEach(visible) { row in
                        ExamReviewCard(row: row)
                            .equatable()
                    }
                }
            }
            .padding(16)
        }
        .task {
            guard !loaded else { return }
            let made = Self.makeRows(entry: entry)
            allRows = made.all
            wrongRows = made.wrong
            loaded = true
        }
    }

    /// 打开时单遍预计算全部行与错题行，之后切换范围只是换数组引用。
    private static func makeRows(entry: HistoryEntry) -> (all: [ExamReviewRow], wrong: [ExamReviewRow]) {
        let mixed = Set(entry.items.map { $0.bank }).count > 1
        var all: [ExamReviewRow] = []
        all.reserveCapacity(entry.items.count)
        for (offset, item) in entry.items.enumerated() {
            guard let q = BankStore.question(bank: item.bank, index: item.index) else { continue }
            let picks = entry.answers[item.key] ?? []
            func state(forKey key: String) -> ExamOptionState {
                if q.answer.contains(key) { return .correct }
                if picks.contains(key) { return .wrongPicked }
                return .normal
            }
            let options: [ExamReviewOption]
            if q.type == .judge {
                options = [
                    ExamReviewOption(id: 0, label: "", text: "正确", state: state(forKey: "true")),
                    ExamReviewOption(id: 1, label: "", text: "错误", state: state(forKey: "false"))
                ]
            } else {
                options = q.options.enumerated().map { pair in
                    let key = examLetter(pair.offset)
                    return ExamReviewOption(id: pair.offset, label: key, text: pair.element, state: state(forKey: key))
                }
            }
            all.append(ExamReviewRow(
                position: offset + 1,
                typeLabel: q.type.label,
                bankShortName: mixed ? item.bank.shortName : nil,
                originalIndex: item.index,
                stem: q.stem,
                isJudge: q.type == .judge,
                options: options,
                picksText: examPickText(q, picks),
                answerText: examAnswerText(q),
                isRight: AppStore.isRight(q, picked: picks),
                isUnanswered: picks.isEmpty,
                explanation: q.explanation
            ))
        }
        return (all, all.filter { !$0.isRight })
    }
}

/// 考试历史列表（最近 50 场），点进详情回顾。
private struct ExamHistoryView: View {
    let entries: [HistoryEntry]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("还没有考试记录")
                            .font(.headline)
                        Text("考完一场并交卷，成绩和错题就会留在这里。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(Array(entries.prefix(50).enumerated()), id: \.offset) { pair in
                                NavigationLink {
                                    ExamHistoryDetailView(entry: pair.element)
                                } label: {
                                    historyRow(pair.element)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("考试历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        let percent = entry.total > 0 ? Int((Double(entry.right) / Double(entry.total) * 100).rounded()) : 0
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(examDateText(ms: entry.finishedAt))
                    .font(.subheadline.weight(.semibold))
                Text(examSourceLabel(entry.source) + " · 用时 " + examClock(seconds: entry.seconds)
                     + (entry.auto ? " · 自动交卷" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if entry.source == "mix" {
                    Text("中级工 \(entry.midCount) 题 / 高级工 \(entry.highCount) 题 / 摸底试卷 \(entry.moniCount) 题")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(entry.right)/\(entry.total)")
                    .font(.headline)
                Text("\(percent)%")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(examAccent)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

private struct ExamHistoryDetailView: View {
    let entry: HistoryEntry

    var body: some View {
        ExamReviewScrollView(entry: entry) {
            ExamScoreSummary(entry: entry)
        }
        .navigationTitle("考试详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ExamView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var fieldFocused: Bool

    private enum Phase { case setup, running, result }
    @State private var phase: Phase = .setup

    // 设置阶段输入（字符串便于自填数字，含清空重填）
    @State private var source: String = "mid"
    @State private var singleText: String = "0"
    @State private var multiText: String = "0"
    @State private var judgeText: String = "0"
    @State private var durationText: String = "30"
    @State private var limits: [String: Int] = [:]
    @State private var cfgLoaded = false

    @State private var resultEntry: HistoryEntry?
    @State private var showTicket = false
    @State private var showHistory = false
    @State private var showSubmitConfirm = false
    @State private var showOverwriteConfirm = false
    @State private var showQuitConfirm = false
    @State private var showDiscardConfirm = false
    @State private var now = Date()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            switch phase {
            case .setup: setupView
            case .running: runningView
            case .result: resultView
            }
        }
        .navigationTitle("模拟考试")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if phase == .setup {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showHistory = true
                    } label: {
                        Label("考试历史", systemImage: "clock.arrow.circlepath")
                    }
                }
            } else if phase == .running {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("退出") { showQuitConfirm = true }
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { fieldFocused = false }
            }
        }
        .onAppear {
            if !cfgLoaded {
                loadCfg()
                cfgLoaded = true
            }
            updateLimits()
        }
        .onReceive(timer) { tick in
            guard phase == .running else { return }
            now = tick
            checkDeadline()
        }
        .sheet(isPresented: $showHistory) {
            ExamHistoryView(entries: store.history)
        }
        .sheet(isPresented: $showTicket) {
            ticketView
        }
        .alert("交卷确认", isPresented: $showSubmitConfirm) {
            Button("取消", role: .cancel) {}
            Button("确定交卷") { submit(auto: false) }
        } message: {
            Text("还有 \(unansweredCount) 题未答，确定交卷？未答题按答错计。")
        }
        .alert("开始新考试", isPresented: $showOverwriteConfirm) {
            Button("取消", role: .cancel) {}
            Button("放弃旧进度并开始", role: .destructive) { startExam() }
        } message: {
            Text("有一场未完成的考试，开始新考试会放弃它的进度。")
        }
        .alert("退出考试", isPresented: $showQuitConfirm) {
            Button("继续答题", role: .cancel) {}
            Button("退出") { quitExam() }
        } message: {
            Text("进度已保留，回来可以接着考。")
        }
        .alert("放弃未完成考试", isPresented: $showDiscardConfirm) {
            Button("取消", role: .cancel) {}
            Button("放弃", role: .destructive) { store.clearExam() }
        } message: {
            Text("放弃后这场考试的作答记录会被清除。")
        }
    }

    // MARK: - 设置阶段

    private func loadCfg() {
        let cfg = store.examCfg
        source = (["mid", "high", "moni", "mix"].contains(cfg.source) || cfg.source.hasPrefix("imp-")) ? cfg.source : "mid"
        singleText = "\(max(0, cfg.single))"
        multiText = "\(max(0, cfg.multi))"
        judgeText = "\(max(0, cfg.judge))"
        durationText = "\(min(600, max(0, cfg.duration)))"
    }

    private func updateLimits() {
        var result: [String: Int] = ["single": 0, "multi": 0, "judge": 0]
        for bank in examSourceBanks(source) {
            for q in BankStore.bank(bank).questions {
                result[examTypeKey(q.type), default: 0] += 1
            }
        }
        limits = result
    }

    private func parsed(_ text: String) -> Int {
        Int(text.trimmingCharacters(in: .whitespaces)) ?? 0
    }

    private var wantedSingle: Int { min(max(0, parsed(singleText)), limits["single"] ?? 0) }
    private var wantedMulti: Int { min(max(0, parsed(multiText)), limits["multi"] ?? 0) }
    private var wantedJudge: Int { min(max(0, parsed(judgeText)), limits["judge"] ?? 0) }
    private var wantedDuration: Int { min(600, max(0, parsed(durationText))) }
    private var wantedTotal: Int { wantedSingle + wantedMulti + wantedJudge }
    private var overLimit: Bool {
        parsed(singleText) > (limits["single"] ?? 0)
            || parsed(multiText) > (limits["multi"] ?? 0)
            || parsed(judgeText) > (limits["judge"] ?? 0)
            || parsed(durationText) > 600
    }

    private var setupView: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let exam = store.exam, !exam.items.isEmpty {
                    continueCard(exam)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("题库来源")
                        .font(.headline)
                    let sourceOptions: [(String, String)] = [("mid", "中级工"), ("high", "高级工"), ("moni", "摸底试卷")]
                        + store.importedBanks.map { ($0.id, $0.name) }
                        + [("mix", "混合")]
                    ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sourceOptions, id: \.0) { option in
                            Button {
                                source = option.0
                                updateLimits()
                            } label: {
                                Text(option.1)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .foregroundStyle(source == option.0 ? Theme.accentText : Color.primary)
                            }
                            .buttonStyle(.glass)
                            .tint(source == option.0 ? examAccent : nil)
                        }
                    }
                    }

                    countRow(title: "单选", limit: limits["single"] ?? 0, text: $singleText)
                    countRow(title: "多选", limit: limits["multi"] ?? 0, text: $multiText)
                    countRow(title: "判断", limit: limits["judge"] ?? 0, text: $judgeText)
                    countRow(title: "考试时长", subtitle: "分钟，0 表示不限时", limit: nil, text: $durationText)

                    if overLimit {
                        Text("填写数量超过上限，已按上限计算。")
                            .font(.caption)
                            .foregroundStyle(examRed)
                    }

                    Text("共 \(wantedTotal) 题")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .center)

                    Text("优先抽没做过的题，不够时先补做错的、再补做对的；同一场不重复，按单选 → 多选 → 判断排列。"
                         + (source == "mix" ? "混合来源时，作答会分别记回各自的题库。" : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        fieldFocused = false
                        if store.exam != nil {
                            showOverwriteConfirm = true
                        } else {
                            startExam()
                        }
                    } label: {
                        Text("开始考试")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(examAccent)
                    .disabled(wantedTotal == 0)

                    if wantedTotal == 0 {
                        Text("请先设置各题型的题目数量")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .padding(16)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))

                Button {
                    showHistory = true
                } label: {
                    HStack {
                        Image(systemName: "clock.arrow.circlepath")
                        Text("考试历史")
                            .fontWeight(.semibold)
                        Spacer()
                        Text(store.history.isEmpty ? "暂无记录" : "最近 \(min(50, store.history.count)) 场")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .contentShape(RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.glass)
            }
            .padding(16)
        }
    }

    private func continueCard(_ exam: ExamState) -> some View {
        let answered = exam.items.filter { !(exam.answers[$0.key] ?? []).isEmpty }.count
        return VStack(alignment: .leading, spacing: 10) {
            Text("有一场未完成的考试")
                .font(.headline)
            Text("共 \(exam.items.count) 题，已答 \(answered) 题 · 开始于 \(examDateText(ms: exam.startedAt))"
                 + (exam.duration > 0 ? " · 限时 \(exam.duration) 分钟" : " · 不限时")
                 + (exam.deadline > 0 && exam.deadline <= Date().timeIntervalSince1970 * 1000
                    ? " · 已超时，继续将自动交卷" : ""))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    resumeExam()
                } label: {
                    Text("继续考试")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.glassProminent)
                .tint(examAccent)
                Button("放弃") { showDiscardConfirm = true }
                    .buttonStyle(.glass)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(examRed)
                    .padding(.horizontal, 8)
            }
        }
        .padding(16)
        .glassEffect(.regular.tint(examAccent.opacity(0.35)), in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(examAccent.opacity(0.3)))
    }

    private func countRow(title: String, subtitle: String? = nil, limit: Int?, text: Binding<String>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(subtitle ?? "题库共 \(limit ?? 0) 题")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                text.wrappedValue = "\(max(0, parsed(text.wrappedValue) - 1))"
            } label: {
                Image(systemName: "minus")
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.glass)
            TextField("0", text: text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.body.weight(.semibold))
                .frame(width: 64)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .rect(cornerRadius: 10))
                .focused($fieldFocused)
            Button {
                let cap = limit ?? 600
                text.wrappedValue = "\(min(cap, parsed(text.wrappedValue) + 1))"
            } label: {
                Image(systemName: "plus")
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.glass)
        }
    }

    // MARK: - 抽题与开始

    /// 某题在练习中的结果："right"/"wrong"/"skipped"，未做为 nil。
    /// 隔离对 progress 结构的假设：store.progress[bank]?.records[String(index)]?.result
    private func recordResult(bank: BankID, index: Int) -> String? {
        store.progress[bank]?.records[String(index)]?.result
    }

    private func drawItems() -> [ExamItem] {
        let banks = examSourceBanks(source)
        let wants: [(QuestionType, Int)] = [(.single, wantedSingle), (.multi, wantedMulti), (.judge, wantedJudge)]
        var items: [ExamItem] = []
        for (type, want) in wants where want > 0 {
            var fresh: [ExamItem] = []
            var wrongDone: [ExamItem] = []
            var rightDone: [ExamItem] = []
            for bank in banks {
                for q in BankStore.bank(bank).questions where q.type == type {
                    let item = ExamItem(bank: bank, index: q.index)
                    switch recordResult(bank: bank, index: q.index) {
                    case nil: fresh.append(item)
                    case "wrong": wrongDone.append(item)
                    default: rightDone.append(item)
                    }
                }
            }
            var picked: [ExamItem] = []
            for pool in [fresh.shuffled(), wrongDone.shuffled(), rightDone.shuffled()] {
                for item in pool {
                    if picked.count >= want { break }
                    picked.append(item)
                }
                if picked.count >= want { break }
            }
            let bankOrder: [BankID: Int] = [.mid: 0, .high: 1, .moni: 2]
            picked.sort {
                (bankOrder[$0.bank] ?? 0, $0.index) < (bankOrder[$1.bank] ?? 0, $1.index)
            }
            items.append(contentsOf: picked)
        }
        return items
    }

    private func startExam() {
        let items = drawItems()
        guard !items.isEmpty else { return }
        // 回写钳制后的数量并保存配置
        singleText = "\(wantedSingle)"
        multiText = "\(wantedMulti)"
        judgeText = "\(wantedJudge)"
        durationText = "\(wantedDuration)"
        store.examCfg = ExamCfg(single: wantedSingle, multi: wantedMulti, judge: wantedJudge,
                                source: source, duration: wantedDuration)
        store.saveExamCfg()

        let startedAt = Date().timeIntervalSince1970 * 1000
        store.exam = ExamState(
            v: 2,
            startedAt: startedAt,
            duration: wantedDuration,
            deadline: wantedDuration > 0 ? startedAt + Double(wantedDuration) * 60_000 : 0,
            items: items,
            answers: [:],
            at: 0
        )
        store.saveExam()
        resultEntry = nil
        now = Date()
        phase = .running
    }

    private func resumeExam() {
        guard let exam = store.exam, !exam.items.isEmpty else { return }
        now = Date()
        phase = .running
        checkDeadline()
    }

    private func quitExam() {
        store.saveExam()
        phase = .setup
        dismiss()
    }

    // MARK: - 答题阶段

    private var unansweredCount: Int {
        guard let exam = store.exam else { return 0 }
        return exam.items.filter { (exam.answers[$0.key] ?? []).isEmpty }.count
    }

    private func checkDeadline() {
        guard phase == .running, let exam = store.exam,
              exam.duration > 0, exam.deadline > 0 else { return }
        if Date().timeIntervalSince1970 * 1000 >= exam.deadline {
            submit(auto: true)
        }
    }

    @ViewBuilder
    private var runningView: some View {
        if let exam = store.exam, !exam.items.isEmpty {
            let at = min(max(0, exam.at), exam.items.count - 1)
            let item = exam.items[at]
            let answered = exam.items.count - unansweredCount
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("第 \(at + 1) / \(exam.items.count) 题")
                            .font(.headline)
                        Spacer()
                        Text("已答 \(answered)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(answered), total: Double(exam.items.count))
                        .tint(examAccent)
                    timerBar(exam)

                    if let q = BankStore.question(bank: item.bank, index: item.index) {
                        questionCard(exam: exam, item: item, question: q)
                    } else {
                        Text("题目加载失败")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    }
                }
                .padding(16)
            }
            .safeAreaInset(edge: .bottom) {
                bottomBar(exam: exam, at: at)
            }
        } else {
            VStack(spacing: 12) {
                Text("没有正在进行的考试")
                    .foregroundStyle(.secondary)
                Button("返回设置") { phase = .setup }
                    .buttonStyle(.glass)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func timerBar(_ exam: ExamState) -> some View {
        if exam.duration > 0, exam.deadline > 0 {
            let remainMs = max(0, exam.deadline - now.timeIntervalSince1970 * 1000)
            let remainSec = Int((remainMs / 1000).rounded(.up))
            let totalMs = max(1, Double(exam.duration) * 60_000)
            let fraction = min(1, max(0, remainMs / totalMs))
            let color: Color = remainSec < 60 ? examRed : (remainSec <= 300 ? .orange : examAccent)
            VStack(spacing: 6) {
                HStack {
                    Text("考试倒计时")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("剩余 \(examClock(seconds: remainSec))")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(color)
                }
                ProgressView(value: fraction)
                    .tint(color)
            }
            .padding(12)
            .glassEffect(.regular.tint(color.opacity(0.30)), in: .rect(cornerRadius: 14))
        } else {
            let usedSec = max(0, Int(now.timeIntervalSince1970 - exam.startedAt / 1000))
            HStack {
                Text("不限时")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("已用 \(examClock(seconds: usedSec))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func questionCard(exam: ExamState, item: ExamItem, question q: Question) -> some View {
        let picks = exam.answers[item.key] ?? []
        let mixed = Set(exam.items.map { $0.bank }).count > 1
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(q.type.label)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(examAccent.opacity(0.12)))
                    .foregroundStyle(examAccent)
                if mixed {
                    Text(item.bank.shortName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if q.type == .multi {
                    Text("可多选")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(picks.isEmpty ? "未答" : "已选 \(examPickText(q, picks))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(picks.isEmpty ? Color.secondary : examAccent)
            }

            Text(q.stem)
                .font(.body)

            if q.type == .judge {
                HStack(spacing: 10) {
                    ForEach([("true", "正确"), ("false", "错误")], id: \.0) { option in
                        Button {
                            choose(key: option.0, question: q)
                        } label: {
                            ExamOptionRow(label: "", text: option.1,
                                          state: picks.contains(option.0) ? .selected : .normal)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(q.options.enumerated()), id: \.offset) { pair in
                        let key = examLetter(pair.offset)
                        Button {
                            choose(key: key, question: q)
                        } label: {
                            ExamOptionRow(label: key, text: pair.element,
                                          state: picks.contains(key) ? .selected : .normal)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.primary.opacity(0.08)))
    }

    private func bottomBar(exam: ExamState, at: Int) -> some View {
        GlassEffectContainer(spacing: 8) {
        HStack(spacing: 8) {
            Button("上一题") { go(to: at - 1) }
                .buttonStyle(.glass)
                .disabled(at == 0)
            Button("题卡") { showTicket = true }
                .buttonStyle(.glass)
            Button("下一题") { go(to: at + 1) }
                .buttonStyle(.glass)
                .disabled(at >= exam.items.count - 1)
            Spacer()
            Button {
                if unansweredCount > 0 {
                    showSubmitConfirm = true
                } else {
                    submit(auto: false)
                }
            } label: {
                Text("交卷")
                    .fontWeight(.bold)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.glassProminent)
            .tint(examAccent)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        }
    }

    private func choose(key: String, question q: Question) {
        guard var exam = store.exam, exam.items.indices.contains(exam.at) else { return }
        let itemKey = exam.items[exam.at].key
        if q.type == .multi {
            var current = exam.answers[itemKey] ?? []
            if let idx = current.firstIndex(of: key) {
                current.remove(at: idx)
            } else {
                current.append(key)
                current.sort()
            }
            exam.answers[itemKey] = current
        } else {
            exam.answers[itemKey] = [key]
        }
        store.exam = exam
        store.saveExam()
    }

    private func go(to index: Int) {
        guard var exam = store.exam, !exam.items.isEmpty else { return }
        exam.at = min(max(0, index), exam.items.count - 1)
        store.exam = exam
        store.saveExam()
    }

    // MARK: - 题卡

    @ViewBuilder
    private var ticketView: some View {
        NavigationStack {
            Group {
                if let exam = store.exam {
                    let answered = exam.items.count - unansweredCount
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("已答 \(answered) / \(exam.items.count) 题")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 10)], spacing: 10) {
                                ForEach(Array(exam.items.enumerated()), id: \.offset) { pair in
                                    let done = !(exam.answers[pair.element.key] ?? []).isEmpty
                                    let isCurrent = pair.offset == exam.at
                                    Button {
                                        go(to: pair.offset)
                                        showTicket = false
                                    } label: {
                                        Text("\(pair.offset + 1)")
                                            .font(.body.weight(.semibold))
                                            .frame(width: 52, height: 52)
                                            .foregroundStyle(done ? Theme.accentText : Color.primary)
                                            .glassEffect(done ? .regular.tint(examAccent).interactive()
                                                              : .regular.interactive(), in: .circle)
                                            .overlay(Circle().stroke(isCurrent ? examAccent : Color.clear, lineWidth: 2.5)
                                                .padding(-3))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            HStack(spacing: 16) {
                                Label("已答", systemImage: "circle.fill")
                                    .foregroundStyle(examAccent)
                                Label("未答", systemImage: "circle")
                                    .foregroundStyle(.secondary)
                            }
                            .font(.caption)
                        }
                        .padding(16)
                    }
                } else {
                    Text("没有正在进行的考试")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("题卡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showTicket = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - 交卷与成绩

    private func submit(auto: Bool) {
        guard phase == .running, let exam = store.exam, !exam.items.isEmpty else { return }

        var right = 0
        var byType: [String: TypeStat] = [:]
        for item in exam.items {
            guard let q = BankStore.question(bank: item.bank, index: item.index) else { continue }
            let picks = exam.answers[item.key] ?? []
            let key = examTypeKey(q.type)
            var stat = byType[key] ?? TypeStat(right: 0, total: 0)
            stat.total += 1
            if AppStore.isRight(q, picked: picks) {
                stat.right += 1
                right += 1
            } else if !picks.isEmpty {
                // 答错且有作答才进错题本（未答不记，与网页版一致）
                store.recordWrong(bank: item.bank, index: item.index, picked: picks, src: "exam")
            }
            byType[key] = stat
        }

        let banksUsed = Set(exam.items.map { $0.bank })
        let resultSource = banksUsed.count > 1 ? "mix" : examSourceKey(for: exam.items[0].bank)
        var seconds = max(0, Int(Date().timeIntervalSince1970 - exam.startedAt / 1000))
        if exam.duration > 0 {
            seconds = min(seconds, exam.duration * 60)
        }

        let entry = HistoryEntry(
            finishedAt: Date().timeIntervalSince1970 * 1000,
            source: resultSource,
            midCount: exam.items.filter { $0.bank == .mid }.count,
            highCount: exam.items.filter { $0.bank == .high }.count,
            moniCount: exam.items.filter { $0.bank == .moni }.count,
            items: exam.items,
            answers: exam.answers,
            right: right,
            total: exam.items.count,
            byType: byType,
            seconds: seconds,
            duration: exam.duration,
            auto: auto
        )
        store.appendHistory(entry)
        store.clearExam()
        resultEntry = entry
        phase = .result
    }

    @ViewBuilder
    private var resultView: some View {
        if let entry = resultEntry {
            ExamReviewScrollView(entry: entry) {
                ExamScoreSummary(entry: entry)

                HStack(spacing: 10) {
                    Button {
                        phase = .setup
                        updateLimits()
                    } label: {
                        Text("再考一次")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.glass)
                    Button {
                        phase = .setup
                        dismiss()
                    } label: {
                        Text("返回首页")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(examAccent)
                }
            }
        } else {
            VStack(spacing: 12) {
                Text("暂无成绩")
                    .foregroundStyle(.secondary)
                Button("返回设置") { phase = .setup }
                    .buttonStyle(.glass)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
