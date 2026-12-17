import Foundation
import Combine

final class Library: ObservableObject {
    @Published var books: [Book] = []
    @Published var progressVersion = 0

    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    init() {
        if ProcessInfo.processInfo.arguments.contains("-demo") { DemoBook.make(in: docs) }
        reload()
    }

    /// 扫描「文件」里 听书 文件夹，找所有带 book.json 的文件夹（最多往下找三层）
    func reload() {
        var found: [Book] = []
        var seen = Set<String>()
        func scan(_ dir: URL, depth: Int) {
            let meta = dir.appendingPathComponent("book.json")
            if let d = try? Data(contentsOf: meta), let m = try? JSONDecoder().decode(BookMeta.self, from: d) {
                if !seen.contains(m.id) {
                    seen.insert(m.id)
                    found.append(Book(folder: dir, meta: m))
                }
                return
            }
            guard depth < 3,
                  let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                                           options: [.skipsHiddenFiles]) else { return }
            for u in items where (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                scan(u, depth: depth + 1)
            }
        }
        scan(docs, depth: 0)
        found.sort { (position($0)?.updated ?? .distantPast) > (position($1)?.updated ?? .distantPast) }
        books = found
    }

    func position(_ b: Book) -> ReadPosition? {
        guard let d = UserDefaults.standard.data(forKey: "pos." + b.id) else { return nil }
        return try? JSONDecoder().decode(ReadPosition.self, from: d)
    }

    func save(_ b: Book, chapter: Int, offset: Int) {
        let p = ReadPosition(chapter: chapter, offset: max(0, offset), updated: Date())
        if let d = try? JSONEncoder().encode(p) {
            UserDefaults.standard.set(d, forKey: "pos." + b.id)
        }
    }

    func delete(_ b: Book) {
        try? FileManager.default.removeItem(at: b.folder)
        UserDefaults.standard.removeObject(forKey: "pos." + b.id)
        reload()
    }

    /// 从「文件」里选一个书的文件夹导入（复制进 app）
    func importFolder(_ url: URL) -> String {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let dest = docs.appendingPathComponent(url.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                // 已经有了：只补新文件
                let items = try FileManager.default.contentsOfDirectory(atPath: url.path)
                var n = 0
                for name in items {
                    let src = url.appendingPathComponent(name)
                    let dst = dest.appendingPathComponent(name)
                    if name == "book.json" || name.hasSuffix(".json") {
                        try? FileManager.default.removeItem(at: dst)
                        try FileManager.default.copyItem(at: src, to: dst)
                    } else if !FileManager.default.fileExists(atPath: dst.path) {
                        try FileManager.default.copyItem(at: src, to: dst); n += 1
                    }
                }
                reload()
                return "已更新，新增 \(n) 个音频"
            } else {
                try FileManager.default.copyItem(at: url, to: dest)
                reload()
                return "导入完成"
            }
        } catch {
            return "导入失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 示例书（只在测试截图时用）

enum DemoBook {
    static let sentences = [
        "战争结束了。",
        "当春日的暖阳照射在这片大地上的时候，所有士兵都收到了这条来自前沿指挥所的消息。",
        "一时间，欢呼声从战壕的各个角落里传出，即使是断了一条腿的伤员脸上也露出了久违的笑容。",
        "此刻，我正坐在前往首都的列车上，看着窗外的田园风景，自那长久以来不断吞噬生命的地狱脱身，已经是三天前的事情了。",
        "“请问，艾琳小姐在哪一节车厢？”",
        "乘务员推开了包厢的大门，她的手里拿着一封盖着火漆的信。",
        "艾琳接过信，仔细看了一眼封口处的花纹，那是母亲常用的图案。",
        "“看来我们要提前回家了。”她轻声说道，把信收进了外套的口袋。",
        "窗外的麦田被风吹出一层一层的波浪，远处的风车慢悠悠地转着。",
        "我忽然意识到，这是我这几年来第一次不用去想明天还能不能活着醒来。",
    ]

    static func make(in docs: URL) {
        let dir = docs.appendingPathComponent("示例书")
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var metas: [[String: Any]] = []
        for ch in 1...3 {
            var paras: [String] = []
            for k in 0..<4 {
                for s in sentences {
                    paras.append(k == 0 ? s : s.replacingOccurrences(of: "。", with: "，这一点直到很久以后我才明白。"))
                }
            }
            let text = paras.joined(separator: "\n")
            var segs: [[Double]] = []
            var t = 0.0
            let ns = text as NSString
            var loc = 0
            for p in paras {
                let r = ns.range(of: p, options: [], range: NSRange(location: loc, length: ns.length - loc))
                let d = Double(p.count) * 0.22
                segs.append([Double(r.location), Double(r.location + r.length), t, t + d])
                t += d + 0.25
                loc = r.location + r.length
            }
            let file = String(format: "%04d", ch)
            let title = "第\(ch)章 " + ["随风而来的讯息", "深宅内的黑色精灵", "非实在青少年"][ch - 1]
            let json: [String: Any] = ["format": 1, "title": title, "text": text, "segs": segs, "audio": true, "dur": t]
            if let d = try? JSONSerialization.data(withJSONObject: json) {
                try? d.write(to: dir.appendingPathComponent(file + ".json"))
            }
            writeSilence(seconds: t, to: dir.appendingPathComponent(file + ".wav"))
            metas.append(["title": title, "file": file, "chars": text.count, "audio": true, "dur": t])
        }
        for ch in 4...30 {
            let file = String(format: "%04d", ch)
            let title = "第\(ch)章 还没配音的章节"
            let text = sentences.joined(separator: "\n")
            let json: [String: Any] = ["format": 1, "title": title, "text": text, "segs": [], "audio": false, "dur": 0]
            if let d = try? JSONSerialization.data(withJSONObject: json) {
                try? d.write(to: dir.appendingPathComponent(file + ".json"))
            }
            metas.append(["title": title, "file": file, "chars": text.count, "audio": false, "dur": 0])
        }
        let book: [String: Any] = ["format": 1, "id": "demo-book", "title": "示例：我的未婚妻是哥特萝莉", "chapters": metas]
        if let d = try? JSONSerialization.data(withJSONObject: book) {
            try? d.write(to: dir.appendingPathComponent("book.json"))
        }
    }

    static func writeSilence(seconds: Double, to url: URL) {
        let rate = 8000
        let n = Int(Double(rate) * seconds)
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 2))
        d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(n * 2))
        d.append(Data(count: n * 2))
        try? d.write(to: url)
    }
}
