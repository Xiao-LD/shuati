import SwiftUI
import UIKit

/// 海盐蓝主题。只做这一套配色，深色模式靠动态色自动适配。
enum Theme {
    /// 主色 #2f6fed
    static let accent = Color(red: 47.0 / 255.0, green: 111.0 / 255.0, blue: 237.0 / 255.0)
    static let accentSoft = accent.opacity(0.12)

    /// 答对绿 #1f9d55，深色下提亮保证对比度
    static let green = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 61.0 / 255.0, green: 220.0 / 255.0, blue: 132.0 / 255.0, alpha: 1)
            : UIColor(red: 31.0 / 255.0, green: 157.0 / 255.0, blue: 85.0 / 255.0, alpha: 1)
    })
    static let greenSoft = green.opacity(0.13)

    /// 答错红 #d93b3b，深色下提亮保证对比度
    static let red = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 255.0 / 255.0, green: 107.0 / 255.0, blue: 107.0 / 255.0, alpha: 1)
            : UIColor(red: 217.0 / 255.0, green: 59.0 / 255.0, blue: 59.0 / 255.0, alpha: 1)
    })
    static let redSoft = red.opacity(0.12)

    /// 跳过/提醒的橙色
    static let orange = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 255.0 / 255.0, green: 169.0 / 255.0, blue: 64.0 / 255.0, alpha: 1)
            : UIColor(red: 232.0 / 255.0, green: 128.0 / 255.0, blue: 0.0, alpha: 1)
    })
    static let orangeSoft = orange.opacity(0.13)

    static let pageBackground = Color(uiColor: .systemGroupedBackground)
    static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
    static let textPrimary = Color(uiColor: .label)
    static let textSecondary = Color(uiColor: .secondaryLabel)
    static let separator = Color(uiColor: .separator)

    static let cornerRadius: CGFloat = 16

    /// 选项序号转字母：0→A，1→B……
    static func letter(_ index: Int) -> String {
        let letters = ["A", "B", "C", "D", "E", "F", "G", "H"]
        guard index >= 0, index < letters.count else { return String(index + 1) }
        return letters[index]
    }

    /// 字母转原始选项下标：A→0，B→1……
    static func letterIndex(_ letter: String) -> Int? {
        guard letter.count == 1, let scalar = letter.unicodeScalars.first else { return nil }
        let value = Int(scalar.value) - 65
        return value >= 0 && value < 26 ? value : nil
    }
}

extension View {
    /// 卡片样式：内边距 16、圆角、卡片底色、细边框、轻阴影。
    /// 调用处不要再额外加 padding，否则会双倍留白。
    func cardStyle() -> some View {
        self
            .padding(16)
            .background(Theme.cardBackground)
            .cornerRadius(Theme.cornerRadius)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius)
                    .stroke(Theme.separator.opacity(0.5), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 2)
    }
}
