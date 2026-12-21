import Foundation

/// 一道待导入/已导入的题目（与内置题库 JSON 行格式互转）。
struct ImportedQuestion: Identifiable {
    let id = UUID()
    var stem: String
    var options: [String]
    /// 单选 ["B"]，多选 ["A","C"]，判断 ["true"]/["false"]。
    var answer: [String]
    var type: QuestionType
    var explanation: String
    /// 解析问题说明；nil 表示干净。非 nil 时在预览页单独列出由用户决定保留/丢弃。
    var issue: String?

    /// 转成内置题库的行格式 [题干, [选项], 答案, 类型码, 解析]。
    var row: [Any] {
        let code: String
        let ans: Any
        switch type {
        case .single: code = "s"; ans = answer.first ?? ""
        case .multi: code = "m"; ans = answer.joined()
        case .judge: code = "j"; ans = (answer.first == "true") ? 1 : 0
        }
        return [stem, options, ans, code, explanation]
    }
}

struct ImportedBankMeta: Codable, Identifiable {
    var id: String          // imp-xxxxxxxx
    var name: String
    var count: Int
    var createdAt: Double   // 毫秒
    var bankID: BankID { BankID(rawValue: id) }
}

/// 导入题库的本地存储：Documents/ImportedBanks/index.json + 每本一个 <id>.json（行格式）。
/// 不进云同步（文件只在本机）；其进度键也在 AppStore 里排除同步，避免被云端覆盖删除。
enum ImportedBankStore {
    private static var dir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let d = docs.appendingPathComponent("ImportedBanks", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static var indexURL: URL { dir.appendingPathComponent("index.json") }

    static func metas() -> [ImportedBankMeta] {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([ImportedBankMeta].self, from: data) else { return [] }
        return list
    }

    static func name(for id: BankID) -> String? {
        metas().first(where: { $0.id == id.rawValue })?.name
    }

    private static func saveMetas(_ list: [ImportedBankMeta]) {
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    static func loadBanks() -> [Bank] {
        metas().map { meta in
            let url = dir.appendingPathComponent(meta.id + ".json")
            guard let data = try? Data(contentsOf: url),
                  let raw = try? JSONSerialization.jsonObject(with: data),
                  let rows = raw as? [Any] else {
                return Bank(id: meta.bankID, questions: [])
            }
            let questions = rows.enumerated().map { BankStore.parse(row: $0.element, bank: meta.bankID, index: $0.offset) }
            return Bank(id: meta.bankID, questions: questions)
        }
    }

    @discardableResult
    static func add(name: String, questions: [ImportedQuestion]) -> ImportedBankMeta? {
        let id = "imp-" + String(UUID().uuidString.prefix(8)).lowercased()
        let rows = questions.map { $0.row }
        guard let data = try? JSONSerialization.data(withJSONObject: rows) else { return nil }
        do {
            try data.write(to: dir.appendingPathComponent(id + ".json"), options: .atomic)
        } catch { return nil }
        let meta = ImportedBankMeta(id: id, name: name, count: questions.count,
                                    createdAt: Date().timeIntervalSince1970 * 1000)
        var list = metas()
        list.append(meta)
        saveMetas(list)
        BankStore.reloadImported()
        return meta
    }

    static func rename(_ id: BankID, to name: String) {
        var list = metas()
        guard let i = list.firstIndex(where: { $0.id == id.rawValue }) else { return }
        list[i].name = name
        saveMetas(list)
        BankStore.reloadImported()
    }

    static func delete(_ id: BankID) {
        saveMetas(metas().filter { $0.id != id.rawValue })
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(id.rawValue + ".json"))
        BankStore.reloadImported()
    }
}
