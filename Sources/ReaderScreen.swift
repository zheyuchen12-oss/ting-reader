import SwiftUI

struct PagerRepresentable: UIViewRepresentable {
    let model: ReaderModel
    func makeUIView(context: Context) -> PagerView {
        let p = PagerView(frame: .zero)
        model.attach(p)
        return p
    }
    func updateUIView(_ uiView: PagerView, context: Context) {}
}

enum ReaderSheet: Identifiable {
    case toc, search, player, speed, sleep
    var id: Int { hashValue }
}

struct ReaderScreen: View {
    @StateObject private var model: ReaderModel
    @ObservedObject private var settings: ReaderSettings
    @ObservedObject private var audio: AudioController
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false
    @State private var sheet: ReaderSheet?
    @State private var sliderValue: Double = 0
    @State private var dragging = false

    init(book: Book, library: Library, settings: ReaderSettings, audio: AudioController) {
        _model = StateObject(wrappedValue: ReaderModel(book: book, library: library, settings: settings, audio: audio))
        _settings = ObservedObject(wrappedValue: settings)
        _audio = ObservedObject(wrappedValue: audio)
    }

    private var theme: Theme { settings.theme }
    private var fg: Color { Color(uiColor: theme.dark ? UIColor(white: 0.85, alpha: 1) : UIColor(white: 0.12, alpha: 1)) }
    private var panelBG: Color { Color(uiColor: theme.panel) }
    private var listening: Bool { audio.book?.id == model.book.id && audio.active }

    var body: some View {
        ZStack {
            Color(uiColor: theme.bg).ignoresSafeArea()
            PagerRepresentable(model: model).ignoresSafeArea()

            if model.menuShown { menuOverlay.transition(.opacity) }

            // 回到朗读位置
            if listening && !model.following && !model.menuShown {
                VStack {
                    Spacer()
                    Button { model.backToReading() } label: {
                        Label("回到朗读位置", systemImage: "scope")
                            .font(.system(size: 14, weight: .medium))
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(Capsule().fill(Color(uiColor: theme.accent)))
                            .foregroundStyle(.white)
                    }
                    .padding(.bottom, 64)
                }
                .transition(.opacity)
            }

            if let lp = model.longPress { longPressMenu(lp.offset, lp.point) }

            if let t = model.toast {
                Text(t).font(.system(size: 14)).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(.black.opacity(0.75))).foregroundStyle(.white)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.menuShown)
        .animation(.easeInOut(duration: 0.18), value: model.following)
        .statusBarHidden(!model.menuShown)
        .preferredColorScheme(theme.dark ? .dark : .light)
        .sheet(item: $sheet) { s in
            switch s {
            case .toc:
                TOCView(model: model, openSearch: { sheet = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { sheet = .search } })
                    .presentationDetents([.large])
            case .search:
                SearchView(model: model).presentationDetents([.large])
            case .player:
                PlayerScreen(model: model, audio: audio, settings: settings, close: { sheet = nil })
            case .speed:
                SpeedSheet(audio: audio).presentationDetents([.height(300)])
            case .sleep:
                SleepSheet(audio: audio).presentationDetents([.height(380)])
            }
        }
        .onAppear(perform: applyShot)
    }

    // MARK: 菜单

    private var menuOverlay: some View {
        VStack(spacing: 0) {
            // 顶栏
            HStack(spacing: 14) {
                Button { dismiss() } label: { Image(systemName: "chevron.left").font(.system(size: 20, weight: .medium)) }
                Text(model.book.title).font(.system(size: 15)).lineLimit(1)
                Spacer()
                Button { sheet = .search } label: { Image(systemName: "magnifyingglass").font(.system(size: 18)) }
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(panelBG.ignoresSafeArea(edges: .top))

            Color.clear.contentShape(Rectangle()).onTapGesture { model.menuShown = false; showSettings = false }

            ZStack(alignment: .bottomTrailing) {
                Color.clear.frame(height: 0)
                HStack(alignment: .bottom) {
                    if listening { MiniPlayer(model: model, audio: audio, openPlayer: { sheet = .player }, openSpeed: { sheet = .speed }) }
                    Spacer()
                    if !showSettings {
                        Button { model.menuShown = false; if listening { audio.toggle() } else { model.listenFromHere() } } label: {
                            Text(listening && audio.isPlaying ? "停" : "听")
                                .font(.system(size: 22, weight: .medium))
                                .frame(width: 58, height: 58)
                                .background(Circle().fill(Color(uiColor: theme.dark ? UIColor(white: 0.25, alpha: 1) : UIColor(white: 0.18, alpha: 0.85))))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }

            VStack(spacing: 0) {
                if showSettings {
                    SettingsPanel(settings: settings, fg: fg)
                } else {
                    chapterSlider
                }
                Divider().opacity(0.3)
                HStack {
                    bottomButton("目录", "list.bullet") { sheet = .toc }
                    bottomButton(theme.dark ? "日间" : "夜间", theme.dark ? "sun.max" : "moon") { settings.toggleNight() }
                    bottomButton("设置", "textformat.size") { withAnimation { showSettings.toggle() } }
                    bottomButton("听书", "headphones") {
                        if !listening { model.listenFromHere() }
                        if audio.active { sheet = .player }
                    }
                }
                .padding(.top, 8)
            }
            .foregroundStyle(fg)
            .background(panelBG.ignoresSafeArea(edges: .bottom))
        }
    }

    private var chapterSlider: some View {
        let n = max(model.book.chapters.count - 1, 1)
        return VStack(spacing: 4) {
            if dragging {
                Text(model.book.chapters[min(Int(sliderValue), model.book.chapters.count - 1)].title)
                    .font(.system(size: 13)).foregroundStyle(fg.opacity(0.8))
            }
            HStack(spacing: 14) {
                Button("上一章") { if model.chapter > 0 { model.goChapter(model.chapter - 1) } }
                Slider(value: $sliderValue, in: 0...Double(n), step: 1) { e in
                    dragging = e
                    if !e { model.goChapter(Int(sliderValue)) }
                }
                .tint(Color(uiColor: theme.accent))
                Button("下一章") { if model.chapter + 1 < model.book.chapters.count { model.goChapter(model.chapter + 1) } }
            }
            .font(.system(size: 15))
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .onAppear { sliderValue = Double(model.chapter) }
        .onChange(of: model.chapter) { _, v in if !dragging { sliderValue = Double(v) } }
    }

    private func bottomButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.system(size: 12))
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 6)
        }
    }

    // MARK: 长按菜单

    private func longPressMenu(_ offset: Int, _ p: CGPoint) -> some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.001).onTapGesture { model.longPress = nil }
                HStack(spacing: 0) {
                    Button {
                        model.longPress = nil
                        model.startListening(chapter: model.chapter, offset: offset)
                    } label: {
                        Label("从这里开始播放", systemImage: "play.fill").padding(.horizontal, 14).padding(.vertical, 11)
                    }
                    Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 22)
                    Button {
                        model.longPress = nil
                        copyParagraph(at: offset)
                    } label: {
                        Label("复制本段", systemImage: "doc.on.doc").padding(.horizontal, 14).padding(.vertical, 11)
                    }
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.82)))
                .position(x: min(max(p.x, 150), geo.size.width - 150), y: max(p.y - 50, 80))
            }
        }
        .ignoresSafeArea()
    }

    private func copyParagraph(at offset: Int) {
        guard let d = model.book.chapter(model.chapter) else { return }
        let ns = d.text as NSString
        let o = min(max(offset, 0), max(ns.length - 1, 0))
        let r = ns.paragraphRange(for: NSRange(location: o, length: 0))
        UIPasteboard.general.string = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
        model.showToast("已复制")
    }

    // MARK: 截图测试

    private func applyShot() {
        guard let s = Shot.value else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            switch s {
            case "menu": model.menuShown = true
            case "settings": model.menuShown = true; showSettings = true
            case "toc": sheet = .toc
            case "search": sheet = .search
            case "listen": model.listenFromHere()
            case "listenmenu": model.listenFromHere(); model.menuShown = true
            case "player": model.listenFromHere(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { sheet = .player }
            case "speed": model.listenFromHere(); sheet = .speed
            case "longpress": model.longPress = (40, CGPoint(x: 200, y: 400))
            default: break
            }
        }
    }
}

struct MiniPlayer: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var audio: AudioController
    let openPlayer: () -> Void
    let openSpeed: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button { model.menuShown = false; model.backToReading() } label: {
                Image(uiImage: model.book.cover).resizable().scaledToFill()
                    .frame(width: 38, height: 38).clipShape(Circle())
            }
            Button { audio.toggle() } label: {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.25), lineWidth: 2.5)
                    Circle().trim(from: 0, to: audio.duration > 0 ? audio.time / audio.duration : 0)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                    Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 13))
                }
                .frame(width: 34, height: 34)
            }
            Button(action: openSpeed) {
                Text(String(format: "%.1fx", audio.rate)).font(.system(size: 13, weight: .medium)).monospacedDigit()
            }
            Button(action: openPlayer) { Image(systemName: "slider.horizontal.3").font(.system(size: 16)) }
            Button { audio.stop() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)) }
        }
        .foregroundStyle(.white)
        .padding(.leading, 6).padding(.trailing, 16).padding(.vertical, 6)
        .background(Capsule().fill(Color(white: 0.22).opacity(0.95)))
    }
}
