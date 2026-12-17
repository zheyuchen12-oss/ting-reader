import Foundation
import UIKit

// MARK: - 书的数据格式（由电脑上的 导出到app.bat 生成）

struct ChapterMeta: Codable, Identifiable {
    var id: String { file }
    let title: String
    let file: String
    let chars: Int
    let audio: Bool
    let dur: Double
}

struct BookMeta: Codable {
    let format: Int?
    let id: String
    let title: String
    let chapters: [ChapterMeta]
}

/// 一句台词：在正文里的 [start, end)（UTF-16 下标）和在音频里的时间
struct Seg {
    let start: Int
    let end: Int
    let t0: Double
    let t1: Double
}

struct ChapterData {
    let title: String
    let text: String
    let segs: [Seg]
    let audio: Bool
    let dur: Double

    /// 时间 t 落在哪一句（没有就返回 nil）
    func segIndex(at t: Double, hint: Int? = nil) -> Int? {
        if segs.isEmpty { return nil }
        if let h = hint, h >= 0, h < segs.count {
            if segs[h].t0 <= t && t < segs[h].t1 + 0.26 { return h }
            if h + 1 < segs.count, segs[h + 1].t0 <= t && t < segs[h + 1].t1 + 0.26 { return h + 1 }
        }
        var lo = 0, hi = segs.count - 1, ans: Int? = nil
        while lo <= hi {
            let mid = (lo + hi) / 2
            if segs[mid].t0 <= t { ans = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return ans
    }

    /// 从正文位置 offset 开始听，应该从哪一句开始
    func segIndex(forOffset offset: Int) -> Int? {
        if segs.isEmpty { return nil }
        for (i, s) in segs.enumerated() where s.end > offset { return i }
        return segs.count - 1
    }
}

private struct ChapterJSON: Codable {
    let title: String
    let text: String
    let segs: [[Double]]
    let audio: Bool?
    let dur: Double?
}

final class Book: Identifiable {
    let id: String
    let folder: URL
    let meta: BookMeta
    var title: String { meta.title }
    var chapters: [ChapterMeta] { meta.chapters }
    let cover: UIImage

    private var cache: [Int: ChapterData] = [:]
    private let lock = NSLock()

    init(folder: URL, meta: BookMeta) {
        self.folder = folder
        self.meta = meta
        self.id = meta.id
        self.cover = CoverArt.make(title: meta.title, size: CGSize(width: 300, height: 400))
    }

    func chapter(_ i: Int) -> ChapterData? {
        guard i >= 0, i < chapters.count else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let c = cache[i] { return c }
        let url = folder.appendingPathComponent(chapters[i].file + ".json")
        guard let data = try? Data(contentsOf: url),
              let j = try? JSONDecoder().decode(ChapterJSON.self, from: data) else { return nil }
        let segs = j.segs.compactMap { a -> Seg? in
            a.count >= 4 ? Seg(start: Int(a[0]), end: Int(a[1]), t0: a[2], t1: a[3]) : nil
        }
        let c = ChapterData(title: j.title, text: j.text, segs: segs, audio: j.audio ?? !segs.isEmpty, dur: j.dur ?? 0)
        cache[i] = c
        return c
    }

    func audioURL(_ i: Int) -> URL? {
        guard i >= 0, i < chapters.count else { return nil }
        for ext in ["m4a", "mp3", "wav"] {
            let u = folder.appendingPathComponent(chapters[i].file + "." + ext)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    func hasAudio(_ i: Int) -> Bool {
        guard i >= 0, i < chapters.count else { return false }
        return chapters[i].audio && audioURL(i) != nil
    }
}

struct ReadPosition: Codable {
    var chapter: Int
    var offset: Int
    var updated: Date
}

// MARK: - 封面（没有封面图就用书名画一个）

enum CoverArt {
    static func colors(for title: String) -> (UIColor, UIColor) {
        var h: UInt64 = 1469598103934665603
        for u in title.unicodeScalars { h = (h ^ UInt64(u.value)) &* 1099511628211 }
        let hue = CGFloat(h % 360) / 360
        let c1 = UIColor(hue: hue, saturation: 0.55, brightness: 0.55, alpha: 1)
        let c2 = UIColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: 0.28, alpha: 1)
        return (c1, c2)
    }

    static func make(title: String, size: CGSize) -> UIImage {
        let (c1, c2) = colors(for: title)
        let r = UIGraphicsImageRenderer(size: size)
        return r.image { ctx in
            let cg = ctx.cgContext
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [c1.cgColor, c2.cgColor] as CFArray, locations: [0, 1])!
            cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            UIColor(white: 1, alpha: 0.12).setFill()
            UIBezierPath(rect: CGRect(x: size.width * 0.08, y: 0, width: 3, height: size.height)).fill()
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineBreakMode = .byCharWrapping
            let font = UIFont.systemFont(ofSize: size.width * 0.12, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white, .paragraphStyle: para]
            let box = CGRect(x: size.width * 0.14, y: size.height * 0.16, width: size.width * 0.74, height: size.height * 0.68)
            (title as NSString).draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs, context: nil)
        }
    }
}
