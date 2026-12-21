import Foundation
import PDFKit
import ZIPFoundation

/// 题库文件解析：App 自动按扩展名/文件头判断 Excel(.xlsx) 还是文字版 PDF，用户不用选模式。
enum BankImporter {
    enum ImportError: LocalizedError {
        case unsupported(String)
        case unreadable(String)
        case noQuestions
        var errorDescription: String? {
            switch self {
            case .unsupported(let ext): return "不支持的文件类型（.\(ext)），请选择 Excel(.xlsx) 或文字版 PDF 文件。"
            case .unreadable(let why): return "文件读取失败：\(why)"
            case .noQuestions: return "没能从文件里解析出题目，请检查格式（Excel 请按模板列顺序，PDF 需为文字版）。"
            }
        }
    }

    static func parse(url: URL) throws -> [ImportedQuestion] {
        let ext = url.pathExtension.lowercased()
        let head = (try? Data(contentsOf: url).prefix(5)) ?? Data()
        let isPDF = head.starts(with: Array("%PDF".utf8))
        let isZip = head.starts(with: [0x50, 0x4B]) // PK
        let questions: [ImportedQuestion]
        if ext == "pdf" || isPDF {
            questions = try parsePDF(url: url)
        } else if ext == "xlsx" || isZip {
            questions = try parseXLSX(url: url)
        } else {
            throw ImportError.unsupported(ext.isEmpty ? "未知" : ext)
        }
        guard !questions.isEmpty else { throw ImportError.noQuestions }
        return questions
    }

    // MARK: - 通用校验/归一化

    private static func makeQuestion(typeText: String, stem: String, rawOptions: [String],
                                     answerText: String, explanation: String) -> ImportedQuestion? {
        let stem = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty else { return nil }
        let options = rawOptions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let ans = answerText.trimmingCharacters(in: .whitespacesAndNewlines)
        var issue: String?

        let type: QuestionType
        let t = typeText.trimmingCharacters(in: .whitespaces)
        if t.contains("多") { type = .multi }
        else if t.contains("判断") || t.contains("是非") { type = .judge }
        else if t.contains("单") { type = .single }
        else {
            // 题型缺失时按答案推断
            let letters = ans.uppercased().filter { $0 >= "A" && $0 <= "H" }
            if ["对", "错", "正确", "错误", "√", "×"].contains(ans) { type = .judge }
            else if letters.count > 1 { type = .multi }
            else { type = .single }
            if !t.isEmpty { issue = "题型「\(t)」无法识别，已按\(type.label)处理" }
        }

        if type == .judge {
            let truthy = ["对", "正确", "√", "true", "True", "TRUE", "1", "是"]
            let falsy = ["错", "错误", "×", "x", "X", "false", "False", "FALSE", "0", "否"]
            var answer: [String] = []
            if truthy.contains(ans) { answer = ["true"] }
            else if falsy.contains(ans) { answer = ["false"] }
            else { issue = (issue.map { $0 + "；" } ?? "") + "判断题答案「\(ans)」无法识别" }
            return ImportedQuestion(stem: stem, options: [], answer: answer, type: .judge,
                                    explanation: explanation, issue: issue)
        }

        // 选项：去掉尾部空项，中间空项保留位置（答案字母对位）
        var opts = options
        while let last = opts.last, last.isEmpty { opts.removeLast() }
        if opts.count < 2 {
            issue = (issue.map { $0 + "；" } ?? "") + "选项不足 2 个"
        }
        if opts.contains(where: { $0.isEmpty }) {
            issue = (issue.map { $0 + "；" } ?? "") + "有选项为空"
        }
        var letters = Array(Set(ans.uppercased().filter { $0 >= "A" && $0 <= "H" })).sorted()
        if letters.isEmpty {
            issue = (issue.map { $0 + "；" } ?? "") + "答案为空或无法识别"
        }
        let maxLetter = Character(UnicodeScalar(UInt8(64 + max(opts.count, 1))))
        if letters.contains(where: { $0 > maxLetter }) {
            issue = (issue.map { $0 + "；" } ?? "") + "答案字母超出选项范围"
            letters = letters.filter { $0 <= maxLetter }
        }
        if type == .single && letters.count > 1 {
            issue = (issue.map { $0 + "；" } ?? "") + "单选题有多个答案字母"
            letters = [letters[0]]
        }
        return ImportedQuestion(stem: stem, options: opts,
                                answer: letters.map { String($0) }, type: type,
                                explanation: explanation, issue: issue)
    }

    // MARK: - Excel (.xlsx = zip + xml)

    private static func parseXLSX(url: URL) throws -> [ImportedQuestion] {
        guard let archive = Archive(url: url, accessMode: .read) else {
            throw ImportError.unreadable("无法打开 xlsx 压缩包")
        }
        func entryData(_ path: String) -> Data? {
            guard let entry = archive[path] else { return nil }
            var data = Data()
            _ = try? archive.extract(entry) { chunk in data.append(chunk) }
            return data
        }
        // 共享字符串
        var shared: [String] = []
        if let data = entryData("xl/sharedStrings.xml") {
            shared = SharedStringsParser.parse(data)
        }
        // 第一个工作表：优先 xl/worksheets/sheet1.xml，否则取 worksheets 下第一个
        var sheetData = entryData("xl/worksheets/sheet1.xml")
        if sheetData == nil {
            for entry in archive where entry.path.hasPrefix("xl/worksheets/") && entry.path.hasSuffix(".xml") {
                sheetData = entryData(entry.path)
                break
            }
        }
        guard let sheet = sheetData else { throw ImportError.unreadable("xlsx 里找不到工作表") }
        let rows = SheetParser.parse(sheet, sharedStrings: shared)
        guard !rows.isEmpty else { throw ImportError.noQuestions }

        // 识别表头：第一行含「题干」则按列名定位，否则按模板顺序 题型/题干/A/B/C/D/答案/解析
        var col = (type: 0, stem: 1, optStart: 2, answer: 6, expl: 7)
        var startRow = 0
        let header = rows[0]
        if header.contains(where: { $0.contains("题干") || $0.contains("题目") }) {
            startRow = 1
            for (i, h) in header.enumerated() {
                if h.contains("题型") || h.contains("类型") { col.type = i }
                else if h.contains("题干") || h.contains("题目") { col.stem = i }
                else if h.contains("答案") { col.answer = i }
                else if h.contains("解析") || h.contains("说明") { col.expl = i }
                else if h.uppercased().contains("A") && col.optStart == 2 && i > col.stem { col.optStart = i }
            }
        }
        var out: [ImportedQuestion] = []
        for row in rows.dropFirst(startRow) {
            func cell(_ i: Int) -> String { i >= 0 && i < row.count ? row[i] : "" }
            let opts = (0..<6).map { cell(col.optStart + $0) }
            // 选项列与答案列重叠时截断
            let optCount = max(0, min(6, col.answer - col.optStart))
            if let q = makeQuestion(typeText: cell(col.type), stem: cell(col.stem),
                                    rawOptions: Array(opts.prefix(optCount > 0 ? optCount : 4)),
                                    answerText: cell(col.answer), explanation: cell(col.expl)) {
                out.append(q)
            }
        }
        return out
    }

    // MARK: - PDF（文字版）

    private static func parsePDF(url: URL) throws -> [ImportedQuestion] {
        guard let doc = PDFDocument(url: url) else {
            throw ImportError.unreadable("无法打开 PDF")
        }
        var text = ""
        for i in 0..<doc.pageCount {
            if let page = doc.page(at: i), let s = page.string {
                text += s + "\n"
            }
        }
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).count > 20 else {
            throw ImportError.unreadable("PDF 里提取不到文字，可能是扫描版，请换文字版 PDF 或 Excel")
        }
        return parsePDFText(text)
    }

    /// 按「题号. 题干 A. … B. … 答案：X 解析：…」常见排版拆题。
    static func parsePDFText(_ raw: String) -> [ImportedQuestion] {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        // 选项标记前补换行，方便切分（A. / A、/ A．）
        text = text.replacingOccurrences(of: "([A-H])\\s*[.、．]\\s*",
                                         with: "\n$1. ",
                                         options: .regularExpression)
        // 题号切分：行首 数字 + .、．）)
        let pattern = "(?m)^\\s*(\\d{1,4})\\s*[.、．）)]\\s*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }

        var out: [ImportedQuestion] = []
        for (idx, m) in matches.enumerated() {
            let start = m.range.location + m.range.length
            let end = idx + 1 < matches.count ? matches[idx + 1].range.location : ns.length
            guard end > start else { continue }
            let chunk = ns.substring(with: NSRange(location: start, length: end - start))
            if let q = parsePDFChunk(chunk) { out.append(q) }
        }
        return out
    }

    private static func parsePDFChunk(_ chunk: String) -> ImportedQuestion? {
        var body = chunk
        var explanation = ""
        var answerText = ""
        var typeText = ""

        // 解析
        if let r = body.range(of: "解析\\s*[:：]", options: .regularExpression) {
            explanation = String(body[r.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            body = String(body[..<r.lowerBound])
        }
        // 答案
        if let r = body.range(of: "(参考答案|正确答案|答案)\\s*[:：]?\\s*([A-Ha-h对错正确错误√×]+)",
                              options: .regularExpression) {
            let seg = String(body[r])
            if let colon = seg.lastIndex(where: { $0 == "：" || $0 == ":" }) {
                answerText = String(seg[seg.index(after: colon)...])
            } else {
                answerText = seg.replacingOccurrences(of: "参考答案|正确答案|答案", with: "",
                                                      options: .regularExpression)
            }
            answerText = answerText.trimmingCharacters(in: .whitespaces)
            body = body.replacingCharacters(in: r, with: " ")
        }
        // 题型标记（单选题/多选题/判断题）
        for (mark, label) in [("多选题", "多选"), ("单选题", "单选"), ("判断题", "判断")] {
            if body.contains(mark) { typeText = label; break }
        }
        // 选项切分
        let optPattern = "(?m)^([A-H])\\.\\s*"
        guard let optRegex = try? NSRegularExpression(pattern: optPattern) else { return nil }
        let ns = body as NSString
        let optMatches = optRegex.matches(in: body, range: NSRange(location: 0, length: ns.length))
        var stem = body
        var options: [String] = []
        if let first = optMatches.first {
            stem = ns.substring(to: first.range.location)
            for (i, m) in optMatches.enumerated() {
                let s = m.range.location + m.range.length
                let e = i + 1 < optMatches.count ? optMatches[i + 1].range.location : ns.length
                let opt = ns.substring(with: NSRange(location: s, length: max(0, e - s)))
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespaces)
                options.append(opt)
            }
        }
        stem = stem.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        // 判断题常无选项：答案对/错即可
        if options.isEmpty && typeText.isEmpty && ["对", "错", "正确", "错误"].contains(answerText) {
            typeText = "判断"
        }
        return makeQuestion(typeText: typeText, stem: stem, rawOptions: options,
                            answerText: answerText, explanation: explanation)
    }
}

// MARK: - xlsx XML 解析（XMLParser）

private final class SharedStringsParser: NSObject, XMLParserDelegate {
    private var strings: [String] = []
    private var current: String?
    private var inText = false

    static func parse(_ data: Data) -> [String] {
        let p = SharedStringsParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.strings
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        if elementName == "si" { current = "" }
        if elementName == "t" { inText = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { current? += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "t" { inText = false }
        if elementName == "si" {
            strings.append(current ?? "")
            current = nil
        }
    }
}

private final class SheetParser: NSObject, XMLParserDelegate {
    private let shared: [String]
    private var rows: [[String]] = []
    private var currentRow: [Int: String] = [:]
    private var cellCol = -1
    private var cellType = ""
    private var cellValue = ""
    private var inValue = false
    private var inInlineText = false

    init(shared: [String]) { self.shared = shared }

    static func parse(_ data: Data, sharedStrings: [String]) -> [[String]] {
        let p = SheetParser(shared: sharedStrings)
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.rows
    }

    /// "B3" -> 列下标 1
    private func columnIndex(_ ref: String) -> Int {
        var col = 0
        for ch in ref {
            if ch >= "A" && ch <= "Z" {
                col = col * 26 + Int(ch.unicodeScalars.first!.value - 64)
            } else { break }
        }
        return col - 1
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        switch elementName {
        case "row":
            currentRow = [:]
        case "c":
            cellCol = columnIndex(attributeDict["r"] ?? "")
            cellType = attributeDict["t"] ?? ""
            cellValue = ""
        case "v":
            inValue = true
        case "t":
            inInlineText = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue || inInlineText { cellValue += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "v":
            inValue = false
        case "t":
            inInlineText = false
        case "c":
            guard cellCol >= 0 else { return }
            var value = cellValue
            if cellType == "s", let idx = Int(cellValue), idx >= 0, idx < shared.count {
                value = shared[idx]
            }
            currentRow[cellCol] = value
        case "row":
            let maxCol = currentRow.keys.max() ?? -1
            rows.append((0...max(0, maxCol)).map { currentRow[$0] ?? "" })
        default:
            break
        }
    }
}
