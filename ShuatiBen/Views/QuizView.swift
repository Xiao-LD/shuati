import SwiftUI
import UIKit

struct QuizView: View {
    let bank: BankID
    let startIndex: Int?

    init(bank: BankID, startIndex: Int? = nil) {
        self.bank = bank
        self.startIndex = startIndex
    }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var picks: [String] = []
    @State private var optionOrder: [Int] = []
    @State private var showTicket: Bool = false
    @State private var pendingMode: QuizMode?
    @State private var autoWork: DispatchWorkItem?
    @State private var didJumpToStart: Bool = false
    /// 切题方向：1 下一题（左滑入），-1 上一题（右滑入）。
    @State private var slideDirection: Int = 1

    // MARK: - 当前状态

    private var progress: Progress { store.progress[bank] ?? Progress() }
    private var list: [Int] { progress.list }
    private var at: Int { max(0, min(progress.at, max(0, list.count - 1))) }
    private var currentIndex: Int? { list.isEmpty ? nil : list[at] }
    private var question: Question? {
        guard let index = currentIndex else { return nil }
        return BankStore.question(bank: bank, index: index)
    }
    private var record: AnswerRecord? {
        guard let index = currentIndex else { return nil }
        return progress.records[String(index)]
    }
    private var answered: Bool {
        guard let record = record else { return false }
        return record.result == "right" || record.result == "wrong"
    }
    private var recite: Bool { store.settings.recite }
    /// 已答题以记录里的选择为准，未答以当前点选为准。
    private var effectivePicks: [String] {
        answered ? (record?.picked ?? []) : picks
    }
    private var isSaved: Bool {
        guard let index = currentIndex else { return false }
        return progress.saved.contains(index)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                controlPanel
                if let question = question {
                    questionCard(question)
                        .id(question.index)
                        .transition(.asymmetric(
                            insertion: .move(edge: slideDirection >= 0 ? .trailing : .leading)
                                .combined(with: .opacity),
                            removal: .move(edge: slideDirection >= 0 ? .leading : .trailing)
                                .combined(with: .opacity)))
                } else {
                    emptyCard
                        .transition(.opacity)
                }
            }
            .padding(16)
        }
        .background(Theme.ambientBackground)
        .navigationTitle(bank.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Label("返回", systemImage: "chevron.left")
                }
                .fixedSize()
                .accessibilityLabel("返回")
            }
        }
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .simultaneousGesture(swipeGesture)
        .background(InteractivePopDisabler())
        .sheet(isPresented: $showTicket) {
            ticketSheet
        }
        .confirmationDialog(
            pendingMode.map { "切换到「\($0.label)」" } ?? "",
            isPresented: Binding(
                get: { pendingMode != nil },
                set: { if !$0 { pendingMode = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("确定") {
                if let mode = pendingMode {
                    cancelAuto()
                    store.setMode(bank: bank, mode: mode, type: progress.type)
                    enterQuestion()
                }
                pendingMode = nil
            }
            Button("取消", role: .cancel) { pendingMode = nil }
        } message: {
            Text("切换后从第一题开始，已答记录保留。")
        }
        .onAppear {
            if let startIndex = startIndex, !didJumpToStart {
                didJumpToStart = true
                store.jump(bank: bank, toQuestion: startIndex)
            }
            enterQuestion()
        }
        .onDisappear { cancelAuto() }
        .onChange(of: currentIndex) { _, _ in enterQuestion() }
        .onChange(of: store.settings.shuffle) { _, _ in rebuildOptionOrder() }
        .onChange(of: store.settings.recite) { _, isRecite in
            if isRecite {
                cancelAuto()
                picks = []
            } else {
                picks = record?.picked ?? []
            }
        }
    }

    // MARK: - 控制面板（模式 / 题型 / 开关）

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(progress.mode.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Theme.textPrimary)
                if !store.settings.uiOpen {
                    ForEach(activeBadges, id: \.self) { badge in
                        Text(badge)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Theme.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Theme.accentSoft)
                            .cornerRadius(8)
                    }
                }
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) {
                        store.settings.uiOpen.toggle()
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(store.settings.uiOpen ? "收起" : "设置")
                            .font(.subheadline)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(store.settings.uiOpen ? 180 : 0))
                    }
                    .foregroundColor(Theme.accent)
                }
            }
            if store.settings.uiOpen {
                VStack(alignment: .leading, spacing: 10) {
                    modeChips
                    typeChips
                    Toggle("选项打乱", isOn: $store.settings.shuffle)
                    Toggle("答对自动下一题", isOn: $store.settings.autoNext)
                    Toggle("背题模式", isOn: $store.settings.recite)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .font(.subheadline)
        .tint(Theme.accent)
        .cardStyle()
        .animation(.spring(response: 0.38, dampingFraction: 0.85),
                   value: store.settings.uiOpen)
    }

    private var activeBadges: [String] {
        var badges: [String] = []
        if store.settings.shuffle { badges.append("乱序") }
        if store.settings.autoNext { badges.append("自动") }
        if store.settings.recite { badges.append("背题") }
        return badges
    }

    private var modeChips: some View {
        HStack(spacing: 8) {
            ForEach([QuizMode.order, .random, .wrong, .saved], id: \.self) { mode in
                let selected = progress.mode == mode
                let count = mode == .wrong ? progress.wrong.count
                    : mode == .saved ? progress.saved.count : 0
                Button {
                    if mode != progress.mode { pendingMode = mode }
                } label: {
                    Text(count > 0 ? "\(mode.label) \(count)" : mode.label)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundColor(selected ? Theme.accentText : Theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                }
                .buttonStyle(.glass)
                .tint(selected ? Theme.accent : nil)
            }
        }
    }

    private var typeChips: some View {
        let questions = BankStore.bank(bank).questions
        let options: [(key: String, label: String, count: Int)] = [
            ("all", "全部", questions.count),
            ("single", "单选", questions.filter { $0.type == .single }.count),
            ("multi", "多选", questions.filter { $0.type == .multi }.count),
            ("judge", "判断", questions.filter { $0.type == .judge }.count)
        ]
        return HStack(spacing: 8) {
            ForEach(options, id: \.key) { option in
                let selected = progress.type == option.key
                Button {
                    guard option.key != progress.type, option.count > 0 else { return }
                    cancelAuto()
                    store.setMode(bank: bank, mode: progress.mode, type: option.key)
                    enterQuestion()
                } label: {
                    Text("\(option.label) \(option.count)")
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundColor(selected ? Theme.accentText
                                         : option.count == 0 ? Theme.textSecondary.opacity(0.5)
                                         : Theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                }
                .buttonStyle(.glass)
                .tint(selected ? Theme.accent : nil)
                .disabled(option.count == 0)
            }
        }
    }

    // MARK: - 题面

    private func questionCard(_ question: Question) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("第 \(at + 1)/共 \(list.count) 题 · 原题号 \(question.index + 1)")
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
                Text(question.type.label)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.accentSoft)
                    .cornerRadius(8)
                Spacer()
                statusBadge
            }

            Text(question.stem)
                .font(.system(size: 17))
                .foregroundColor(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if question.type == .judge {
                HStack(spacing: 12) {
                    judgeButton(question, key: "true", label: "正确")
                    judgeButton(question, key: "false", label: "错误")
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(displayOptions(question).enumerated()), id: \.offset) { position, item in
                        optionButton(question, position: position, originalIndex: item)
                    }
                }
            }

            if question.type == .multi && !answered && !recite {
                Button {
                    submit(picks)
                } label: {
                    Text(picks.isEmpty ? "选好后点确认" : "确认（已选 \(picks.count) 项）")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
                .disabled(picks.isEmpty)
            }

            if answered || recite {
                answerBox(question)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var statusBadge: some View {
        let (text, color): (String, Color) = {
            if recite { return ("背题", Theme.accent) }
            switch record?.result {
            case "right": return ("已答对", Theme.green)
            case "wrong": return ("已答错", Theme.red)
            case "skipped": return ("已跳过", Theme.orange)
            default: return ("未答", Theme.textSecondary)
            }
        }()
        return Text(text)
            .font(.caption.weight(.semibold))
            .foregroundColor(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12))
            .cornerRadius(8)
    }

    private enum OptionState { case normal, picked, right, wrong }

    private func optionState(_ question: Question, key: String) -> OptionState {
        let isAnswer = question.answer.contains(key)
        let isPicked = effectivePicks.contains(key)
        if recite { return isAnswer ? .right : .normal }
        if answered { return isAnswer ? .right : (isPicked ? .wrong : .normal) }
        return isPicked ? .picked : .normal
    }

    private func stateColors(_ state: OptionState) -> (bg: Color, border: Color, mark: String?) {
        switch state {
        case .normal:
            return (Theme.pageBackground, Theme.separator.opacity(0.6), nil)
        case .picked:
            return (Theme.accentSoft, Theme.accent, "checkmark")
        case .right:
            return (Theme.greenSoft, Theme.green, "checkmark")
        case .wrong:
            return (Theme.redSoft, Theme.red, "xmark")
        }
    }

    /// 显示顺序下的原始选项下标。打乱时字母按显示位置，判题按原始字母。
    private func displayOptions(_ question: Question) -> [Int] {
        if optionOrder.count == question.options.count {
            return optionOrder
        }
        return Array(0..<question.options.count)
    }

    private func optionButton(_ question: Question, position: Int, originalIndex: Int) -> some View {
        let key = Theme.letter(originalIndex)
        let state = optionState(question, key: key)
        let colors = stateColors(state)
        return Button {
            choose(key)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(Theme.letter(position))
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(state == .normal ? Theme.textSecondary : colors.border)
                    .frame(width: 26, height: 26)
                    .background(Theme.cardBackground)
                    .cornerRadius(13)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13)
                            .stroke(colors.border, lineWidth: 1)
                    )
                Text(question.options[originalIndex])
                    .font(.body)
                    .foregroundColor(Theme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let mark = colors.mark {
                    Image(systemName: mark)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(colors.border)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassInteractive(cornerRadius: 12,
                              tint: state == .normal ? nil : colors.border.opacity(0.35))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(colors.border, lineWidth: state == .normal ? 0.5 : 1.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(answered || recite)
    }

    private func judgeButton(_ question: Question, key: String, label: String) -> some View {
        let state = optionState(question, key: key)
        let colors = stateColors(state)
        return Button {
            choose(key)
        } label: {
            HStack(spacing: 6) {
                Text(label)
                    .font(.body.weight(.semibold))
                    .foregroundColor(Theme.textPrimary)
                if let mark = colors.mark {
                    Image(systemName: mark)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(colors.border)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .glassInteractive(cornerRadius: 12,
                              tint: state == .normal ? nil : colors.border.opacity(0.35))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(colors.border, lineWidth: state == .normal ? 0.5 : 1.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(answered || recite)
    }

    private func answerBox(_ question: Question) -> some View {
        let isRight = record?.result == "right"
        return VStack(alignment: .leading, spacing: 8) {
            if recite {
                Text("答案：\(displayText(question, keys: question.answer))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Theme.green)
            } else {
                Text(isRight ? "答对了" : "答错了")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(isRight ? Theme.green : Theme.red)
                Text("正确答案：\(displayText(question, keys: question.answer))")
                    .font(.subheadline)
                    .foregroundColor(Theme.textPrimary)
                if !isRight {
                    Text("你的答案：\(displayText(question, keys: effectivePicks))")
                        .font(.subheadline)
                        .foregroundColor(Theme.textPrimary)
                }
            }
            if !question.explanation.isEmpty {
                Text(question.explanation)
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(recite || isRight ? Theme.greenSoft : Theme.redSoft)
        .cornerRadius(12)
    }

    /// 把原始字母换算成显示位置的字母（打乱时答案字母随显示走）。
    private func displayText(_ question: Question, keys: [String]) -> String {
        if question.type == .judge {
            guard let first = keys.first else { return "未答" }
            return first == "true" ? "正确" : "错误"
        }
        if keys.isEmpty { return "未答" }
        let order = displayOptions(question)
        let letters = keys.compactMap { key -> String? in
            guard let original = Theme.letterIndex(key),
                  let position = order.firstIndex(of: original) else { return key }
            return Theme.letter(position)
        }
        return letters.sorted().joined(separator: "、")
    }

    private var emptyCard: some View {
        VStack(spacing: 14) {
            Text(emptyText)
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button("回到顺序模式") {
                cancelAuto()
                store.setMode(bank: bank, mode: .order, type: "all")
                enterQuestion()
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 20)
            .frame(height: 42)
        }
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    private var emptyText: String {
        switch progress.mode {
        case .wrong: return "还没有错题，先去刷几道吧"
        case .saved: return "还没有收藏的题，刷题时点星标收藏"
        default: return "这个筛选下没有题"
        }
    }

    // MARK: - 底部栏

    private var bottomBar: some View {
        GlassEffectContainer(spacing: 8) {
        HStack(spacing: 8) {
            barButton(title: "上一题", icon: "chevron.left", disabled: at <= 0 || list.isEmpty) {
                go(step: -1)
            }
            barButton(title: isSaved ? "已收藏" : "收藏",
                      icon: isSaved ? "star.fill" : "star",
                      tint: isSaved ? Theme.orange : Theme.textPrimary,
                      disabled: currentIndex == nil) {
                if let index = currentIndex {
                    store.toggleSaved(bank: bank, index: index)
                }
            }
            barButton(title: "题卡", icon: "square.grid.3x3", disabled: false) {
                showTicket = true
            }
            barButton(title: "下一题", icon: "chevron.right",
                      disabled: list.isEmpty || at >= list.count - 1) {
                go(step: 1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        }
    }

    private func barButton(title: String, icon: String, tint: Color = Theme.textPrimary,
                           disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                Text(title)
                    .font(.caption)
            }
            .foregroundColor(disabled ? Theme.textSecondary.opacity(0.4) : tint)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
        }
        .buttonStyle(.glass)
        .disabled(disabled)
    }

    // MARK: - 题卡

    /// 题卡独立成子视图：打开时只构建一次轻量快照（见 TicketSheetView），
    /// 不随 QuizView body 刷新反复 filter 全题库。
    private var ticketSheet: some View {
        TicketSheetView(bank: bank, progress: progress, currentIndex: currentIndex) { index in
            cancelAuto()
            slideDirection = (currentIndex.map { index >= $0 } ?? true) ? 1 : -1
            withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                store.jump(bank: bank, toQuestion: index)
            }
            showTicket = false
            enterQuestion()
        } onClose: {
            showTicket = false
        }
    }

    // MARK: - 动作

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                let width = value.translation.width
                let height = value.translation.height
                guard abs(width) > 60, abs(width) > abs(height) * 1.5 else { return }
                go(step: width < 0 ? 1 : -1)
            }
    }

    private func enterQuestion() {
        picks = record?.picked ?? []
        rebuildOptionOrder()
    }

    private func rebuildOptionOrder() {
        guard let question = question else {
            optionOrder = []
            return
        }
        let plain = Array(0..<question.options.count)
        if store.settings.shuffle && question.type != .judge && plain.count > 1 {
            optionOrder = plain.shuffled()
        } else {
            optionOrder = plain
        }
    }

    private func choose(_ key: String) {
        guard let question = question, !recite, !answered else { return }
        if question.type == .multi {
            if picks.contains(key) {
                picks.removeAll { $0 == key }
            } else {
                picks.append(key)
            }
            return
        }
        submit([key])
    }

    private func submit(_ picked: [String]) {
        guard let index = currentIndex, !recite, !answered else { return }
        var right = false
        withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) {
            right = store.answer(bank: bank, index: index, picked: picked)
        }
        picks = picked
        if right && store.settings.autoNext && at < list.count - 1 {
            cancelAuto()
            let work = DispatchWorkItem { go(step: 1) }
            autoWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        }
    }

    private func go(step: Int) {
        cancelAuto()
        let target = at + step
        guard target >= 0, target < list.count else { return }
        slideDirection = step >= 0 ? 1 : -1
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
            store.goToPosition(bank: bank, position: target,
                               markSkipped: step > 0 && !recite)
        }
    }

    private func cancelAuto() {
        autoWork?.cancel()
        autoWork = nil
    }
}

/// 刷题页禁用系统滑动返回：iOS 26 起除边缘 interactivePopGestureRecognizer 外，
/// 还有全屏 interactiveContentPopGestureRecognizer，只禁边缘那个无效（用户真机已验证）。
/// 这里两个都禁，并接管 delegate 让 shouldBegin 返回 false 双保险，
/// 防止 SwiftUI 重新 enable；离开页面恢复原 delegate 与 enabled 状态。
/// 导航栏返回改自定义按钮走 dismiss，不受影响。
private struct InteractivePopDisabler: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isHidden = true
        view.isUserInteractionEnabled = false
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.disable()
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.restore()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private weak var view: UIView?
        private var saved: [(UIGestureRecognizer, UIGestureRecognizerDelegate?)] = []
        private var attempts = 0

        func attach(to view: UIView) {
            self.view = view
            DispatchQueue.main.async { [weak self] in self?.disable() }
        }

        func disable() {
            guard let view = view else { return }
            var responder: UIResponder? = view
            var nav: UINavigationController?
            while let current = responder {
                if let controller = current as? UINavigationController {
                    nav = controller
                    break
                }
                if let controller = current as? UIViewController,
                   let navigation = controller.navigationController {
                    nav = navigation
                    break
                }
                responder = current.next
            }
            guard let nav = nav else {
                // 视图还没挂进导航层级时稍后重试，避免只在 update 时机错过就永远不生效。
                attempts += 1
                if attempts <= 30 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                        self?.disable()
                    }
                }
                return
            }
            attempts = 0
            var recognizers: [UIGestureRecognizer] = []
            if let edge = nav.interactivePopGestureRecognizer {
                recognizers.append(edge)
            }
            // iOS 26 全屏滑动返回手势，旧 SDK 无此属性，用 KVC 安全取。
            if nav.responds(to: Selector(("interactiveContentPopGestureRecognizer"))),
               let content = nav.value(forKey: "interactiveContentPopGestureRecognizer")
                as? UIGestureRecognizer {
                recognizers.append(content)
            }
            for recognizer in recognizers {
                if !saved.contains(where: { $0.0 === recognizer }) {
                    saved.append((recognizer, recognizer.delegate))
                }
                recognizer.isEnabled = false
                recognizer.delegate = self
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        func restore() {
            for (recognizer, delegate) in saved {
                recognizer.delegate = delegate
                recognizer.isEnabled = true
            }
            saved = []
        }
    }
}

// MARK: - 题卡 Sheet（性能优化）

/// 打开卡顿根源（中级工 2027 格）：
/// 1. 旧版 LazyVGrid 嵌在普通 VStack 里，懒加载失效，打开瞬间全量构建 2027 格；
/// 2. 每格带 glassInteractive 玻璃特效，逐格 backdrop 渲染极贵；
/// 3. 分区 filter / 已答统计在 body 里反复算，每格 saved.contains 数组线性查找。
/// 现改为：单层 LazyVGrid（Section 分组）真懒加载 + 打开时单遍预计算快照
/// （收藏转 Set、状态枚举化）+ 格子纯色填充无玻璃无阴影 + Equatable 格子。
private struct TicketSheetView: View {
    let bank: BankID
    let progress: Progress
    let currentIndex: Int?
    let onSelect: (Int) -> Void
    let onClose: () -> Void

    /// 快照只算一次存 State，body 刷新（滚动等）不再重算。
    @State private var sections: [TicketSectionData] = []

    private static let columns = [GridItem(.adaptive(minimum: 46), spacing: 8)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                legend
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                ScrollView {
                    LazyVGrid(columns: Self.columns, spacing: 8) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.cells) { cell in
                                    TicketCellView(cell: cell) { onSelect(cell.index) }
                                        .equatable()
                                }
                            } header: {
                                Text(section.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(Theme.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, 10)
                                    .padding(.bottom, 2)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
            }
            .background(Theme.ambientBackground)
            .navigationTitle("题卡 · \(bank.shortName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { onClose() }
                }
            }
            .task {
                // 等 sheet 弹出动画先跑，快照构建不抢首帧。
                if sections.isEmpty {
                    sections = Self.buildSections(bank: bank, progress: progress,
                                                  currentIndex: currentIndex)
                }
            }
        }
    }

    /// 单遍扫描全题库建快照：分区、已答/正确统计、每格状态一次算完。
    private static func buildSections(bank: BankID, progress: Progress,
                                      currentIndex: Int?) -> [TicketSectionData] {
        let savedSet = Set(progress.saved)
        var cellsByType: [QuestionType: [TicketCellData]] = [:]
        var doneByType: [QuestionType: Int] = [:]
        var rightByType: [QuestionType: Int] = [:]
        for question in BankStore.bank(bank).questions {
            let result = progress.records[String(question.index)]?.result
            if result != nil {
                doneByType[question.type, default: 0] += 1
                if result == "right" { rightByType[question.type, default: 0] += 1 }
            }
            let state: TicketCellData.State
            if question.index == currentIndex {
                state = .current
            } else {
                switch result {
                case "right": state = .right
                case "wrong": state = .wrong
                case "skipped": state = .skipped
                default: state = .unanswered
                }
            }
            cellsByType[question.type, default: []].append(
                TicketCellData(index: question.index, state: state,
                               starred: savedSet.contains(question.index)))
        }
        return [QuestionType.single, .multi, .judge].compactMap { type in
            guard let cells = cellsByType[type], !cells.isEmpty else { return nil }
            let done = doneByType[type] ?? 0
            let title = "\(type.label) · \(cells.count) 题"
                + (done > 0 ? " · 已答 \(done) · 正确 \(rightByType[type] ?? 0)" : "")
            return TicketSectionData(id: type.rawValue, title: title, cells: cells)
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            legendItem(color: Theme.textSecondary.opacity(0.35), text: "未答")
            legendItem(color: Theme.green, text: "答对")
            legendItem(color: Theme.red, text: "答错")
            legendItem(color: Theme.orange, text: "跳过")
            HStack(spacing: 4) {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundColor(Theme.orange)
                Text("收藏")
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
            }
            Spacer()
        }
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color.opacity(0.25))
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(color, lineWidth: 1)
                )
                .frame(width: 14, height: 14)
            Text(text)
                .font(.caption)
                .foregroundColor(Theme.textSecondary)
        }
    }
}

private struct TicketSectionData: Identifiable {
    let id: String
    let title: String
    let cells: [TicketCellData]
}

private struct TicketCellData: Identifiable, Equatable {
    enum State: Equatable {
        case unanswered, right, wrong, skipped, current
    }
    let index: Int
    let state: State
    let starred: Bool
    var id: Int { index }
}

/// 轻量格子：纯色填充 + 描边，无玻璃特效/阴影；Equatable 使滚动时
/// 未变化格子不重渲染（闭包不参与比较）。
private struct TicketCellView: View, Equatable {
    let cell: TicketCellData
    let action: () -> Void

    static func == (lhs: TicketCellView, rhs: TicketCellView) -> Bool {
        lhs.cell == rhs.cell
    }

    var body: some View {
        let (bg, fg): (Color, Color) = {
            switch cell.state {
            case .current: return (Theme.accent, .white)
            case .right: return (Theme.greenSoft, Theme.green)
            case .wrong: return (Theme.redSoft, Theme.red)
            case .skipped: return (Theme.orangeSoft, Theme.orange)
            case .unanswered: return (Theme.cardBackground, Theme.textSecondary)
            }
        }()
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Text("\(cell.index + 1)")
                    .font(.caption.weight(cell.state == .current ? .bold : .regular))
                    .foregroundColor(fg)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(bg)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(cell.state == .current ? Theme.accent
                                    : Theme.separator.opacity(0.5),
                                    lineWidth: cell.state == .current ? 2 : 0.5)
                    )
                if cell.starred {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9))
                        .foregroundColor(Theme.orange)
                        .padding(3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
