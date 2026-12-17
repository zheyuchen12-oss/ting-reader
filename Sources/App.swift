import SwiftUI
import UniformTypeIdentifiers

@main
struct TingApp: App {
    @StateObject private var library = Library()
    @StateObject private var settings = ReaderSettings()
    @StateObject private var audio = AudioController()

    var body: some Scene {
        WindowGroup {
            ShelfView()
                .environmentObject(library)
                .environmentObject(settings)
                .environmentObject(audio)
                .onAppear {
                    audio.library = library
                    audio.settings = settings
                    audio.rate = settings.speed
                }
        }
    }
}

/// 测试截图用：-shot reader / menu / settings / toc / search / player / listen
enum Shot {
    static var value: String? {
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-shot"), i + 1 < a.count { return a[i + 1] }
        return nil
    }
}

struct ShelfView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var settings: ReaderSettings
    @EnvironmentObject var audio: AudioController
    @State private var openBook: Book?
    @State private var importing = false
    @State private var message: String?
    @State private var deleting: Book?

    private let cols = [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if library.books.isEmpty {
                    emptyHint
                } else {
                    LazyVGrid(columns: cols, alignment: .leading, spacing: 26) {
                        ForEach(library.books) { b in
                            Button { openBook = b } label: { BookCell(book: b) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) { deleting = b } label: { Label("删除这本书", systemImage: "trash") }
                                }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                }
            }
            .navigationTitle("书架")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { importing = true } label: { Label("从「文件」导入书", systemImage: "folder") }
                        Button { library.reload() } label: { Label("刷新书架", systemImage: "arrow.clockwise") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .refreshable { library.reload() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { r in
                if case .success(let url) = r { message = library.importFolder(url) }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            }
            .confirmationDialog("删除「\(deleting?.title ?? "")」？手机里的这本书和音频都会删掉", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    if let b = deleting {
                        if audio.book?.id == b.id { audio.stop() }
                        library.delete(b)
                    }
                    deleting = nil
                }
            }
        }
        .fullScreenCover(item: $openBook) { b in
            ReaderScreen(book: b, library: library, settings: settings, audio: audio)
        }
        .onAppear {
            if let s = Shot.value, s != "shelf", openBook == nil, let b = library.books.first {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { openBook = b }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            library.reload()
        }
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("书架是空的").font(.title2.bold())
            Text("在电脑上双击「导出到app.bat」，会得到一个书的文件夹。然后用下面任意一种办法放进来：")
            Text("1. 爱思助手 → 应用 → 找到「听书」→ 文件共享，把整个书的文件夹拖进去")
            Text("2. 或者先把文件夹放到 iPhone「文件」里，再点右上角 ⋯ →「从文件导入书」")
            Text("放好后回到这里下拉刷新。").foregroundStyle(.secondary)
        }
        .padding(24)
    }
}

struct BookCell: View {
    let book: Book
    @EnvironmentObject var library: Library

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(uiImage: book.cover)
                .resizable()
                .aspectRatio(3 / 4, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            Text(book.title)
                .font(.system(size: 15, weight: .medium))
                .lineLimit(2)
                .frame(height: 40, alignment: .topLeading)
            Text(progressText)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var progressText: String {
        let n = book.chapters.count
        if let p = library.position(book) { return "\(p.chapter + 1)章/\(n)章" }
        return "未读 · \(n)章"
    }
}
