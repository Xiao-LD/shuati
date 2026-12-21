import Foundation

// MARK: - 题库标识

/// 题库标识。内置三本 rawValue 与网页版一致；导入题库为 "imp-<随机>"。
/// Codable 编码为纯字符串，与网页版 ExamItem.bank 格式兼容。
struct BankID: RawRepresentable, Hashable, Codable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }

    static let mid = BankID(rawValue: "biandian-mid")
    static let high = BankID(rawValue: "gaoji")
    static let moni = BankID(rawValue: "moni")
    static let builtins: [BankID] = [.mid, .high, .moni]
    /// 兼容旧代码：仅内置三本。含导入题库的完整列表见 BankStore.allBankIDs。
    static let allCases: [BankID] = builtins

    var isBuiltin: Bool { Self.builtins.contains(self) }
    var isImported: Bool { rawValue.hasPrefix("imp-") }

    var name: String {
        switch self {
        case .mid: return "变配电中级工题库"
        case .high: return "高级工题库"
        case .moni: return "变电摸底试卷"
        default: return ImportedBankStore.name(for: self) ?? rawValue
        }
    }

    var shortName: String {
        switch self {
        case .mid: return "中级工"
        case .high: return "高级工"
        case .moni: return "摸底试卷"
        default:
            let n = name
            return n.count > 8 ? String(n.prefix(8)) + "…" : n
        }
    }

    /// Resources/banks 下的 JSON 文件名（不含扩展名），与 rawValue 一致（仅内置）。
    var fileName: String { rawValue }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        rawValue = try c.decode(String.self)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

enum QuestionType: String, Codable {
    case single
    case multi
    case judge

    var label: String {
        switch self {
        case .single: return "单选"
        case .multi: return "多选"
        case .judge: return "判断"
        }
    }
}

struct Question: Identifiable {
    let bank: BankID
    let index: Int
    let stem: String
    let options: [String]
    /// 单选 ["B"]，多选 ["A", "B", "D"]，判断 ["true"] 或 ["false"]。
    let answer: [String]
    let type: QuestionType
    let explanation: String

    var id: String { bank.rawValue + ":" + String(index) }
}

struct Bank {
    let id: BankID
    let questions: [Question]
}

enum QuizMode: String, Codable {
    case order
    case random
    case wrong
    case saved

    var label: String {
        switch self {
        case .order: return "顺序"
        case .random: return "随机"
        case .wrong: return "只看错题"
        case .saved: return "只看收藏"
        }
    }
}

// MARK: - 与网页版共用的记录结构（JSON 字段与网页版完全一致，时间戳为毫秒）

struct AnswerRecord: Codable {
    var result: String // right / wrong / skipped
    var picked: [String]
}

struct Progress: Codable {
    var v: Int = 1
    var at: Int = 0
    var mode: QuizMode = .order
    var type: String = "all" // all / single / multi / judge
    var list: [Int] = []
    var records: [String: AnswerRecord] = [:]
    var wrong: [Int] = []
    var saved: [Int] = []
    var order: [Int] = []
    var updatedAt: Double = 0
}

struct WrongItem: Codable {
    var picked: [String]
    var count: Int
    var at: Double
    var src: String // practice / exam
}

struct Wrongbook: Codable {
    var v: Int = 1
    var items: [String: WrongItem] = [:]
}

struct Settings: Codable {
    var shuffle: Bool = false
    var autoNext: Bool = true
    var uiOpen: Bool = false
    var recite: Bool = false
}

struct ExamItem: Codable, Hashable {
    var bank: BankID
    var index: Int
    var key: String { bank.rawValue + ":" + String(index) }
}

struct ExamState: Codable {
    var v: Int = 2
    var startedAt: Double
    var duration: Int // 分钟，0 不限
    var deadline: Double
    var items: [ExamItem]
    var answers: [String: [String]]
    var at: Int
}

struct ExamCfg: Codable {
    var single: Int = 0
    var multi: Int = 0
    var judge: Int = 0
    var source: String = "mid" // mid / high / moni / mix
    var duration: Int = 30
}

struct TypeStat: Codable {
    var right: Int
    var total: Int
}

struct HistoryEntry: Codable, Identifiable {
    var v: Int = 2
    var finishedAt: Double
    var source: String
    var midCount: Int
    var highCount: Int
    var moniCount: Int
    var items: [ExamItem]
    var answers: [String: [String]]
    var right: Int
    var total: Int
    var byType: [String: TypeStat]
    var seconds: Int
    var duration: Int
    var auto: Bool
    var id: Double { finishedAt }
}

// MARK: - 容错解码
// 网页版旧数据可能缺字段或带未知枚举值，解码时逐字段给默认值，
// 避免整份记录因为一个字段对不上就被丢掉。放在 extension 里以保留 memberwise init。

extension AnswerRecord {
    private enum CodingKeys: String, CodingKey { case result, picked, right }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let r = try c.decodeIfPresent(String.self, forKey: .result),
           r == "right" || r == "wrong" || r == "skipped" {
            result = r
        } else if let legacy = try c.decodeIfPresent(Bool.self, forKey: .right) {
            result = legacy ? "right" : "wrong"
        } else {
            result = "wrong"
        }
        picked = try c.decodeIfPresent([String].self, forKey: .picked) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(result, forKey: .result)
        try c.encode(picked, forKey: .picked)
    }
}

extension Progress {
    private enum CodingKeys: String, CodingKey {
        case v, at, mode, type, list, records, wrong, saved, order, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 1
        at = try c.decodeIfPresent(Int.self, forKey: .at) ?? 0
        let modeRaw = try c.decodeIfPresent(String.self, forKey: .mode) ?? "order"
        mode = QuizMode(rawValue: modeRaw) ?? .order
        let typeRaw = try c.decodeIfPresent(String.self, forKey: .type) ?? "all"
        type = ["all", "single", "multi", "judge"].contains(typeRaw) ? typeRaw : "all"
        list = try c.decodeIfPresent([Int].self, forKey: .list) ?? []
        records = try c.decodeIfPresent([String: AnswerRecord].self, forKey: .records) ?? [:]
        wrong = try c.decodeIfPresent([Int].self, forKey: .wrong) ?? []
        saved = try c.decodeIfPresent([Int].self, forKey: .saved) ?? []
        order = try c.decodeIfPresent([Int].self, forKey: .order) ?? []
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encode(at, forKey: .at)
        try c.encode(mode, forKey: .mode)
        try c.encode(type, forKey: .type)
        try c.encode(list, forKey: .list)
        try c.encode(records, forKey: .records)
        try c.encode(wrong, forKey: .wrong)
        try c.encode(saved, forKey: .saved)
        try c.encode(order, forKey: .order)
        try c.encode(updatedAt, forKey: .updatedAt)
    }
}

extension WrongItem {
    private enum CodingKeys: String, CodingKey { case picked, count, at, src }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        picked = try c.decodeIfPresent([String].self, forKey: .picked) ?? []
        let rawCount = try c.decodeIfPresent(Int.self, forKey: .count) ?? 1
        count = max(1, rawCount)
        at = try c.decodeIfPresent(Double.self, forKey: .at) ?? 0
        let rawSrc = try c.decodeIfPresent(String.self, forKey: .src) ?? "practice"
        src = rawSrc == "exam" ? "exam" : "practice"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(picked, forKey: .picked)
        try c.encode(count, forKey: .count)
        try c.encode(at, forKey: .at)
        try c.encode(src, forKey: .src)
    }
}

extension Wrongbook {
    private enum CodingKeys: String, CodingKey { case v, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 1
        items = try c.decodeIfPresent([String: WrongItem].self, forKey: .items) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encode(items, forKey: .items)
    }
}

extension Settings {
    private enum CodingKeys: String, CodingKey { case shuffle, autoNext, uiOpen, recite }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shuffle = try c.decodeIfPresent(Bool.self, forKey: .shuffle) ?? false
        autoNext = try c.decodeIfPresent(Bool.self, forKey: .autoNext) ?? true
        uiOpen = try c.decodeIfPresent(Bool.self, forKey: .uiOpen) ?? false
        recite = try c.decodeIfPresent(Bool.self, forKey: .recite) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(shuffle, forKey: .shuffle)
        try c.encode(autoNext, forKey: .autoNext)
        try c.encode(uiOpen, forKey: .uiOpen)
        try c.encode(recite, forKey: .recite)
    }
}

extension ExamItem {
    private enum CodingKeys: String, CodingKey { case bank, index }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawBank = try c.decodeIfPresent(String.self, forKey: .bank) ?? BankID.mid.rawValue
        bank = BankID(rawValue: rawBank)
        index = try c.decodeIfPresent(Int.self, forKey: .index) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(bank, forKey: .bank)
        try c.encode(index, forKey: .index)
    }
}

extension ExamState {
    private enum CodingKeys: String, CodingKey {
        case v, startedAt, duration, deadline, items, answers, at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 2
        startedAt = try c.decodeIfPresent(Double.self, forKey: .startedAt) ?? 0
        duration = try c.decodeIfPresent(Int.self, forKey: .duration) ?? 0
        deadline = try c.decodeIfPresent(Double.self, forKey: .deadline) ?? 0
        items = try c.decodeIfPresent([ExamItem].self, forKey: .items) ?? []
        answers = try c.decodeIfPresent([String: [String]].self, forKey: .answers) ?? [:]
        at = try c.decodeIfPresent(Int.self, forKey: .at) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encode(duration, forKey: .duration)
        try c.encode(deadline, forKey: .deadline)
        try c.encode(items, forKey: .items)
        try c.encode(answers, forKey: .answers)
        try c.encode(at, forKey: .at)
    }
}

extension ExamCfg {
    private enum CodingKeys: String, CodingKey { case single, multi, judge, source, duration }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        single = max(0, try c.decodeIfPresent(Int.self, forKey: .single) ?? 0)
        multi = max(0, try c.decodeIfPresent(Int.self, forKey: .multi) ?? 0)
        judge = max(0, try c.decodeIfPresent(Int.self, forKey: .judge) ?? 0)
        let rawSource = try c.decodeIfPresent(String.self, forKey: .source) ?? "mid"
        source = (["mid", "high", "moni", "mix"].contains(rawSource) || rawSource.hasPrefix("imp-")) ? rawSource : "mid"
        let rawDuration = try c.decodeIfPresent(Int.self, forKey: .duration) ?? 30
        duration = (0...600).contains(rawDuration) ? rawDuration : 30
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(single, forKey: .single)
        try c.encode(multi, forKey: .multi)
        try c.encode(judge, forKey: .judge)
        try c.encode(source, forKey: .source)
        try c.encode(duration, forKey: .duration)
    }
}

extension TypeStat {
    private enum CodingKeys: String, CodingKey { case right, total }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        right = try c.decodeIfPresent(Int.self, forKey: .right) ?? 0
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(right, forKey: .right)
        try c.encode(total, forKey: .total)
    }
}

extension HistoryEntry {
    private enum CodingKeys: String, CodingKey {
        case v, finishedAt, source, midCount, highCount, moniCount
        case items, answers, right, total, byType, seconds, duration, auto
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 2
        finishedAt = try c.decodeIfPresent(Double.self, forKey: .finishedAt) ?? 0
        let rawSource = try c.decodeIfPresent(String.self, forKey: .source) ?? "mid"
        source = (["mid", "high", "moni", "mix"].contains(rawSource) || rawSource.hasPrefix("imp-")) ? rawSource : "mid"
        midCount = try c.decodeIfPresent(Int.self, forKey: .midCount) ?? 0
        highCount = try c.decodeIfPresent(Int.self, forKey: .highCount) ?? 0
        moniCount = try c.decodeIfPresent(Int.self, forKey: .moniCount) ?? 0
        items = try c.decodeIfPresent([ExamItem].self, forKey: .items) ?? []
        answers = try c.decodeIfPresent([String: [String]].self, forKey: .answers) ?? [:]
        right = try c.decodeIfPresent(Int.self, forKey: .right) ?? 0
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        byType = try c.decodeIfPresent([String: TypeStat].self, forKey: .byType) ?? [:]
        seconds = try c.decodeIfPresent(Int.self, forKey: .seconds) ?? 0
        duration = try c.decodeIfPresent(Int.self, forKey: .duration) ?? 0
        auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encode(finishedAt, forKey: .finishedAt)
        try c.encode(source, forKey: .source)
        try c.encode(midCount, forKey: .midCount)
        try c.encode(highCount, forKey: .highCount)
        try c.encode(moniCount, forKey: .moniCount)
        try c.encode(items, forKey: .items)
        try c.encode(answers, forKey: .answers)
        try c.encode(right, forKey: .right)
        try c.encode(total, forKey: .total)
        try c.encode(byType, forKey: .byType)
        try c.encode(seconds, forKey: .seconds)
        try c.encode(duration, forKey: .duration)
        try c.encode(auto, forKey: .auto)
    }
}

// MARK: - 题库加载

/// 题库 JSON 格式：数组的数组 [题干, [选项...], 答案, 类型, 解析]，
/// 类型 s=单选（答案如 "B"）、m=多选（答案如 "ABD"）、j=判断（选项为空，答案 1=对 / 0=错）。
enum BankStore {
    private(set) static var banks: [Bank] = BankID.builtins.map { load($0) } + ImportedBankStore.loadBanks()

    static var allBankIDs: [BankID] { banks.map { $0.id } }

    /// 导入/删除/重命名后刷新导入题库部分。
    static func reloadImported() {
        banks = BankID.builtins.map { bank($0) } + ImportedBankStore.loadBanks()
    }

    static func bank(_ id: BankID) -> Bank {
        banks.first(where: { $0.id == id }) ?? Bank(id: id, questions: [])
    }

    static func question(bank: BankID, index: Int) -> Question? {
        let questions = BankStore.bank(bank).questions
        guard index >= 0, index < questions.count else { return nil }
        return questions[index]
    }

    private static func load(_ id: BankID) -> Bank {
        guard let url = resourceURL(for: id),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let rows = raw as? [Any] else {
            return Bank(id: id, questions: [])
        }
        // 逐行生成题目，坏行也占位，保证 index 与原题号一一对应不漂移。
        let questions = rows.enumerated().map { index, row in
            parse(row: row, bank: id, index: index)
        }
        return Bank(id: id, questions: questions)
    }

    private static func resourceURL(for id: BankID) -> URL? {
        let bundle = Bundle.main
        if let url = bundle.url(forResource: id.fileName, withExtension: "json",
                                subdirectory: "Resources/banks") {
            return url
        }
        if let url = bundle.url(forResource: id.fileName, withExtension: "json",
                                subdirectory: "banks") {
            return url
        }
        return bundle.url(forResource: id.fileName, withExtension: "json")
    }

    static func parse(row: Any, bank: BankID, index: Int) -> Question {
        let fields = row as? [Any] ?? []
        func field(_ i: Int) -> Any? { i < fields.count ? fields[i] : nil }

        let stem = field(0) as? String ?? ""
        let options = (field(1) as? [Any] ?? []).map { $0 as? String ?? String(describing: $0) }
        let code = field(3) as? String ?? "s"
        let type: QuestionType
        switch code {
        case "m", "multi": type = .multi
        case "j", "judge": type = .judge
        default: type = .single
        }

        let answer: [String]
        if type == .judge {
            if let number = field(2) as? NSNumber {
                answer = [number.boolValue ? "true" : "false"]
            } else if let text = field(2) as? String {
                answer = [(text == "true" || text == "1") ? "true" : "false"]
            } else {
                answer = ["false"]
            }
        } else if let text = field(2) as? String {
            answer = text.map { String($0) }.filter { $0 >= "A" && $0 <= "Z" }
        } else if let list = field(2) as? [Any] {
            answer = list.compactMap { $0 as? String }
        } else {
            answer = []
        }

        let explanation = field(4) as? String ?? ""
        return Question(bank: bank, index: index, stem: stem, options: options,
                        answer: answer, type: type, explanation: explanation)
    }
}
