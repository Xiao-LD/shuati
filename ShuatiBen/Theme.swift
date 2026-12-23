import SwiftUI
import UIKit

/// 海盐蓝主题。只做这一套配色，深色模式靠动态色自动适配。
enum Theme {
    /// 主色 #2f6fed
    static let accent = Color(red: 47.0 / 255.0, green: 111.0 / 255.0, blue: 237.0 / 255.0)
    static let accentSoft = accent.opacity(0.12)
    /// 选中态文字色：浅色用深海盐蓝、深色提亮，保证浅玻璃上可读（勿用白字）
    static let accentText = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 122.0 / 255.0, green: 168.0 / 255.0, blue: 255.0 / 255.0, alpha: 1)
            : UIColor(red: 31.0 / 255.0, green: 84.0 / 255.0, blue: 196.0 / 255.0, alpha: 1)
    })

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

    static let pageBackground = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 14.0 / 255.0, green: 18.0 / 255.0, blue: 25.0 / 255.0, alpha: 1)
            : UIColor(red: 243.0 / 255.0, green: 246.0 / 255.0, blue: 251.0 / 255.0, alpha: 1)
    })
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
    /// 卡片样式：原生液态玻璃。调用处不要再额外加 padding，否则会双倍留白。
    func cardStyle() -> some View {
        self
            .padding(16)
            .glassEffect(.regular, in: .rect(cornerRadius: Theme.cornerRadius))
    }
}

// MARK: - 原生液态玻璃（iOS 26+ glassEffect / .buttonStyle(.glass)，非自绘仿玻璃）

extension Theme {
    /// 页面纯色底：浅色海盐蓝极浅灰白、深色纯深色，无渐变光晕；玻璃卡片保留。
    static let pageSolid = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 14.0 / 255.0, green: 18.0 / 255.0, blue: 25.0 / 255.0, alpha: 1)
            : UIColor(red: 243.0 / 255.0, green: 246.0 / 255.0, blue: 251.0 / 255.0, alpha: 1)
    })

    static var ambientBackground: some View {
        pageSolid
            .ignoresSafeArea()
    }
}

extension View {
    /// 玻璃卡片（替代旧 cardStyle 的实色底）。
    func glassCard(cornerRadius: CGFloat = Theme.cornerRadius) -> some View {
        self
            .padding(16)
            .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
    }

    /// 可点玻璃面（选项卡片等）：带 interactive 按压形变。
    func glassInteractive(cornerRadius: CGFloat = 14, tint: Color? = nil) -> some View {
        Group {
            if let tint {
                self.glassEffect(.regular.tint(tint).interactive(), in: .rect(cornerRadius: cornerRadius))
            } else {
                self.glassEffect(.regular.interactive(), in: .rect(cornerRadius: cornerRadius))
            }
        }
        .contentShape(.rect(cornerRadius: cornerRadius))
    }
}
