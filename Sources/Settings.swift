import UIKit
import SwiftUI
import Combine

struct Theme {
    let name: String
    let bg: UIColor
    let text: UIColor
    let sub: UIColor
    let dark: Bool

    var highlight: UIColor { dark ? UIColor(red: 0.55, green: 0.30, blue: 0.16, alpha: 0.40) : UIColor(red: 0.95, green: 0.62, blue: 0.30, alpha: 0.30) }
    var flash: UIColor { dark ? UIColor(red: 0.75, green: 0.62, blue: 0.20, alpha: 0.55) : UIColor(red: 1.0, green: 0.85, blue: 0.25, alpha: 0.55) }
    var panel: UIColor { dark ? UIColor(white: 0.13, alpha: 1) : bg.blend(with: .black, 0.04) }
    var accent: UIColor { UIColor(red: 0.85, green: 0.52, blue: 0.16, alpha: 1) }

    static func hex(_ v: UInt32) -> UIColor {
        UIColor(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    static let all: [Theme] = [
        Theme(name: "白", bg: hex(0xF6F6F4), text: hex(0x222222), sub: hex(0x9A9A9A), dark: false),
        Theme(name: "米黄", bg: hex(0xE8E2D0), text: hex(0x262420), sub: hex(0x8E897C), dark: false),
        Theme(name: "浅绿", bg: hex(0xDCE9D6), text: hex(0x24301F), sub: hex(0x879785), dark: false),
        Theme(name: "浅蓝", bg: hex(0xD7E3EE), text: hex(0x212B35), sub: hex(0x8494A3), dark: false),
        Theme(name: "黑", bg: hex(0x000000), text: hex(0x8C8C8C), sub: hex(0x4E4E4E), dark: true),
        Theme(name: "深灰", bg: hex(0x1C1C1C), text: hex(0x9E9E9E), sub: hex(0x5E5E5E), dark: true),
        Theme(name: "灰", bg: hex(0x3A3A3C), text: hex(0xC2C2C2), sub: hex(0x808084), dark: true),
    ]
}

extension UIColor {
    func blend(with c: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        c.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1)
    }
}

/// 排版参数（改了就要重新分页）
struct LayoutStyle: Hashable {
    var fontSize: CGFloat
    var lineMul: CGFloat
    var paraSpacing: CGFloat
    var margin: CGFloat
    var pageSize: CGSize

    func hash(into h: inout Hasher) {
        h.combine(fontSize); h.combine(lineMul); h.combine(paraSpacing); h.combine(margin)
        h.combine(pageSize.width); h.combine(pageSize.height)
    }
}

final class ReaderSettings: ObservableObject {
    private let ud = UserDefaults.standard

    @Published var fontSize: Double { didSet { ud.set(fontSize, forKey: "fontSize"); styleVersion += 1 } }
    @Published var lineMul: Double { didSet { ud.set(lineMul, forKey: "lineMul"); styleVersion += 1 } }
    @Published var paraSpacing: Double { didSet { ud.set(paraSpacing, forKey: "paraSpacing"); styleVersion += 1 } }
    @Published var margin: Double { didSet { ud.set(margin, forKey: "margin"); styleVersion += 1 } }
    @Published var themeIndex: Int { didSet { ud.set(themeIndex, forKey: "themeIndex") } }
    @Published var lastDayTheme: Int { didSet { ud.set(lastDayTheme, forKey: "lastDayTheme") } }
    @Published var speed: Double { didSet { ud.set(speed, forKey: "speed") } }
    @Published var styleVersion = 0

    init() {
        fontSize = ud.object(forKey: "fontSize") as? Double ?? 21
        lineMul = ud.object(forKey: "lineMul") as? Double ?? 1.75
        paraSpacing = ud.object(forKey: "paraSpacing") as? Double ?? 14
        margin = ud.object(forKey: "margin") as? Double ?? 24
        themeIndex = ud.object(forKey: "themeIndex") as? Int ?? 5
        lastDayTheme = ud.object(forKey: "lastDayTheme") as? Int ?? 1
        speed = ud.object(forKey: "speed") as? Double ?? 1.0
    }

    var theme: Theme { Theme.all[min(max(themeIndex, 0), Theme.all.count - 1)] }

    func toggleNight() {
        if theme.dark {
            themeIndex = lastDayTheme
        } else {
            lastDayTheme = themeIndex
            themeIndex = 5
        }
    }

    func style(pageSize: CGSize) -> LayoutStyle {
        LayoutStyle(fontSize: CGFloat(fontSize), lineMul: CGFloat(lineMul), paraSpacing: CGFloat(paraSpacing),
                    margin: CGFloat(margin), pageSize: pageSize)
    }
}
