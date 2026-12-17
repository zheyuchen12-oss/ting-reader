import SwiftUI

// MARK: - 目录

struct TOCView: View {
    @ObservedObject var model: ReaderModel
    let openSearch: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reversed = false

    var body: some View {
        let chapters = Array(model.book.chapters.enumerated())
        let list = reversed ? Array(chapters.reversed()) : chapters
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(uiImage: model.book.cover).resizable().aspectRatio(3 / 4, contentMode: .fit).frame(height: 70)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                Text(model.book.title).font(.system(size: 19, weight: .semibold)).lineLimit(2)
                Spacer()
                Button(action: openSearch) {
                    Label("搜全文", systemImage: "magnifyingglass").font(.system(size: 14))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 14)
            HStack {
                Text("共\(model.book.chapters.count)章").font(.system(size: 15, weight: .medium))
                Spacer()
                Button(reversed ? "正序" : "倒序") { reversed.toggle() }.font(.system(size: 15)).foregroundStyle(.primary)
            }
            .padding(.horizontal, 20).padding(.bottom, 6)
            ScrollViewReader { proxy in
                List {
                    ForEach(list, id: \.offset) { i, c in
                        Button {
                            model.goChapter(i)
                            dismiss()
                        } label: { row(i, c) }
                        .id(i)
                        .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .onAppear { DispatchQueue.main.async { proxy.scrollTo(model.chapter, anchor: .center) } }
            }
        }
        .background(Color(uiColor: model.settings.theme.panel))
    }

    private func row(_ i: Int, _ c: ChapterMeta) -> some View {
        let isCur = i == model.chapter
        let read = i < model.chapter
        let accent = Color(uiColor: model.settings.theme.accent)
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if isCur { Image(systemName: "scope").font(.system(size: 14)).foregroundStyle(accent) }
                    Text(c.title).font(.system(size: 17)).lineLimit(1)
                        .foregroundStyle(isCur ? accent : (read ? Color.secondary : Color.primary))
                }
                HStack(spacing: 8) {
                    Text("\(c.chars)字")
                    if !c.audio { Text("未配音").padding(.horizontal, 5).padding(.vertical, 1).background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08))) }
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            if isCur { Text("读到第\(model.page + 1)页").font(.system(size: 13)).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

// MARK: - 全文搜索

struct SearchHit: Identifiable {
    let id: Int
    let chapter: Int
    let range: NSRange
    let snippet: AttributedString
}

final class SearchModel: ObservableObject {
    @Published var hits: [SearchHit] = []
    @Published var running = false
    @Published var done = false
    private var token = 0

    func run(book: Book, query: String, accent: Color) {
        let q = query.trimmingCharacters(in: .whitespaces)
        token += 1
        let t = token
        hits = []
        done = false
        guard !q.isEmpty else { return }
        running = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var batch: [SearchHit] = []
            var n = 0
            for i in 0..<book.chapters.count {
                if self?.token != t { return }
                guard let d = book.chapter(i) else { continue }
                let ns = d.text as NSString
                var loc = 0
                while loc < ns.length {
                    let r = ns.range(of: q, options: [.caseInsensitive], range: NSRange(location: loc, length: ns.length - loc))
                    if r.location == NSNotFound { break }
                    batch.append(SearchHit(id: n, chapter: i, range: r, snippet: SearchModel.snippet(ns, r, accent)))
                    n += 1
                    loc = r.location + max(r.length, 1)
                    if n >= 3000 { break }
                }
                if batch.count >= 40 || i == book.chapters.count - 1 || n >= 3000 {
                    let b = batch
                    batch = []
                    DispatchQueue.main.async { if self?.token == t { self?.hits.append(contentsOf: b) } }
                }
                if n >= 3000 { break }
            }
            if !batch.isEmpty {
                let b = batch
                DispatchQueue.main.async { if self?.token == t { self?.hits.append(contentsOf: b) } }
            }
            DispatchQueue.main.async { if self?.token == t { self?.running = false; self?.done = true } }
        }
    }

    static func snippet(_ ns: NSString, _ r: NSRange, _ accent: Color) -> AttributedString {
        let para = ns.paragraphRange(for: r)
        var start = max(para.location, r.location - 22)
        var end = min(NSMaxRange(para), NSMaxRange(r) + 40)
        // 尽量从一句话开头开始
        let head = ns.substring(with: NSRange(location: start, length: r.location - start))
        if let k = head.lastIndex(where: { "。！？；…".contains($0) }) {
            start += head.distance(from: head.startIndex, to: k) + 1
        }
        end = max(end, NSMaxRange(r))
        let pre = start > para.location ? "…" : ""
        let before = ns.substring(with: NSRange(location: start, length: r.location - start))
        let match = ns.substring(with: r)
        let after = ns.substring(with: NSRange(location: NSMaxRange(r), length: end - NSMaxRange(r))).trimmingCharacters(in: .newlines)
        var a = AttributedString(pre + before)
        var m = AttributedString(match)
        m.foregroundColor = accent
        a.append(m)
        a.append(AttributedString(after + (end < NSMaxRange(para) - 1 ? "…" : "")))
        return a
    }
}

struct SearchView: View {
    @ObservedObject var model: ReaderModel
    @StateObject private var search = SearchModel()
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let accent = Color(uiColor: model.settings.theme.accent)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { dismiss() } label: { Image(systemName: "chevron.left").font(.system(size: 20)) }
                    .foregroundStyle(.primary)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜全文，比如人名", text: $query)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit { search.run(book: model.book, query: query, accent: accent) }
                    if !query.isEmpty {
                        Button { query = ""; search.hits = [] } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.07)))
                Button("搜索") { focused = false; search.run(book: model.book, query: query, accent: accent) }
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(accent)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)

            HStack {
                if search.running { ProgressView().scaleEffect(0.8) }
                if search.done || search.running {
                    Text("按章节顺序 · 找到 \(search.hits.count) 处\(search.hits.count >= 3000 ? "（只显示前3000处）" : "")")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20).padding(.bottom, 4)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(search.hits.enumerated()), id: \.element.id) { idx, h in
                        if idx == 0 || search.hits[idx - 1].chapter != h.chapter {
                            Text(model.book.chapters[h.chapter].title)
                                .font(.system(size: 13)).foregroundStyle(.secondary)
                                .padding(.top, idx == 0 ? 4 : 14)
                        }
                        Button {
                            model.go(chapter: h.chapter, offset: h.range.location, flash: h.range)
                            if model.isListeningHere && model.audio.isPlaying { model.following = false }
                            dismiss()
                        } label: {
                            Text(h.snippet)
                                .font(.system(size: 16))
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14).padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                        }
                        .foregroundStyle(.primary)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 30)
            }
        }
        .background(Color(uiColor: model.settings.theme.panel))
        .onAppear {
            if Shot.value == "search" { query = "艾琳"; search.run(book: model.book, query: query, accent: accent) }
            else { focused = true }
        }
    }
}

// MARK: - 设置面板（字号、颜色、间距）

struct SettingsPanel: View {
    @ObservedObject var settings: ReaderSettings
    let fg: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            row("字号") {
                stepButton("textformat.size.smaller") { settings.fontSize = max(14, settings.fontSize - 1) }
                Text("\(Int(settings.fontSize))").font(.system(size: 16)).frame(width: 40).monospacedDigit()
                stepButton("textformat.size.larger") { settings.fontSize = min(34, settings.fontSize + 1) }
            }
            row("颜色") {
                HStack(spacing: 9) {
                    ForEach(0..<Theme.all.count, id: \.self) { i in
                        let t = Theme.all[i]
                        Circle().fill(Color(uiColor: t.bg))
                            .overlay(Circle().stroke(settings.themeIndex == i ? Color(uiColor: t.accent) : Color.gray.opacity(0.35),
                                                     lineWidth: settings.themeIndex == i ? 2.5 : 1))
                            .frame(width: 32, height: 32)
                            .onTapGesture {
                                settings.themeIndex = i
                                if !t.dark { settings.lastDayTheme = i }
                            }
                    }
                }
            }
            row("行距") {
                stepButton("minus") { settings.lineMul = max(1.2, (settings.lineMul - 0.1) * 100 / 100) }
                Text(String(format: "%.1f", settings.lineMul)).frame(width: 40).monospacedDigit()
                stepButton("plus") { settings.lineMul = min(2.6, settings.lineMul + 0.1) }
            }
            row("段距") {
                stepButton("minus") { settings.paraSpacing = max(0, settings.paraSpacing - 2) }
                Text("\(Int(settings.paraSpacing))").frame(width: 40).monospacedDigit()
                stepButton("plus") { settings.paraSpacing = min(40, settings.paraSpacing + 2) }
            }
            row("边距") {
                stepButton("minus") { settings.margin = max(10, settings.margin - 2) }
                Text("\(Int(settings.margin))").frame(width: 40).monospacedDigit()
                stepButton("plus") { settings.margin = min(48, settings.margin + 2) }
            }
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 14)).frame(width: 36, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func stepButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16))
                .frame(width: 58, height: 34)
                .background(Capsule().fill(fg.opacity(0.08)))
        }
    }
}

// MARK: - 倍速

struct SpeedSheet: View {
    @ObservedObject var audio: AudioController
    private let presets: [Double] = [0.8, 1.0, 1.2, 1.5, 1.8, 2.0, 2.5, 3.0]

    var body: some View {
        VStack(spacing: 20) {
            Text("倍速").font(.headline).padding(.top, 20)
            HStack(spacing: 24) {
                Button { audio.setRate(audio.rate - 0.1) } label: { Image(systemName: "minus.circle").font(.system(size: 30)) }
                Text(String(format: "%.1fx", audio.rate)).font(.system(size: 34, weight: .semibold)).monospacedDigit().frame(width: 110)
                Button { audio.setRate(audio.rate + 0.1) } label: { Image(systemName: "plus.circle").font(.system(size: 30)) }
            }
            Slider(value: Binding(get: { audio.rate }, set: { audio.setRate($0) }), in: 0.5...3.0, step: 0.1)
                .padding(.horizontal, 24)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(presets, id: \.self) { p in
                        Button(String(format: "%.1f", p)) { audio.setRate(p) }
                            .font(.system(size: 15, weight: .medium))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Capsule().fill(abs(audio.rate - p) < 0.01 ? Color.orange.opacity(0.25) : Color.primary.opacity(0.07)))
                            .foregroundStyle(.primary)
                    }
                }
                .padding(.horizontal, 20)
            }
            Spacer()
        }
    }
}

// MARK: - 定时关闭

struct SleepSheet: View {
    @ObservedObject var audio: AudioController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("定时关闭").font(.headline).padding(20)
            if let r = audio.sleepRemaining {
                Text("还剩 \(Int(r) / 60) 分 \(Int(r) % 60) 秒").foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 8)
            } else if audio.sleepAtChapterEnd {
                Text("这一章播完就停").foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 8)
            }
            option("不开启") { audio.cancelSleep(); audio.sleepAtChapterEnd = false }
            option("播完这一章") { audio.cancelSleep(); audio.sleepAtChapterEnd = true }
            ForEach([15, 30, 45, 60, 90], id: \.self) { m in
                option("\(m) 分钟") { audio.sleepAtChapterEnd = false; audio.setSleep(minutes: Double(m)) }
            }
            Spacer()
        }
    }

    private func option(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button { a(); dismiss() } label: {
            Text(t).font(.system(size: 17)).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 11)
        }
        .foregroundStyle(.primary)
    }
}
