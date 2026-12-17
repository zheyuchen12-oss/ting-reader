import SwiftUI

/// 听书播放页：上面滚动的正文（当前句高亮），下面进度和按钮
struct PlayerScreen: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var audio: AudioController
    @ObservedObject var settings: ReaderSettings
    let close: () -> Void
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var showSpeed = false
    @State private var showSleep = false
    @State private var showTOC = false

    private var bgColors: (Color, Color) {
        let (a, b) = CoverArt.colors(for: model.book.title)
        return (Color(uiColor: a.blend(with: .black, 0.35)), Color(uiColor: b.blend(with: .black, 0.2)))
    }

    var body: some View {
        let (c1, c2) = bgColors
        ZStack {
            LinearGradient(colors: [c1, c2], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button(action: close) { Image(systemName: "chevron.down").font(.system(size: 22, weight: .medium)) }
                    Spacer()
                    Text(chapterTitle).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Color.clear.frame(width: 22, height: 22)
                }
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 10)

                TranscriptView(audio: audio)
                    .frame(maxHeight: .infinity)

                VStack(spacing: 16) {
                    HStack {
                        topButton(String(format: "%.1fx", audio.rate), "gauge.with.dots.needle.33percent") { showSpeed = true }
                        topButton(sleepLabel, "timer") { showSleep = true }
                        topButton("边听边读", "book") { close(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.backToReading() } }
                    }

                    VStack(spacing: 6) {
                        Slider(value: Binding(get: { scrubbing ? scrubValue : audio.time },
                                              set: { scrubValue = $0 }),
                               in: 0...max(audio.duration, 1)) { e in
                            if e { scrubValue = audio.time; scrubbing = true }
                            else { audio.seek(to: scrubValue); scrubbing = false }
                        }
                        .tint(.white)
                        HStack {
                            Button { audio.skip(-15) } label: { Text("-15s") }
                            Spacer()
                            Text("\(fmt(scrubbing ? scrubValue : audio.time)) / \(fmt(audio.duration))").monospacedDigit()
                            Spacer()
                            Button { audio.skip(15) } label: { Text("+15s") }
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.8))
                    }

                    HStack {
                        iconButton("list.bullet", "目录") { showTOC = true }
                        Spacer()
                        Button { audio.prevChapter() } label: { Image(systemName: "backward.end.fill").font(.system(size: 28)) }
                        Spacer()
                        Button { audio.toggle() } label: {
                            Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 42))
                                .frame(width: 70, height: 70)
                        }
                        Spacer()
                        Button { audio.nextChapter() } label: { Image(systemName: "forward.end.fill").font(.system(size: 28)) }
                        Spacer()
                        iconButton("timer", "定时") { showSleep = true }
                    }
                }
                .padding(.horizontal, 26).padding(.bottom, 26)
            }
            .foregroundStyle(.white)
        }
        .sheet(isPresented: $showSpeed) { SpeedSheet(audio: audio).presentationDetents([.height(300)]) }
        .sheet(isPresented: $showSleep) { SleepSheet(audio: audio).presentationDetents([.height(380)]) }
        .sheet(isPresented: $showTOC) {
            AudioTOC(book: model.book, audio: audio).presentationDetents([.large])
        }
    }

    private var chapterTitle: String {
        guard let b = audio.book, b.chapters.indices.contains(audio.chapter) else { return model.chapterTitle }
        return b.chapters[audio.chapter].title
    }

    private var sleepLabel: String {
        if let r = audio.sleepRemaining { return "\(Int(r) / 60):" + String(format: "%02d", Int(r) % 60) }
        if audio.sleepAtChapterEnd { return "本章结束" }
        return "定时"
    }

    private func fmt(_ t: Double) -> String {
        let s = Int(max(t, 0))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private func topButton(_ title: String, _ icon: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.system(size: 12)).monospacedDigit()
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func iconButton(_ icon: String, _ title: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.system(size: 11))
            }
        }
    }
}

/// 播放页上滚动的正文
struct TranscriptView: View {
    @ObservedObject var audio: AudioController

    struct Para: Identifiable {
        let id: Int
        let range: NSRange
        let text: String
    }

    private var paras: [Para] {
        guard let d = audio.data else { return [] }
        let ns = d.text as NSString
        var out: [Para] = []
        var loc = 0
        var i = 0
        while loc < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            let t = ns.substring(with: r).trimmingCharacters(in: .newlines)
            if !t.trimmingCharacters(in: .whitespaces).isEmpty { out.append(Para(id: i, range: r, text: t)); i += 1 }
            loc = NSMaxRange(r)
        }
        return out
    }

    var body: some View {
        let ps = paras
        let seg = audio.currentSeg
        let current = seg.flatMap { s in ps.first(where: { NSLocationInRange(s.start, $0.range) })?.id }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(ps) { p in
                        Text(attributed(p, seg))
                            .font(.system(size: 20))
                            .lineSpacing(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(p.id)
                    }
                }
                .padding(.horizontal, 26).padding(.vertical, 30)
            }
            .onChange(of: current) { _, v in
                if let v = v { withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(v, anchor: .center) } }
            }
            .onAppear { if let v = current { proxy.scrollTo(v, anchor: .center) } }
        }
        .mask(LinearGradient(colors: [.clear, .black, .black, .black, .clear], startPoint: .top, endPoint: .bottom))
    }

    private func attributed(_ p: Para, _ seg: Seg?) -> AttributedString {
        var a = AttributedString("\u{3000}\u{3000}" + p.text)
        a.foregroundColor = .white.opacity(0.55)
        guard let s = seg else { return a }
        let lo = max(s.start, p.range.location) - p.range.location
        let hi = min(s.end, p.range.location + (p.text as NSString).length) - p.range.location
        guard hi > lo else { return a }
        let full = "\u{3000}\u{3000}" + p.text
        let ns = full as NSString
        let r = NSRange(location: lo + 2, length: hi - lo)
        guard NSMaxRange(r) <= ns.length, let sr = Range(r, in: full),
              let lower = AttributedString.Index(sr.lowerBound, within: a),
              let upper = AttributedString.Index(sr.upperBound, within: a) else { return a }
        a[lower..<upper].foregroundColor = Color(red: 1.0, green: 0.62, blue: 0.62)
        return a
    }
}

/// 播放页里的目录：点哪章就从哪章开始听
struct AudioTOC: View {
    let book: Book
    @ObservedObject var audio: AudioController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(Array(book.chapters.enumerated()), id: \.offset) { i, c in
                    Button {
                        audio.play(book: book, chapter: i, fromOffset: 0)
                        dismiss()
                    } label: {
                        HStack {
                            Text(c.title).foregroundStyle(i == audio.chapter ? Color.orange : (c.audio ? Color.primary : Color.secondary))
                            Spacer()
                            if !c.audio { Text("未配音").font(.caption).foregroundStyle(.secondary) }
                            else { Text(String(format: "%d分钟", Int(c.dur / 60))).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .disabled(!c.audio)
                    .id(i)
                }
                .listStyle(.plain)
                .onAppear { proxy.scrollTo(audio.chapter, anchor: .center) }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
