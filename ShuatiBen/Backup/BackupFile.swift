import Foundation
import SwiftUI
import UIKit

/// 备份文件格式（iOS / 安卓统一，两端互通）：
/// { "app": "shuati-ben-backup", "version": 1, "exportedAt": <毫秒时间戳>,
///   "platform": "ios", "data": { "qb.progress.biandian-mid": "<JSON字符串>", ... } }
/// data 即 AppStore.exportSyncData() 的键值表（不含 qb.cloudSync 与导入题库键，
/// 所以导入题库本身不进备份）。导入校验通过后由 AppStore.restoreBackup 覆盖恢复。
enum BackupFile {
    static let appID = "shuati-ben-backup"
    static let currentVersion = 1

    /// 生成备份 JSON 并写入临时目录，返回文件 URL 供系统分享面板导出。
    /// 文件名：刷题本备份-yyyyMMdd.json
    @MainActor
    static func writeExportFile(store: AppStore) throws -> URL {
        let now = Date()
        let payload: [String: Any] = [
            "app": appID,
            "version": currentVersion,
            "exportedAt": Int64(now.timeIntervalSince1970 * 1000),
            "platform": "ios",
            "data": store.exportSyncData(),
        ]
        let json = try JSONSerialization.data(
            withJSONObject: payload,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(fileName(for: now))
        try json.write(to: url, options: .atomic)
        return url
    }

    static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        return "刷题本备份-\(formatter.string(from: date)).json"
    }

    /// 解析并校验备份文件。校验：app 字段、version <= 当前版本、
    /// data 为字符串字典且含至少一个 qb. 键。不通过抛 BackupError，不动本机记录。
    @MainActor
    static func parse(_ raw: Data) throws -> PendingBackup {
        guard let object = try? JSONSerialization.jsonObject(with: raw),
              let root = object as? [String: Any] else {
            throw BackupError(message: "文件内容不是有效的 JSON，无法导入。")
        }
        guard root["app"] as? String == appID else {
            throw BackupError(message: "这不是刷题本的备份文件，请选择「刷题本备份-日期.json」。")
        }
        guard let version = (root["version"] as? NSNumber)?.doubleValue else {
            throw BackupError(message: "备份文件缺少版本信息，无法导入。")
        }
        guard version <= Double(currentVersion) else {
            throw BackupError(message: "备份文件版本较新，请升级 App 后再导入。")
        }
        guard let rawData = root["data"] as? [String: Any] else {
            throw BackupError(message: "备份文件缺少记录数据，无法导入。")
        }
        var data: [String: String] = [:]
        for (key, value) in rawData {
            guard let text = value as? String else {
                throw BackupError(message: "备份文件格式不正确（\(key) 不是文本），无法导入。")
            }
            data[key] = text
        }
        guard data.keys.contains(where: { $0.hasPrefix("qb.") }) else {
            throw BackupError(message: "备份文件里没有刷题记录，无法导入。")
        }
        let exportedAtMs = (root["exportedAt"] as? NSNumber)?.doubleValue ?? 0
        return PendingBackup(
            exportedAt: exportedAtMs > 0 ? Date(timeIntervalSince1970: exportedAtMs / 1000) : nil,
            platform: root["platform"] as? String ?? "",
            data: data,
            summary: SyncEngine.summarize(data)
        )
    }

    /// 备份日期展示文案，如「2026年12月23日 14:51」；无日期时返回「未知」。
    static func dateText(_ date: Date?) -> String {
        guard let date else { return "未知" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }

    /// 导出平台展示文案（ios → iOS，android → 安卓）。
    static func platformText(_ platform: String) -> String {
        switch platform {
        case "ios": return "iOS"
        case "android": return "安卓"
        case "": return "未知设备"
        default: return platform
        }
    }
}

/// 已通过校验、等待用户确认覆盖的备份。
struct PendingBackup: Identifiable {
    let id = UUID()
    var exportedAt: Date?
    var platform: String
    var data: [String: String]
    /// 摘要：已答 = 各 qb.progress.* 的 records 总数（含跳过），
    /// 错题 = 各 qb.wrongbook.* 的 items 数，考试 = qb.exam.history 数组长度。
    /// 与云同步诊断共用 SyncEngine.summarize，口径一致。
    var summary: SyncSummary
}

struct BackupError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// 系统分享面板包装（导出备份文件到「文件」/微信等）。
struct ActivityShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ viewController: UIActivityViewController, context: Context) {}
}
