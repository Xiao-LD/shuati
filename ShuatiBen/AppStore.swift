import Foundation
import Combine

/// 全局状态与本地存储。UserDefaults 键名、JSON 结构与网页版完全一致，
/// 云同步直接搬运这些键的 JSON 字符串（见 exportSyncData / importSyncData）。
/// 时间戳一律为毫秒（与网页版 Date.now() 一致）。
@MainActor
final class AppStore: ObservableObject {
    @Published var progress: [BankID: Progress] = [:]
    @Published var wrongbooks: [BankID: Wrongbook] = [:]
    @Published var settings: Settings = Settings() {
        didSet { if !isImporting { persistSettings() } }
    }
    @Published var exam: ExamState?
    @Published var examCfg: ExamCfg = ExamCfg() {
        didSet { if !isImporting { persistExamCfg() } }
    }
    @Published var history: [HistoryEntry] = []
    @Published var importedBanks: [ImportedBankMeta] = []

    /// 内置三本 + 导入题库（首页展示顺序）。
    var allBankIDs: [BankID] { BankID.builtins + importedBanks.map { $0.bankID } }

    /// 每次保存记录（进度/错题本/考试/历史）后回调，供云同步防抖上传。
    /// settings / examCfg 变更不触发。
    var onLocalChange: (() -> Void)?

    private let defaults = UserDefaults.standard
    private var isImporting = false

    // MARK: 键名（与网页版一致）

    private func progressKey(_ bank: BankID) -> String { "qb.progress." + bank.rawValue }
    private func wrongbookKey(_ bank: BankID) -> String { "qb.wrongbook." + bank.rawValue }
    private func wrongbookResetKey(_ bank: BankID) -> String { "qb.wrongbookReset." + bank.rawValue }
    private let settingsKey = "qb.settings"
    private let examKey = "qb.exam"
    private let examCfgKey = "qb.exam.cfg"
    private let historyKey = "qb.exam.history"
    private let bankVersionKey = "qb.bankVersion"
    private let themeKey = "qb.theme"
    private let cloudSyncKey = "qb.cloudSync"

    private static var nowMs: Double { Date().timeIntervalSince1970 * 1000 }

    init() {
        // 加载期间抑制 settings/examCfg 的 didSet 落盘，只读不写。
        isImporting = true
        loadAll()
        isImporting = false
    }

    // MARK: - 加载与清洗

    private func loadAll() {
        importedBanks = ImportedBankStore.metas()
        var loadedProgress: [BankID: Progress] = [:]
        var loadedWrongbooks: [BankID: Wrongbook] = [:]
        for bank in allBankIDs {
            loadedProgress[bank] = sanitize(decode(Progress.self, key: progressKey(bank)) ?? Progress(),
                                            bank: bank)
            loadedWrongbooks[bank] = sanitize(decode(Wrongbook.self, key: wrongbookKey(bank)) ?? Wrongbook(),
                                              bank: bank)
        }
        progress = loadedProgress
        wrongbooks = loadedWrongbooks
        // 队列为空或顺序模式题量对不上（题库补题）时按当前模式重建，不丢已答记录。
        for bank in allBankIDs {
            guard var p = progress[bank] else { continue }
            let expected = buildList(bank: bank, mode: .order, type: p.type)
            if p.list.isEmpty || (p.mode == .order && p.list.count != expected.count) {
                p.list = buildList(bank: bank, mode: p.mode, type: p.type)
                p.at = min(p.at, max(0, p.list.count - 1))
                progress[bank] = p
            }
        }
        settings = decode(Settings.self, key: settingsKey) ?? Settings()
        exam = sanitize(decode(ExamState.self, key: examKey))
        examCfg = decode(ExamCfg.self, key: examCfgKey) ?? ExamCfg()
        history = sanitize(decode([HistoryEntry].self, key: historyKey) ?? [])
    }

    private func sanitize(_ raw: Progress, bank: BankID) -> Progress {
        let total = BankStore.bank(bank).questions.count
        func validIndexes(_ list: [Int], dedupe: Bool) -> [Int] {
            var seen = Set<Int>()
            var out: [Int] = []
            for n in list where n >= 0 && n < total {
                if dedupe {
                    if seen.contains(n) { continue }
                    seen.insert(n)
                }
                out.append(n)
            }
            return out
        }
        var p = raw
        p.v = 1
        p.list = validIndexes(raw.list, dedupe: false)
        p.wrong = validIndexes(raw.wrong, dedupe: true)
        p.saved = validIndexes(raw.saved, dedupe: true)
        p.order = validIndexes(raw.order, dedupe: true)
        p.records = raw.records.filter { key, _ in
            guard let index = Int(key) else { return false }
            return index >= 0 && index < total
        }
        p.at = max(0, min(raw.at, max(0, p.list.count - 1)))
        return p
    }

    private func sanitize(_ raw: Wrongbook, bank: BankID) -> Wrongbook {
        let total = BankStore.bank(bank).questions.count
        var book = raw
        book.v = 1
        book.items = raw.items.filter { key, _ in
            guard let index = Int(key) else { return false }
            return index >= 0 && index < total
        }
        return book
    }

    private func sanitizeItems(_ raw: [ExamItem]) -> [ExamItem] {
        var seen = Set<String>()
        var out: [ExamItem] = []
        for item in raw {
            let total = BankStore.bank(item.bank).questions.count
            guard item.index >= 0, item.index < total, !seen.contains(item.key) else { continue }
            seen.insert(item.key)
            out.append(item)
        }
        return out
    }

    private func sanitizeAnswers(_ raw: [String: [String]], items: [ExamItem]) -> [String: [String]] {
        let inside = Set(items.map { $0.key })
        return raw.filter { inside.contains($0.key) }
            .mapValues { Array($0.prefix(8)) }
    }

    private func sanitize(_ raw: ExamState?) -> ExamState? {
        guard var state = raw else { return nil }
        state.v = 2
        state.items = sanitizeItems(state.items)
        guard !state.items.isEmpty else { return nil }
        state.answers = sanitizeAnswers(state.answers, items: state.items)
        if state.startedAt <= 0 { state.startedAt = Self.nowMs }
        if state.duration < 0 || state.duration > 600 { state.duration = 0 }
        if state.duration > 0 && state.deadline <= 0 {
            state.deadline = state.startedAt + Double(state.duration) * 60000
        }
        if state.duration == 0 { state.deadline = 0 }
        state.at = max(0, min(state.at, state.items.count - 1))
        return state
    }

    private func sanitize(_ raw: [HistoryEntry]) -> [HistoryEntry] {
        var out: [HistoryEntry] = []
        for var entry in raw {
            entry.v = 2
            entry.items = sanitizeItems(entry.items)
            guard !entry.items.isEmpty else { continue }
            entry.answers = sanitizeAnswers(entry.answers, items: entry.items)
            entry.midCount = entry.items.filter { $0.bank == .mid }.count
            entry.highCount = entry.items.filter { $0.bank == .high }.count
            entry.moniCount = entry.items.filter { $0.bank == .moni }.count
            entry.total = entry.items.count
            entry.right = max(0, min(entry.right, entry.total))
            entry.seconds = max(0, entry.seconds)
            if entry.duration < 0 || entry.duration > 600 { entry.duration = 0 }
            if entry.finishedAt <= 0 { entry.finishedAt = Self.nowMs }
            out.append(entry)
        }
        out.sort { $0.finishedAt > $1.finishedAt }
        return Array(out.prefix(50))
    }

    // MARK: - 编解码与落盘

    private func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let text = defaults.string(forKey: key),
              let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value),
              let text = String(data: data, encoding: .utf8) else { return }
        defaults.set(text, forKey: key)
    }

    private func persistProgress(_ bank: BankID) {
        if let p = progress[bank] { persist(p, key: progressKey(bank)) }
    }

    private func persistWrongbook(_ bank: BankID) {
        if let book = wrongbooks[bank] { persist(book, key: wrongbookKey(bank)) }
    }

    private func persistSettings() { persist(settings, key: settingsKey) }
    private func persistExamCfg() { persist(examCfg, key: examCfgKey) }

    private func notifyChange() { onLocalChange?() }

    /// 供其他模块在直接改了 progress 后落盘（会触发云同步回调）。
    func saveProgress(bank: BankID) {
        persistProgress(bank)
        notifyChange()
    }

    /// 供其他模块在直接改了错题本后落盘（会触发云同步回调）。
    func saveWrongbook(bank: BankID) {
        persistWrongbook(bank)
        notifyChange()
    }

    func saveSettings() { persistSettings() }

    // MARK: - 统计与队列

    func stats(bank: BankID) -> (done: Int, right: Int, wrong: Int) {
        guard let p = progress[bank] else { return (0, 0, 0) }
        var right = 0
        var wrong = 0
        for record in p.records.values {
            if record.result == "right" { right += 1 }
            else if record.result == "wrong" { wrong += 1 }
        }
        return (p.records.count, right, wrong)
    }

    func buildList(bank: BankID, mode: QuizMode, type: String) -> [Int] {
        let questions = BankStore.bank(bank).questions
        var pool: [Int] = []
        for q in questions where type == "all" || q.type.rawValue == type {
            pool.append(q.index)
        }
        switch mode {
        case .order:
            return pool
        case .random:
            return pool.shuffled()
        case .wrong, .saved:
            let inside = Set(pool)
            let source = mode == .wrong
                ? (progress[bank]?.wrong ?? [])
                : (progress[bank]?.saved ?? [])
            return source.filter { inside.contains($0) }
        }
    }

    func setMode(bank: BankID, mode: QuizMode, type: String) {
        guard var p = progress[bank] else { return }
        p.mode = mode
        p.type = type
        progress[bank] = p // buildList 要读最新的 wrong/saved，先写回再建队列
        p.list = buildList(bank: bank, mode: mode, type: type)
        p.at = 0
        p.updatedAt = Self.nowMs
        progress[bank] = p
        persistProgress(bank)
        notifyChange()
    }

    /// 切到队列中的某个位置。markSkipped 为 true 时，当前题未答则记为跳过（与网页版一致）。
    func goToPosition(bank: BankID, position: Int, markSkipped: Bool) {
        guard var p = progress[bank], !p.list.isEmpty else { return }
        let target = max(0, min(position, p.list.count - 1))
        if markSkipped, p.at >= 0, p.at < p.list.count {
            let current = p.list[p.at]
            if p.records[String(current)] == nil {
                p.records[String(current)] = AnswerRecord(result: "skipped", picked: [])
            }
        }
        p.at = target
        p.updatedAt = Self.nowMs
        progress[bank] = p
        persistProgress(bank)
        notifyChange()
    }

    /// 跳到指定题（搜索结果、题卡点选）。当前模式/题型容不下这道题时自动放宽，
    /// 规则与网页版 jumpToQuestion 一致。
    func jump(bank: BankID, toQuestion index: Int) {
        guard var p = progress[bank],
              let question = BankStore.question(bank: bank, index: index) else { return }
        func holds(_ mode: QuizMode, _ type: String) -> Bool {
            if type != "all" && question.type.rawValue != type { return false }
            if mode == .wrong { return p.wrong.contains(index) }
            if mode == .saved { return p.saved.contains(index) }
            return true
        }
        var mode = p.mode
        var type = p.type
        if !holds(mode, type) {
            if type != "all" && question.type.rawValue != type { type = question.type.rawValue }
            if !holds(mode, type) { mode = .order }
            if !holds(mode, type) { type = "all" }
        }
        p.mode = mode
        p.type = type
        progress[bank] = p
        p.list = buildList(bank: bank, mode: mode, type: type)
        guard let position = p.list.firstIndex(of: index) else { return }
        p.at = position
        p.updatedAt = Self.nowMs
        progress[bank] = p
        persistProgress(bank)
        notifyChange()
    }

    // MARK: - 作答

    static func isRight(_ q: Question, picked: [String]) -> Bool {
        guard !picked.isEmpty, !q.answer.isEmpty else { return false }
        if q.type == .multi {
            return picked.count == q.answer.count && Set(picked) == Set(q.answer)
        }
        return picked.first == q.answer.first
    }

    /// 判题并写记录：答错进 progress.wrong 并记错题本，答对从 progress.wrong 移除
    /// （错题本保留）。返回是否答对。是否允许重答由调用方控制（已答题锁定）。
    @discardableResult
    func answer(bank: BankID, index: Int, picked: [String]) -> Bool {
        guard var p = progress[bank],
              let question = BankStore.question(bank: bank, index: index) else { return false }
        let right = Self.isRight(question, picked: picked)
        p.records[String(index)] = AnswerRecord(result: right ? "right" : "wrong", picked: picked)
        if right {
            p.wrong.removeAll { $0 == index }
        } else if !p.wrong.contains(index) {
            p.wrong.append(index)
            p.wrong.sort()
        }
        p.updatedAt = Self.nowMs
        progress[bank] = p
        persistProgress(bank)
        if !right {
            applyWrong(bank: bank, index: index, picked: picked, src: "practice")
            persistWrongbook(bank)
        }
        notifyChange()
        return right
    }

    private func applyWrong(bank: BankID, index: Int, picked: [String], src: String) {
        var book = wrongbooks[bank] ?? Wrongbook()
        let key = String(index)
        let prevCount = book.items[key]?.count ?? 0
        book.items[key] = WrongItem(picked: Array(picked.prefix(8)),
                                    count: prevCount + 1,
                                    at: Self.nowMs,
                                    src: src == "exam" ? "exam" : "practice")
        wrongbooks[bank] = book
    }

    /// 记一笔错题本（模考交卷时调用，src 传 "exam"）。只动错题本，不动刷题进度。
    func recordWrong(bank: BankID, index: Int, picked: [String], src: String) {
        guard BankStore.question(bank: bank, index: index) != nil else { return }
        applyWrong(bank: bank, index: index, picked: picked, src: src)
        persistWrongbook(bank)
        notifyChange()
    }

    func toggleSaved(bank: BankID, index: Int) {
        guard var p = progress[bank] else { return }
        if p.saved.contains(index) {
            p.saved.removeAll { $0 == index }
        } else {
            p.saved.append(index)
            p.saved.sort()
        }
        p.updatedAt = Self.nowMs
        progress[bank] = p
        persistProgress(bank)
        notifyChange()
    }

    /// 重新刷题：只清作答记录与正确率，保留收藏、错题队列、错题本与考试历史。
    func resetBank(bank: BankID) {
        guard var p = progress[bank] else { return }
        p.records = [:]
        p.order = []
        p.at = 0
        progress[bank] = p
        p.list = buildList(bank: bank, mode: p.mode, type: p.type)
        p.updatedAt = Self.nowMs
        progress[bank] = p
        persistProgress(bank)
        notifyChange()
    }

    /// 清空错题本。按网页版约定删键并打 reset 标记，防止旧记录回填。
    func clearWrongbook(bank: BankID) {
        wrongbooks[bank] = Wrongbook()
        defaults.removeObject(forKey: wrongbookKey(bank))
        defaults.set("1", forKey: wrongbookResetKey(bank))
        notifyChange()
    }

    // MARK: - 考试

    func saveExam() {
        if let state = exam {
            persist(state, key: examKey)
        } else {
            defaults.removeObject(forKey: examKey)
        }
        notifyChange()
    }

    func clearExam() {
        exam = nil
        defaults.removeObject(forKey: examKey)
        notifyChange()
    }

    func saveExamCfg() {
        persistExamCfg()
    }

    func appendHistory(_ entry: HistoryEntry) {
        history.insert(entry, at: 0)
        history.sort { $0.finishedAt > $1.finishedAt }
        history = Array(history.prefix(50))
        persist(history, key: historyKey)
        notifyChange()
    }

    // MARK: - 导入题库

    /// 导入题库的进度/错题键只存本机，不进云同步（题库文件不在云端，
    /// 同步过去别的设备也打不开，还会被网页版拉取时误删）。
    static func isImportedKey(_ key: String) -> Bool { key.contains(".imp-") }

    @discardableResult
    func addImportedBank(name: String, questions: [ImportedQuestion]) -> BankID? {
        guard let meta = ImportedBankStore.add(name: name, questions: questions) else { return nil }
        importedBanks = ImportedBankStore.metas()
        let bank = meta.bankID
        var p = Progress()
        progress[bank] = p
        p.list = buildList(bank: bank, mode: .order, type: "all")
        progress[bank] = p
        wrongbooks[bank] = Wrongbook()
        persistProgress(bank)
        persistWrongbook(bank)
        return bank
    }

    func renameImportedBank(_ bank: BankID, to name: String) {
        ImportedBankStore.rename(bank, to: name)
        importedBanks = ImportedBankStore.metas()
    }

    func deleteImportedBank(_ bank: BankID) {
        ImportedBankStore.delete(bank)
        importedBanks = ImportedBankStore.metas()
        progress[bank] = nil
        wrongbooks[bank] = nil
        defaults.removeObject(forKey: progressKey(bank))
        defaults.removeObject(forKey: wrongbookKey(bank))
        defaults.removeObject(forKey: wrongbookResetKey(bank))
        // 考试/历史里引用已删题库的题在下次 loadAll 时会被 sanitize 清掉
        if let state = exam, state.items.contains(where: { $0.bank == bank }) {
            clearExam()
        }
    }

    // MARK: - 云同步对接

    /// 收集所有 qb.* 键的 JSON 字符串（不含同步自身的 qb.cloudSync），
    /// 并带上版本与主题标记。直接读已落盘的字符串，不重新编码，避免无谓差异。
    func exportSyncData() -> [String: String] {
        var data: [String: String] = [:]
        for (key, value) in defaults.dictionaryRepresentation() {
            guard key.hasPrefix("qb."), key != cloudSyncKey, !Self.isImportedKey(key),
                  let text = value as? String else { continue }
            data[key] = text
        }
        data[bankVersionKey] = "2"
        data[themeKey] = "blue"
        return data
    }

    /// 写入云端数据并重新加载全部状态。不触发 onLocalChange。
    /// 与网页版拉取一致：本地有、云端没有的 qb.* 键会被删掉（qb.cloudSync 除外）。
    func importSyncData(_ data: [String: String]) {
        isImporting = true
        defer { isImporting = false }
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix("qb.") && key != cloudSyncKey && !Self.isImportedKey(key) && data[key] == nil {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in data where key.hasPrefix("qb.") && key != cloudSyncKey && !Self.isImportedKey(key) {
            defaults.set(value, forKey: key)
        }
        loadAll()
    }

    /// 从备份文件覆盖恢复（data 为 BackupFile.parse 校验通过的键值表）。
    /// 恢复后把备份里各题库 progress 的 updatedAt 刷到当前时间，并触发
    /// onLocalChange，让云同步下次以本机（刚恢复的记录）为准上传，
    /// 避免云端旧记录把恢复结果覆盖回去。
    func restoreBackup(_ data: [String: String]) {
        importSyncData(data)
        let now = Self.nowMs
        for bank in allBankIDs where data[progressKey(bank)] != nil {
            guard var p = progress[bank] else { continue }
            p.updatedAt = now
            progress[bank] = p
            persistProgress(bank)
        }
        notifyChange()
    }
}
